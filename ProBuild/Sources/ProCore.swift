//
//  ProCore.swift
//  IINA Pro
//
//  Prompt storage, text comparison and exports. Independent of the player so it can be tested alone.
//

import AVFoundation
import CryptoKit
import Foundation
import ImageIO

enum ProKind: String, Codable, CaseIterable {
  case image, video, audio
}

struct ProRef: Codable, Equatable {
  var id = UUID().uuidString
  var name: String
  var ext: String
  var thumb: Data?
}

struct ProPrompt: Codable, Equatable {
  static let limit = 15
  var id = UUID().uuidString
  var path: String
  var fileSize: Int64 = -1
  var isAudio: Bool
  var images = [ProRef]()
  var videos = [ProRef]()
  var audios = [ProRef]()
  var text = ""
  var prompt = ""
  var model = ""
  var resolution = ""
  var length = ""
  var format = ""
  var changed = Date()

  var name: String { URL(fileURLWithPath: path).lastPathComponent }
  var refs: [ProRef] { images + videos + audios }
  var isEmpty: Bool {
    refs.isEmpty && [text, prompt, model, resolution, length, format].allSatisfy { $0.isEmpty }
  }

  subscript(kind: ProKind) -> [ProRef] {
    get {
      switch kind {
      case .image: return images
      case .video: return videos
      case .audio: return audios
      }
    }
    set {
      switch kind {
      case .image: images = newValue
      case .video: videos = newValue
      case .audio: audios = newValue
      }
    }
  }

  /// Everything except the identity of the file it belongs to.
  mutating func adopt(_ other: ProPrompt) {
    images = other.images
    videos = other.videos
    audios = other.audios
    text = other.text
    prompt = other.prompt
    model = other.model
    resolution = other.resolution
    length = other.length
    format = other.format
  }

  func matches(_ query: String) -> Bool {
    [name, prompt, text, model].contains { $0.localizedStandardContains(query) }
  }

  /// Plain text used for the comparison window.
  var summary: String {
    var head = [String]()
    if !model.isEmpty { head.append("Modell: " + model) }
    if !resolution.isEmpty { head.append("Auflösung: " + resolution) }
    if !length.isEmpty { head.append("Länge: " + length) }
    if !format.isEmpty { head.append("Format: " + format) }
    if !images.isEmpty { head.append("Bilder: \(images.count)") }
    if !videos.isEmpty { head.append("Videos: \(videos.count)") }
    if !audios.isEmpty { head.append("Audios: \(audios.count)") }
    var parts = [String]()
    if !head.isEmpty { parts.append(head.joined(separator: "\n")) }
    if !text.isEmpty { parts.append(text) }
    if !prompt.isEmpty { parts.append(prompt) }
    return parts.joined(separator: "\n\n")
  }
}

enum ProStoreError: LocalizedError {
  case missingKey, damaged, limit
  var errorDescription: String? {
    switch self {
    case .missingKey: return "Der Schlüssel für die gespeicherten Prompts fehlt. Die Daten bleiben unverändert."
    case .damaged: return "Diese gespeicherte Datei ist beschädigt."
    case .limit: return "Mehr als 15 Dateien je Art sind nicht möglich."
    }
  }
}

/// One encrypted file per prompt and per reference. Records are used on the main thread,
/// `importFile` and `export` may run on any thread.
final class ProPromptStore {
  static let attribute = "local.iinapro.prompt"
  private static let chunk = 4 * 1024 * 1024
  private let records: URL
  private let blobs: URL
  private let temp: URL
  private let key: SymmetricKey
  private let fm = FileManager.default
  private(set) var all = [String: ProPrompt]()
  private(set) var unreadable = 0

  init(root: URL, temp: URL) throws {
    records = root.appendingPathComponent("records", isDirectory: true)
    blobs = root.appendingPathComponent("blobs", isDirectory: true)
    self.temp = temp
    for dir in [records, blobs] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let files = try fm.contentsOfDirectory(at: records, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "pro" }
    let keyFile = root.appendingPathComponent("key")
    if let data = try? Data(contentsOf: keyFile), data.count == 32 {
      key = SymmetricKey(data: data)
    } else {
      // Never replace the key while encrypted records depend on it.
      guard files.isEmpty, !fm.fileExists(atPath: keyFile.path) else { throw ProStoreError.missingKey }
      key = SymmetricKey(size: .bits256)
      try key.withUnsafeBytes { Data($0) }.write(to: keyFile, options: [.atomic])
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    }
    for file in files {
      if let box = try? Data(contentsOf: file),
         let sealed = try? AES.GCM.SealedBox(combined: box),
         let data = try? AES.GCM.open(sealed, using: key),
         let value = try? JSONDecoder().decode(ProPrompt.self, from: data) {
        all[value.id] = value
      } else { unreadable += 1 }
    }
    clearTemp()
    collectGarbage()
  }

  func clearTemp() { try? fm.removeItem(at: temp) }

  /// Remove reference files that no record uses. Skipped if any record could not be read.
  private func collectGarbage() {
    guard unreadable == 0 else { return }
    let used = Set(all.values.flatMap { $0.refs.map { $0.id } })
    for file in (try? fm.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []
    where !used.contains(file.deletingPathExtension().lastPathComponent) {
      try? fm.removeItem(at: file)
    }
  }

  // MARK: Linking a prompt to a file

  static func tag(_ url: URL) -> String? {
    var buffer = [UInt8](repeating: 0, count: 64)
    let n = getxattr(url.path, attribute, &buffer, buffer.count, 0, 0)
    guard n > 0 else { return nil }
    return String(bytes: buffer.prefix(n), encoding: .utf8)
  }

  @discardableResult
  static func setTag(_ url: URL, _ id: String) -> Bool {
    let bytes = Array(id.utf8)
    return setxattr(url.path, attribute, bytes, bytes.count, 0, 0) == 0
  }

  static func size(_ path: String) -> Int64 {
    ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? -1
  }

  func find(_ url: URL) -> ProPrompt? {
    let path = url.standardizedFileURL.path
    if let id = Self.tag(url), let value = all[id] { return value }
    // Disks without extended attributes, or a tag lost on the way.
    let candidates = all.values.filter { $0.path == path }
    guard !candidates.isEmpty else { return nil }
    let size = Self.size(path)
    return candidates.filter { $0.fileSize == size }.max { $0.changed < $1.changed }
  }

  /// The record to edit for a file. A copy made in Finder gets its own record.
  func record(for url: URL, isAudio: Bool) -> ProPrompt {
    let path = url.standardizedFileURL.path
    let size = Self.size(path)
    guard var value = find(url) else { return ProPrompt(path: path, fileSize: size, isAudio: isAudio) }
    if value.path != path {
      if Self.tag(URL(fileURLWithPath: value.path)) == value.id { value.id = UUID().uuidString }
      value.path = path
    }
    value.fileSize = size
    return value
  }

  func save(_ prompt: ProPrompt) throws {
    let data = try JSONEncoder().encode(prompt)
    guard let box = try AES.GCM.seal(data, using: key).combined else { throw ProStoreError.damaged }
    try box.write(to: records.appendingPathComponent(prompt.id + ".pro"), options: .atomic)
    all[prompt.id] = prompt
    Self.setTag(URL(fileURLWithPath: prompt.path), prompt.id)
  }

  func latest(isAudio: Bool, except id: String) -> ProPrompt? {
    all.values.filter { $0.id != id && $0.isAudio == isAudio && !$0.isEmpty }.max { $0.changed < $1.changed }
  }

  var models: [String] {
    var seen = Set<String>()
    return all.values.sorted { $0.changed > $1.changed }.map { $0.model }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  // MARK: References

  private func blob(_ id: String) -> URL { blobs.appendingPathComponent(id + ".box") }

  private func aad(_ id: String, _ index: UInt64, _ last: Bool) -> Data {
    Data("\(id)|\(index)|\(last ? 1 : 0)".utf8)
  }

  func importFile(_ url: URL, kind: ProKind) throws -> ProRef {
    let ref = ProRef(name: url.lastPathComponent, ext: url.pathExtension.lowercased(), thumb: ProThumb.make(url, kind: kind))
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    let part = blobs.appendingPathComponent(ref.id + ".part")
    guard fm.createFile(atPath: part.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    do {
      let output = try FileHandle(forWritingTo: part)
      defer { try? output.close() }
      var index: UInt64 = 0
      var current = try input.read(upToCount: Self.chunk) ?? Data()
      while true {
        let done = try autoreleasepool { () -> Bool in
          let next = try input.read(upToCount: Self.chunk) ?? Data()
          let last = next.isEmpty
          guard let box = try AES.GCM.seal(current, using: key, authenticating: aad(ref.id, index, last)).combined else {
            throw ProStoreError.damaged
          }
          var length = UInt32(box.count).littleEndian
          try output.write(contentsOf: Data(bytes: &length, count: 4))
          try output.write(contentsOf: box)
          current = next
          return last
        }
        index += 1
        if done { break }
      }
      try output.synchronize()
      try fm.moveItem(at: part, to: blob(ref.id))
    } catch {
      try? fm.removeItem(at: part)
      throw error
    }
    return ref
  }

  /// Decrypt into the temporary folder, named image1.png, video2.mp4 and so on.
  func export(_ ref: ProRef, label: String) throws -> URL {
    let dir = temp.appendingPathComponent(ref.id, isDirectory: true)
    var target = dir.appendingPathComponent(label)
    if !ref.ext.isEmpty { target.appendPathExtension(ref.ext) }
    if fm.fileExists(atPath: target.path) { return target }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let input = try FileHandle(forReadingFrom: blob(ref.id))
    defer { try? input.close() }
    let part = dir.appendingPathComponent(UUID().uuidString)
    guard fm.createFile(atPath: part.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    do {
      let output = try FileHandle(forWritingTo: part)
      defer { try? output.close() }
      func next() throws -> Data? {
        guard let head = try input.read(upToCount: 4), !head.isEmpty else { return nil }
        guard head.count == 4 else { throw ProStoreError.damaged }
        let count = head.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard count > 0, count <= Self.chunk + 64, let body = try input.read(upToCount: count), body.count == count else {
          throw ProStoreError.damaged
        }
        return body
      }
      var index: UInt64 = 0
      var current = try next()
      guard current != nil else { throw ProStoreError.damaged }
      while let body = current {
        try autoreleasepool {
          let following = try next()
          let box = try AES.GCM.SealedBox(combined: body)
          let plain = try AES.GCM.open(box, using: key, authenticating: aad(ref.id, index, following == nil))
          try output.write(contentsOf: plain)
          current = following
        }
        index += 1
      }
      try fm.moveItem(at: part, to: target)
    } catch {
      try? fm.removeItem(at: part)
      throw error
    }
    return target
  }
}

enum ProThumb {
  static func make(_ url: URL, kind: ProKind) -> Data? {
    let image: CGImage?
    switch kind {
    case .audio: return nil
    case .image:
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 240
      ] as CFDictionary)
    case .video:
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 240, height: 240)
      image = try? generator.copyCGImage(at: .zero, actualTime: nil)
    }
    guard let cg = image else { return nil }
    let data = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(output, cg, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
    return CGImageDestinationFinalize(output) ? data as Data : nil
  }
}

// MARK: - Comparison

enum ProDiff {
  /// Ranges (UTF-16) that exist only on the left or only on the right.
  static func changes(_ a: String, _ b: String) -> (left: [NSRange], right: [NSRange]) {
    var left = [NSRange](), right = [NSRange]()
    let x = tokens(a, sentences: true), y = tokens(b, sentences: true)
    for block in blocks(x.map { $0.text }, y.map { $0.text }) {
      let p = x[block.0], q = y[block.1]
      let small = tokens(p.map { $0.text }.joined(), sentences: false)
      let other = tokens(q.map { $0.text }.joined(), sentences: false)
      let base = p.first?.range.location ?? 0, base2 = q.first?.range.location ?? 0
      for part in blocks(small.map { $0.text }, other.map { $0.text }) {
        append(small[part.0], base, &left)
        append(other[part.1], base2, &right)
      }
    }
    return (left, right)
  }

  private struct Token { let text: String; let range: NSRange }

  private static func append(_ slice: ArraySlice<Token>, _ base: Int, _ list: inout [NSRange]) {
    guard let first = slice.first, let last = slice.last else { return }
    list.append(NSRange(location: base + first.range.location, length: NSMaxRange(last.range) - first.range.location))
  }

  private static func tokens(_ s: String, sentences: Bool) -> [Token] {
    var result = [Token](), current = "", start = 0, position = 0
    func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
    func flush() {
      guard !current.isEmpty else { return }
      result.append(Token(text: current, range: NSRange(location: start, length: position - start)))
      current = ""
      start = position
    }
    for c in s {
      if !sentences, let last = current.last, !(isWord(last) && isWord(c)) { flush() }
      current.append(c)
      position += c.utf16.count
      if sentences, c.isNewline || c == "." || c == "!" || c == "?" || c == "," { flush() }
    }
    flush()
    return result
  }

  /// Changed blocks between two lists, from a longest common subsequence.
  private static func blocks(_ a: [String], _ b: [String]) -> [(Range<Int>, Range<Int>)] {
    var head = 0
    while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
    var n = a.count, m = b.count
    while n > head, m > head, a[n - 1] == b[m - 1] { n -= 1; m -= 1 }
    guard n > head || m > head else { return [] }
    let w = m - head, h = n - head
    guard w > 0, h > 0, w * h <= 4_000_000 else { return [(head..<n, head..<m)] }
    var table = [Int32](repeating: 0, count: (w + 1) * (h + 1))
    for i in stride(from: h - 1, through: 0, by: -1) {
      for j in stride(from: w - 1, through: 0, by: -1) {
        table[i * (w + 1) + j] = a[head + i] == b[head + j]
          ? table[(i + 1) * (w + 1) + j + 1] + 1
          : max(table[(i + 1) * (w + 1) + j], table[i * (w + 1) + j + 1])
      }
    }
    var result = [(Range<Int>, Range<Int>)]()
    var i = 0, j = 0, si = 0, sj = 0
    func close() {
      if i > si || j > sj { result.append((head + si..<head + i, head + sj..<head + j)) }
    }
    while i < h, j < w {
      if a[head + i] == b[head + j] {
        close()
        i += 1; j += 1
        si = i; sj = j
      } else if table[(i + 1) * (w + 1) + j] >= table[i * (w + 1) + j + 1] { i += 1 } else { j += 1 }
    }
    i = h; j = w
    close()
    return result
  }
}

// MARK: - Exports

enum ProMovieError: LocalizedError {
  case unsupported(String), cancelled, tooShort
  var errorDescription: String? {
    switch self {
    case .unsupported(let name): return "„\(name)“ lässt sich mit macOS nicht exportieren. MP4 und MOV funktionieren."
    case .cancelled: return "Abgebrochen"
    case .tooShort: return "A und B liegen zu nah beieinander. Setze B etwas später."
    }
  }
}

enum ProMovie {
  static func time(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 60000) }

  /// Only the part between two points, with every sound track.
  static func segment(_ url: URL, from a: Double, to b: Double) throws -> AVMutableComposition {
    let asset = AVURLAsset(url: url)
    let total = asset.duration.seconds
    guard let track = asset.tracks(withMediaType: .video).first, asset.isExportable, total.isFinite, total > 0 else {
      throw ProMovieError.unsupported(url.lastPathComponent)
    }
    let start = max(0, min(a, b)), end = min(total, max(a, b))
    guard end - start >= 0.1 else { throw ProMovieError.tooShort }
    let out = AVMutableComposition()
    try out.insertTimeRange(CMTimeRange(start: time(start), end: time(end)), of: asset, at: .zero)
    out.tracks(withMediaType: .video).first?.preferredTransform = track.preferredTransform
    return out
  }

  /// Clips one after another. The first clip sets the picture size, others get black bars.
  static func join(_ urls: [URL]) throws -> (AVMutableComposition, AVMutableVideoComposition) {
    let out = AVMutableComposition()
    guard let picture = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      throw CocoaError(.fileWriteUnknown)
    }
    var sound: AVMutableCompositionTrack?
    var size = CGSize.zero
    var fps: Float = 0
    var cursor = CMTime.zero
    var instructions = [AVMutableVideoCompositionInstruction]()
    for url in urls {
      let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      guard asset.isExportable, let video = asset.tracks(withMediaType: .video).first,
            video.timeRange.duration.seconds > 0 else { throw ProMovieError.unsupported(url.lastPathComponent) }
      let box = CGRect(origin: .zero, size: video.naturalSize).applying(video.preferredTransform).standardized
      guard box.width >= 2, box.height >= 2 else { throw ProMovieError.unsupported(url.lastPathComponent) }
      if size == .zero { size = CGSize(width: floor(box.width / 2) * 2, height: floor(box.height / 2) * 2) }
      fps = max(fps, video.nominalFrameRate)
      let range = video.timeRange
      try picture.insertTimeRange(range, of: video, at: cursor)
      if let audio = asset.tracks(withMediaType: .audio).first {
        let shared = range.intersection(audio.timeRange)
        if shared.duration.seconds > 0 {
          if sound == nil { sound = out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
          try sound?.insertTimeRange(shared, of: audio, at: cursor + (shared.start - range.start))
        }
      }
      let scale = min(size.width / box.width, size.height / box.height)
      let fit = video.preferredTransform
        .concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(CGAffineTransform(translationX: (size.width - box.width * scale) / 2,
                                         y: (size.height - box.height * scale) / 2))
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: picture)
      layer.setTransform(fit, at: cursor)
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = CMTimeRange(start: cursor, duration: range.duration)
      instruction.layerInstructions = [layer]
      instructions.append(instruction)
      cursor = cursor + range.duration
    }
    guard !instructions.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
    let edit = AVMutableVideoComposition()
    edit.renderSize = size
    edit.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps > 0 ? min(fps, 60) : 30) * 1000))
    edit.instructions = instructions
    return (out, edit)
  }
}

/// Writes to a temporary file first, then moves the finished movie without replacing anything.
final class ProJob {
  private let session: AVAssetExportSession
  private let folder: URL
  private let stem: String
  private let temp: URL
  private let ext: String
  private var timer: Timer?

  init(_ asset: AVAsset, edit: AVVideoComposition?, stem: String, folder: URL) throws {
    guard let task = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
      throw CocoaError(.fileWriteUnknown)
    }
    session = task
    self.folder = folder
    self.stem = stem
    let type: AVFileType = task.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
    ext = type == .mp4 ? "mp4" : "mov"
    temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    task.videoComposition = edit
    task.outputURL = temp
    task.outputFileType = type
    task.shouldOptimizeForNetworkUse = true
  }

  /// Both closures run on the main thread.
  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    let ticker = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      if let self = self { progress(Double(self.session.progress)) }
    }
    RunLoop.main.add(ticker, forMode: .common)
    timer = ticker
    session.exportAsynchronously {
      DispatchQueue.main.async {
        self.timer?.invalidate()
        self.timer = nil
        defer { try? FileManager.default.removeItem(at: self.temp) }
        switch self.session.status {
        case .completed: done(Result { try Self.place(self.temp, in: self.folder, stem: self.stem, ext: self.ext) })
        case .cancelled: done(.failure(ProMovieError.cancelled))
        default: done(.failure(self.session.error ?? CocoaError(.fileWriteUnknown)))
        }
      }
    }
  }

  func cancel() { session.cancelExport() }

  static func place(_ file: URL, in folder: URL, stem: String, ext: String) throws -> URL {
    for n in 1..<10000 {
      let target = folder.appendingPathComponent(stem + (n == 1 ? "" : " \(n)")).appendingPathExtension(ext)
      if FileManager.default.fileExists(atPath: target.path) { continue }
      do {
        try FileManager.default.moveItem(at: file, to: target)
        return target
      } catch CocoaError.fileWriteFileExists { continue }
    }
    throw CocoaError(.fileWriteFileExists)
  }
}
