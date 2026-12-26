//
//  ProExact.swift
//  IINA Pro
//
//  Cuts films and sounds without touching a single picture. The data is copied the way it lies in the file, nothing is encoded.
//

import AVFoundation

/// From a to b, in seconds.
struct ProSpan: Equatable {
  var a: Double, b: Double
  var length: Double { b - a }
}

enum ProExact {
  /// In the order of the film, and what touches becomes one.
  static func tidy(_ parts: [ProSpan], length: Double = .infinity) -> [ProSpan] {
    var out = [ProSpan]()
    for one in parts.map({ ProSpan(a: max(0, min($0.a, $0.b)), b: min(length, max($0.a, $0.b))) }).filter({ $0.length > 0 }).sorted(by: { $0.a < $1.a }) {
      if let last = out.last, one.a <= last.b + 0.001 { out[out.count - 1].b = max(last.b, one.b) } else { out.append(one) }
    }
    return out
  }

  /// The same without everything between a and b.
  static func without(_ parts: [ProSpan], _ gone: ProSpan) -> [ProSpan] {
    let a = min(gone.a, gone.b), b = max(gone.a, gone.b)
    return parts.flatMap { [ProSpan(a: $0.a, b: min($0.b, a)), ProSpan(a: max($0.a, b), b: $0.b)] }.filter { $0.length > 0.001 }
  }

  static func total(_ parts: [ProSpan]) -> Double { parts.reduce(0) { $0 + $1.length } }

  // MARK: MP4 and MOV

  /// Whole pictures only: from the beginning of the first one to the end of the last one. A full picture right next to the wanted place is taken
  /// instead, because then no hidden pictures are needed in front of it.
  private static func whole(_ track: AVAssetTrack, _ part: ProSpan) -> CMTimeRange {
    let wide = track.timeRange, scale: CMTimeScale = 90000
    var from = CMTimeMaximum(CMTime(seconds: part.a, preferredTimescale: scale), wide.start), to = CMTimeMinimum(CMTime(seconds: part.b, preferredTimescale: scale), wide.end)
    if let first = track.makeSampleCursor(presentationTimeStamp: from) {
      from = first.presentationTimeStamp
      let length = first.currentSampleDuration, near = CMTimeMultiply(length, multiplier: 3)
      if !first.currentSampleSyncInfo.sampleIsFullSync.boolValue {
        for way in [Int64(-1), 1] {
          guard let look = first.copy() as? AVSampleCursor else { continue }
          for _ in 0..<3 where look.stepInPresentationOrder(byCount: way) == way {
            guard look.currentSampleSyncInfo.sampleIsFullSync.boolValue else { continue }
            if CMTimeAbsoluteValue(CMTimeSubtract(look.presentationTimeStamp, from)) <= near { from = look.presentationTimeStamp }
            break
          }
          if from != first.presentationTimeStamp { break }
        }
      }
    }
    // The picture that is seen at the end stays whole.
    let edge = CMTimeSubtract(to, CMTime(value: 90, timescale: scale))
    if let last = track.makeSampleCursor(presentationTimeStamp: edge) { to = CMTimeMinimum(CMTimeAdd(last.presentationTimeStamp, last.currentSampleDuration), wide.end) }
    return CMTimeRange(start: CMTimeMaximum(from, wide.start), end: CMTimeMaximum(to, from))
  }

  /// The parts of a file that macOS reads, one after the other. The new file lies next to `temp` and has the right ending.
  static func movie(_ source: URL, _ parts: [ProSpan], _ temp: URL, sound wanted: Int? = nil, _ goes: (Double) -> Bool) throws -> URL {
    let film = AVMovie(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let pictures = film.tracks(withMediaType: .video), sounds = film.tracks(withMediaType: .audio)
    guard let lead = pictures.first ?? sounds.first else { throw CocoaError(.fileReadUnsupportedScheme) }
    let made = try AVMutableMovie(settingsFrom: nil, options: nil)
    made.timescale = 90000
    let plain: [AVFileType] = pictures.isEmpty ? [.m4a, .mov] : [.mp4, .mov], quick = source.pathExtension.lowercased() == "mov"
    let tracks = (pictures.prefix(1) + sounds).compactMap { old -> (AVMovieTrack, AVMutableMovieTrack)? in
      made.addMutableTrack(withMediaType: old.mediaType, copySettingsFrom: old, options: nil).map { (old, $0) }
    }
    let type = quick && !pictures.isEmpty ? .mov : plain.first { made.is(compatibleWithFileType: $0) } ?? .mov
    let file = temp.appendingPathExtension(type == .mp4 ? "mp4" : type == .m4a ? "m4a" : "mov")
    try? FileManager.default.removeItem(at: file)
    made.defaultMediaDataStorage = AVMediaDataStorage(url: file, options: nil)
    var at = CMTime.zero, done = 0.0
    let all = max(0.001, total(parts))
    for part in parts {
      guard goes(done / all) else { throw CocoaError(.userCancelled) }
      let range = whole(lead, part)
      guard range.duration.seconds > 0 else { continue }
      for (old, new) in tracks {
        let share = CMTimeRangeGetIntersection(range, otherRange: old.timeRange)
        if share.duration.seconds > 0 { try new.insertTimeRange(share, of: old, at: CMTimeAdd(at, CMTimeSubtract(share.start, range.start)), copySampleData: true) }
        // Every track is as long as the picture, so the next part begins together.
        let end = CMTimeAdd(at, range.duration), now = new.timeRange.end
        if now < end { new.insertEmptyTimeRange(CMTimeRange(start: now, end: end)) }
      }
      at = CMTimeAdd(at, range.duration)
      done += part.length
    }
    guard at.seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
    try made.writeHeader(to: file, fileType: type, options: .addMovieHeaderToDestination)
    _ = goes(1)
    return file
  }
}

// MARK: - Everything

extension ProExact {
  /// Uncompressed and lossless sounds, exact to the sample. FLAC becomes WAV, its samples stay the same.
  static func samples(_ source: URL, _ parts: [ProSpan], _ temp: URL, _ goes: (Double) -> Bool) throws -> URL {
    let from = try AVAudioFile(forReading: source), format = from.processingFormat, rate = format.sampleRate
    var bits = Int(from.fileFormat.streamDescription.pointee.mBitsPerChannel)
    let flags = from.fileFormat.streamDescription.pointee.mFormatFlags, pcm = from.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM
    // Lossless formats say their depth in another place: 1 is 16 bits, 2 is 20, 3 is 24, 4 is 32.
    if bits == 0 { bits = [1: 16, 2: 24, 3: 24, 4: 32][Int(flags)] ?? 24 }
    let floating = pcm && flags & kAudioFormatFlagIsFloat != 0, aiff = ["aif", "aiff"].contains(source.pathExtension.lowercased())
    let file = temp.appendingPathExtension(aiff ? "aiff" : "wav")
    try? FileManager.default.removeItem(at: file)
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: Int(format.channelCount), AVLinearPCMBitDepthKey: bits,
                                   AVLinearPCMIsFloatKey: floating, AVLinearPCMIsBigEndianKey: aiff, AVLinearPCMIsNonInterleaved: false]
    let to = try AVAudioFile(forWriting: file, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    guard let sheet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else { throw CocoaError(.fileWriteUnknown) }
    let all = max(0.001, total(parts))
    var done = 0.0
    for part in parts {
      from.framePosition = max(0, min(from.length, AVAudioFramePosition((part.a * rate).rounded())))
      var left = min(from.length, AVAudioFramePosition((part.b * rate).rounded())) - from.framePosition
      while left > 0 {
        guard goes(done / all) else { throw CocoaError(.userCancelled) }
        try from.read(into: sheet, frameCount: AVAudioFrameCount(min(left, 65536)))
        guard sheet.frameLength > 0 else { break }
        try to.write(from: sheet)
        left -= AVAudioFramePosition(sheet.frameLength)
        done += Double(sheet.frameLength) / rate
      }
    }
    return file
  }

  /// Any other format that the app can play. The new film stays in the same container.
  static func copied(_ source: URL, _ parts: [ProSpan], _ temp: URL, _ goes: @escaping (Double) -> Bool) throws -> URL {
    final class Listener {
      let ask: (Double) -> Bool
      init(_ ask: @escaping (Double) -> Bool) { self.ask = ask }
    }
    // What nobody writes any more goes into MKV, which takes everything.
    let own = source.pathExtension.lowercased(), ending = ["webm", "avi", "mp3", "mkv", "ts", "ogg", "opus", "aac", "ac3", "wav", "flac"].contains(own) ? own : "mkv"
    let listener = Listener(goes), numbers = parts.flatMap { [$0.a, $0.b] }
    var code: Int32 = -1, file = temp.appendingPathExtension(ending)
    for kind in ending == "mkv" ? ["mkv"] : [ending, "mkv"] {
      file = temp.appendingPathExtension(kind)
      code = withExtendedLifetime(listener) {
        pro_cut(source.path, file.path, numbers, Int32(parts.count), { context, value in
          context.map { Unmanaged<Listener>.fromOpaque($0).takeUnretainedValue().ask(value) } == false ? 1 : 0
        }, Unmanaged.passUnretained(listener).toOpaque())
      }
      if code == 0 { return file }
      try? FileManager.default.removeItem(at: file)
      if code == 2 { throw CocoaError(.userCancelled) }
    }
    throw NSError(domain: "FFmpeg", code: Int(code))
  }

  /// The best way for each kind of file. Films from other containers with pictures that macOS knows are repacked by the caller first.
  static func cut(_ source: URL, _ parts: [ProSpan], _ temp: URL, _ goes: @escaping (Double) -> Bool) throws -> URL {
    let film = AVMovie(url: source, options: nil)
    if !film.tracks(withMediaType: .video).isEmpty || !film.tracks(withMediaType: .audio).isEmpty { return try movie(source, parts, temp, goes) }
    if ["wav", "aif", "aiff", "flac"].contains(source.pathExtension.lowercased()), let made = try? samples(source, parts, temp, goes) { return made }
    guard goes(0) else { throw CocoaError(.userCancelled) }
    return try copied(source, parts, temp, goes)
  }
}
