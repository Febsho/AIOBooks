package me.febsho.aiobooks.core

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognitionPart
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteOrder
import kotlin.coroutines.coroutineContext
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/** On-device transcription of a short stretch of a downloaded audiobook. */
object HandoffSpeech {
    class Unavailable : Exception()
    class NoMatch : Exception()

    private const val RATE = 16000
    private const val LENGTH = 48.0

    /** Words with their position in the file, in seconds. */
    suspend fun transcribe(context: Context, file: File, seconds: Double, language: String?): List<Pair<String, Double>> {
        if (Build.VERSION.SDK_INT < 33 || language.isNullOrEmpty() || !SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) throw Unavailable()
        val start = maxOf(0.0, seconds - 24)
        val pcm = withContext(Dispatchers.Default) { decode(file, start) }
        if (pcm.size < RATE) throw Unavailable()
        val length = pcm.size / 2.0 / RATE
        return withTimeout(120_000) { recognize(context, pcm, language) }
            .let { words ->
                if (words.isEmpty()) throw NoMatch()
                // Recognizers without word timing: spread the words evenly over the clip.
                words.mapIndexed { i, (word, at) -> word to start + (at ?: (length * i / words.size)) }
            }
    }

    private suspend fun decode(file: File, start: Double): ByteArray {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(file.absolutePath)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw Unavailable()
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            extractor.seekTo((start * 1_000_000).toLong(), MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val out = ByteArrayOutputStream()
            val info = MediaCodec.BufferInfo()
            var input = true
            var next = 0.0
            var frame = 0L
            val limit = (RATE * LENGTH).toInt() * 2
            val end = start + LENGTH
            while (out.size() < limit) {
                currentCoroutineContext().ensureActive()
                if (input) {
                    val index = decoder.dequeueInputBuffer(5_000)
                    if (index >= 0) {
                        val size = extractor.readSampleData(decoder.getInputBuffer(index)!!, 0)
                        if (size < 0 || extractor.sampleTime > end * 1_000_000) {
                            decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            input = false
                        } else {
                            decoder.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val index = decoder.dequeueOutputBuffer(info, 5_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    rate = decoder.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = decoder.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (index >= 0) {
                    val samples = decoder.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                    val frames = info.size / 2 / channels
                    // Mono, nearest-sample resampling to 16 kHz is enough for speech.
                    for (i in 0 until frames) {
                        if (frame++ < next) continue
                        var sum = 0
                        for (c in 0 until channels) sum += samples.get(i * channels + c)
                        val value = sum / channels
                        while (next < frame && out.size() < limit) {
                            out.write(value and 0xff)
                            out.write(value shr 8 and 0xff)
                            next += rate.toDouble() / RATE
                        }
                    }
                    decoder.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            return out.toByteArray()
        } finally {
            runCatching { codec?.stop() }
            codec?.release()
            extractor.release()
        }
    }

    @androidx.annotation.RequiresApi(33)
    private suspend fun recognize(context: Context, pcm: ByteArray, language: String): List<Pair<String, Double?>> =
        withContext(Dispatchers.Main) {
            val pipe = ParcelFileDescriptor.createPipe()
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            val writer = Thread {
                runCatching { ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { it.write(pcm) } }
            }
            try {
                suspendCancellableCoroutine { done ->
                    val words = mutableListOf<Pair<String, Double?>>()
                    fun collect(results: Bundle) {
                        val parts = if (Build.VERSION.SDK_INT >= 34) results.getParcelableArrayList(
                            SpeechRecognizer.RECOGNITION_PARTS, RecognitionPart::class.java) else null
                        if (!parts.isNullOrEmpty() && parts.any { it.timestampMillis > 0 }) {
                            words += parts.map { it.rawText to it.timestampMillis / 1000.0 }
                        } else results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                            ?.split(Regex("""\s+"""))?.filter { it.isNotEmpty() }?.forEach { words += it to null }
                    }
                    fun finish() { if (done.isActive) done.resume(words.toList()) }
                    recognizer.setRecognitionListener(object : RecognitionListener {
                        override fun onSegmentResults(segmentResults: Bundle) = collect(segmentResults)
                        override fun onEndOfSegmentedSession() = finish()
                        override fun onResults(results: Bundle) { collect(results); finish() }
                        override fun onError(error: Int) {
                            if (words.isNotEmpty() || error == SpeechRecognizer.ERROR_NO_MATCH) finish()
                            else if (done.isActive) done.resumeWithException(Unavailable())
                        }
                        override fun onReadyForSpeech(params: Bundle?) {}
                        override fun onBeginningOfSpeech() {}
                        override fun onRmsChanged(rmsdB: Float) {}
                        override fun onBufferReceived(buffer: ByteArray?) {}
                        override fun onEndOfSpeech() {}
                        override fun onPartialResults(partialResults: Bundle?) {}
                        override fun onEvent(eventType: Int, params: Bundle?) {}
                    })
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, pipe[0])
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, RATE)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
                    if (Build.VERSION.SDK_INT >= 34) intent.putExtra(RecognizerIntent.EXTRA_REQUEST_WORD_TIMING, true)
                    writer.start()
                    recognizer.startListening(intent)
                }
            } finally {
                recognizer.destroy()
                // Closing the read end unblocks the writer if the recognizer never drained it.
                pipe[0].close()
            }
        }
}
