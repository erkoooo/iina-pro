//
//  ProExact.swift
//  IINA Pro
//
//  Cuts films and sounds without touching a single picture. The data is copied the way it lies in the file, nothing is encoded.
//

import AVFoundation

/// From a to b, in seconds.
struct ProScene: Equatable {
  var a: Double, b: Double
  var length: Double { b - a }
}

enum ProExact {
  /// In the order of the film, and what touches becomes one.
  static func tidy(_ parts: [ProScene], length: Double = .infinity) -> [ProScene] {
    var out = [ProScene]()
    for one in parts.map({ ProScene(a: max(0, min($0.a, $0.b)), b: min(length, max($0.a, $0.b))) }).filter({ $0.length > 0 }).sorted(by: { $0.a < $1.a }) {
      if let last = out.last, one.a <= last.b + 0.001 { out[out.count - 1].b = max(last.b, one.b) } else { out.append(one) }
    }
    return out
  }

  static func total(_ parts: [ProScene]) -> Double { parts.reduce(0) { $0 + $1.length } }

  /// What stays of a film when these parts go. A blink between two of them goes as well.
  static func rest(_ gone: [ProScene], _ length: Double) -> [ProScene] {
    var out = [ProScene](), at = 0.0
    for one in tidy(gone, length: length) {
      if one.a - at > 0.1 { out.append(ProScene(a: at, b: one.a)) }
      at = one.b
    }
    if length - at > 0.1 { out.append(ProScene(a: at, b: length)) }
    return out
  }
}

// MARK: - Everything

extension ProExact {
  /// Uncompressed and lossless sounds, exact to the sample. FLAC becomes WAV, its samples stay the same.
  static func samples(_ source: URL, _ parts: [ProScene], _ temp: URL, _ goes: (Double) -> Bool) throws -> URL {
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
  static func copied(_ source: URL, _ parts: [ProScene], _ temp: URL, _ goes: @escaping (Double) -> Bool) throws -> URL {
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

  /// The best way for each kind of file.
  /// `sound`: the number of the sound that plays. A film that has to be repacked keeps only this one, and then every cut is exact.
  /// Every result is read again and measured before anybody hears that it worked. What isn't as long as the marked parts is thrown away.
  static func cut(_ source: URL, _ parts: [ProScene], near: Bool, _ temp: URL, sound: Int = -1, _ goes: @escaping (Double) -> Bool) throws -> URL {
    let made = try copy(source, parts, near: near, temp, sound: sound, goes)
    do { try check(made, parts) } catch {
      try? FileManager.default.removeItem(at: made)
      throw error
    }
    return made
  }

  enum Wrong: LocalizedError {
    case length(Double, Double), broken
    var errorDescription: String? {
      switch self {
      case .length(let is_, let should): return String(format: "The new file is %.2f s long instead of %.2f s", is_, should)
      case .broken: return "The new file is damaged"
      }
    }
  }

  static func check(_ made: URL, _ parts: [ProScene]) throws {
    let should = total(parts), edges = Double(parts.count)
    if let film = try? ProBoxes(made) {
      guard film.isWhole, let first = film.lengths.first else { throw Wrong.broken }
      // Only whole pictures are cut, that makes a blink at both ends of a part.
      guard abs(first - should) <= 0.1 + 0.2 * edges else { throw Wrong.length(first, should) }
      for one in film.lengths.dropFirst() where abs(one - first) > 0.1 { throw Wrong.length(one, first) }
      return
    }
    if ["wav", "aif", "aiff"].contains(made.pathExtension.lowercased()), let file = try? AVAudioFile(forReading: made) {
      let long = Double(file.length) / file.processingFormat.sampleRate
      guard abs(long - should) <= 0.02 + 0.001 * edges else { throw Wrong.length(long, should) }
      return
    }
    let long = pro_seconds(made.path)
    guard long > 0 else { throw Wrong.broken }
    guard abs(long - should) <= 0.2 + 0.2 * edges else { throw Wrong.length(long, should) }
  }

  private static func copy(_ source: URL, _ parts: [ProScene], near: Bool, _ temp: URL, sound: Int, _ goes: @escaping (Double) -> Bool) throws -> URL {
    if let film = try? ProBoxes(source) { return try film.cut(parts, near: near, temp, goes) }
    let own = source.pathExtension.lowercased()
    if ["wav", "aif", "aiff", "flac"].contains(own), let made = try? samples(source, parts, temp, goes) { return made }
    guard goes(0) else { throw CocoaError(.userCancelled) }
    // Films from other containers, and those in many pieces, are repacked first. That only copies too, and then the cuts are exact.
    if pro_sounds(source.path) >= 0 {
      let middle = temp.appendingPathExtension("whole." + (own == "mov" ? "mov" : "mp4"))
      defer { try? FileManager.default.removeItem(at: middle) }
      if pro_copy(source.path, middle.path, Int32(clamping: sound), nil, nil) == 0, let film = try? ProBoxes(middle) { return try film.cut(parts, near: near, temp, goes) }
    }
    guard goes(0) else { throw CocoaError(.userCancelled) }
    return try copied(source, parts, temp, goes)
  }
}
