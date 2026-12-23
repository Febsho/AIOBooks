import AVFoundation
import Speech

enum HandoffSpeech {
  enum Failure: Error {
    case unavailable, noMatch
  }

  @concurrent static func transcribe(_ url: URL, seconds: Double, language: String?) async throws
    -> [(String, Double)]
  {
    #if targetEnvironment(simulator)
    throw Failure.unavailable
    #else
    guard SpeechTranscriber.isAvailable, let language, !language.isEmpty,
      let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
    else { throw Failure.unavailable }
    let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                   reportingOptions: [], attributeOptions: [.audioTimeRange])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    try Task.checkCancellation()
    let clip = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
    defer { try? FileManager.default.removeItem(at: clip) }
    let start = try extract(url, at: seconds, to: clip)
    let analyzer = SpeechAnalyzer(modules: [module])
    return try await withTaskCancellationHandler {
      do {
        try await analyzer.start(inputAudioFile: AVAudioFile(forReading: clip), finishAfterFile: true)
        var words: [(String, Double)] = []
        for try await result in module.results {
          try Task.checkCancellation()
          for run in result.text.runs {
            guard let range = run.audioTimeRange else { continue }
            words.append((String(result.text[run.range].characters), start + range.start.seconds))
          }
        }
        guard !words.isEmpty else { throw Failure.noMatch }
        return words
      } catch {
        await analyzer.cancelAndFinishNow()
        throw error
      }
    } onCancel: {
      Task { await analyzer.cancelAndFinishNow() }
    }
    #endif
  }

  private static func extract(_ url: URL, at seconds: Double, to clip: URL) throws -> Double {
    let source = try AVAudioFile(forReading: url)
    let format = source.processingFormat
    let rate = format.sampleRate
    let start = max(0, min(seconds - 24, Double(source.length) / rate - 48))
    source.framePosition = AVAudioFramePosition(start * rate)
    let output = try AVAudioFile(forWriting: clip, settings: format.settings)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384) else {
      throw Failure.unavailable
    }
    var remaining = Int(rate * 48)
    while remaining > 0 {
      try Task.checkCancellation()
      try source.read(into: buffer, frameCount: AVAudioFrameCount(min(remaining, 16384)))
      if buffer.frameLength == 0 { break }
      try output.write(from: buffer)
      remaining -= Int(buffer.frameLength)
    }
    return start
  }
}
