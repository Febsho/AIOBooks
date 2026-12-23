import AVFoundation

enum SilenceScan {
  static let preference = "aio.skipSilence"
  static let window = 24.0

  /// Scan decoded PCM ahead of playback. Leave a short pause at either end of each run.
  nonisolated static func ranges(in url: URL, from start: Double) throws -> [Range<Double>] {
    let file = try AVAudioFile(forReading: url)
    let rate = file.processingFormat.sampleRate
    guard rate > 0 else { throw ScanError.unavailable }
    let framesPerWindow = max(1, Int(rate / 100))
    let framesPerRead = framesPerWindow * 100
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                        frameCapacity: AVAudioFrameCount(framesPerRead)),
      let pcm = buffer.floatChannelData else { throw ScanError.unavailable }

    var frame = min(file.length, AVAudioFramePosition(start * rate))
    let end = min(file.length, frame + AVAudioFramePosition(window * rate))
    file.framePosition = frame
    var runs = QuietRuns()
    while frame < end {
      try Task.checkCancellation()
      try file.read(into: buffer, frameCount: AVAudioFrameCount(min(end - frame, Int64(framesPerRead))))
      let count = Int(buffer.frameLength)
      guard count > 0 else { break }
      for offset in stride(from: 0, to: count, by: framesPerWindow) {
        let samples = offset..<min(count, offset + framesPerWindow)
        // About -49 dBFS peak across every channel.
        let quiet = (0..<Int(buffer.format.channelCount)).allSatisfy { channel in
          samples.allSatisfy { abs(pcm[channel][$0]) <= 0.0035 }
        }
        runs.sample(at: Double(frame + Int64(offset)) / rate, quiet: quiet)
      }
      frame += Int64(count)
    }
    runs.close(at: Double(frame) / rate)
    return runs.ranges
  }

  private struct QuietRuns {
    var ranges: [Range<Double>] = []
    private var start: Double?

    mutating func sample(at time: Double, quiet: Bool) {
      if quiet {
        if start == nil { start = time }
      } else {
        close(at: time)
      }
    }

    mutating func close(at end: Double) {
      if let start, end - start >= 0.9 {
        ranges.append((start + 0.18)..<(end - 0.15))
      }
      start = nil
    }
  }

  private enum ScanError: Error { case unavailable }
}
