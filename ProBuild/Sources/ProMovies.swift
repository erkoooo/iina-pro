//
//  ProMovies.swift
//  IINA Pro
//
//  Movies that the export of the system can't write: joined without encoding, and 4:3 for tube televisions. And films that it can't read.
//

import Accelerate
import AVFoundation
import Foundation
import VideoToolbox

// MARK: - Reading and writing at the same time

/// Copies samples from readers into a new movie. Each track has a lane of its own, because a movie needs picture and sound side by side.
final class ProWriter {
  private let writer: AVAssetWriter
  private let group = DispatchGroup()
  private let lock = NSLock()
  private var failure: Error?
  private var stopped = false
  private var readers = [AVAssetReader]()
  /// Where the movie ends exactly, for picture and sound.
  var end: CMTime?
  let file: URL

  init(_ file: URL) throws {
    self.file = file
    writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true
  }

  var cancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return stopped
  }

  func cancel() {
    lock.lock()
    stopped = true
    lock.unlock()
  }

  private func fail(_ error: Error?) {
    lock.lock()
    if failure == nil { failure = error ?? CocoaError(.fileWriteUnknown) }
    stopped = true
    lock.unlock()
  }

  func canWrite(_ settings: [String: Any], _ type: AVFoundation.AVMediaType) -> Bool { writer.canApply(outputSettings: settings, forMediaType: type) }

  func add(_ input: AVAssetWriterInput) throws {
    input.expectsMediaDataInRealTime = false
    guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
    writer.add(input)
  }

  func read(_ reader: AVAssetReader) throws {
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    lock.lock()
    readers.append(reader)
    lock.unlock()
  }

  func begin() throws {
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
  }

  /// `step` appends one piece and answers false when nothing is left.
  func lane(_ input: AVAssetWriterInput, _ name: String, _ step: @escaping () throws -> Bool) {
    group.enter()
    var open = true
    input.requestMediaDataWhenReady(on: DispatchQueue(label: "IINAPro.writer." + name, qos: .userInitiated)) { [self] in
      while open, input.isReadyForMoreMediaData {
        var more = false
        if !cancelled {
          do { more = try autoreleasepool { try step() } } catch { fail(error) }
        }
        if !more {
          open = false
          input.markAsFinished()
          group.leave()
        }
      }
    }
  }

  /// Everything a reader has, one piece after another.
  static func pump(_ output: AVAssetReaderOutput, _ reader: AVAssetReader, _ input: AVAssetWriterInput, _ writer: ProWriter) -> () throws -> Bool {
    {
      guard let piece = output.copyNextSampleBuffer() else {
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return false
      }
      guard input.append(piece) else { throw writer.writer.error ?? CocoaError(.fileWriteUnknown) }
      return true
    }
  }

  var error: Error { writer.error ?? CocoaError(.fileWriteUnknown) }

  func finish(_ done: @escaping (Error?) -> Void) {
    group.notify(queue: .global(qos: .userInitiated)) { [self] in
      let bad = failure, stop = stopped
      if bad != nil || stop {
        readers.forEach { $0.cancelReading() }
        writer.cancelWriting()
        done(bad ?? ProMovieError.cancelled)
        return
      }
      if let end = end { writer.endSession(atSourceTime: end) }
      writer.finishWriting { [self] in done(writer.status == .completed ? nil : error) }
    }
  }

  // MARK: Sound

  static let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                   AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
  static let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192000]

  /// All sound tracks of a movie as one stereo track.
  func sound(_ movie: AVAsset, _ tracks: [AVAssetTrack]) throws -> (() -> Void)? {
    guard !tracks.isEmpty else { return nil }
    let reader = try AVAssetReader(asset: movie), output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: Self.pcm)
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.aac)
    try add(input)
    try read(reader)
    return { [self] in lane(input, "sound", Self.pump(output, reader, input, self)) }
  }
}

// MARK: - Films from other containers

/// MKV and others as a temporary copy that macOS can read. The picture stays exactly the same, nothing is encoded.
/// Only if macOS doesn't know the picture itself (VP9, AV1 ...) it is written again, so well that nobody sees a difference.
/// The copy goes away with the last one who needs it.
final class ProCopy {
  enum Outcome { case good, picture, stopped, failed(String) }
  /// FFmpeg does the work, and only the app has that. Source, target or nil to only look, stream of the sound or -1, whether the pictures are written again,
  /// seconds or 0 for the whole film, progress that answers false to stop.
  static var maker: ((URL, URL?, Int, Bool, Double, @escaping (Double) -> Bool) -> Outcome)?
  private static let mark = "iinapro-film-"
  /// What is left from a run of the app that ended too early.
  private static let sweep: Void = {
    let fm = FileManager.default
    for file in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.hasPrefix(mark) { try? fm.removeItem(at: file) }
  }()
  let url: URL

  static func possible(_ source: URL) -> Bool {
    if case .good? = maker?(source, nil, -1, false, 0, { _ in true }) { return true }
    return false
  }

  /// Not every picture that macOS says it knows can really be read. So the first seconds are tried.
  private static func readable(_ source: URL, _ sound: Int) -> Bool {
    let piece = FileManager.default.temporaryDirectory.appendingPathComponent(mark + UUID().uuidString).appendingPathExtension("mov")
    defer { try? FileManager.default.removeItem(at: piece) }
    guard case .good? = maker?(source, piece, sound, false, 2, { _ in true }) else { return false }
    let film = AVURLAsset(url: piece)
    guard let track = film.tracks(withMediaType: .video).first, track.isDecodable, let reader = try? AVAssetReader(asset: film) else { return false }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    guard reader.canAdd(output) else { return false }
    reader.add(output)
    guard reader.startReading() else { return false }
    defer { reader.cancelReading() }
    for n in 0..<5 { if output.copyNextSampleBuffer() == nil { return n > 0 && reader.status != .failed } }
    return true
  }

  /// Takes a moment for long films, so never on the main thread.
  init(_ source: URL, sound: Int = -1, progress: @escaping (Double) -> Bool) throws {
    Self.sweep
    let folder = FileManager.default.temporaryDirectory, name = source.lastPathComponent
    url = folder.appendingPathComponent(Self.mark + UUID().uuidString).appendingPathExtension("mov")
    let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    if let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage, free > 0, free < size + size / 4 {
      throw ProMovieError.space(name, size + size / 4 - free)
    }
    let problem: Error
    switch Self.maker?(source, url, sound, !Self.readable(source, sound), 0, progress) {
    case .good?: return
    case .stopped?: problem = ProMovieError.cancelled
    case .failed(let why)?: problem = ProMovieError.broken(name, why)
    default: problem = ProMovieError.unsupported(name)
    }
    try? FileManager.default.removeItem(at: url)
    throw problem
  }

  deinit { try? FileManager.default.removeItem(at: url) }
}

/// The parts that all our own movies share: a temporary file, progress, the place on the desktop.
class ProMovieTask: ProTask {
  let folder: URL, stem: String, temp: URL
  private var writer: ProWriter?
  /// The part of the way that was already done before the movie itself.
  fileprivate var ahead = 0.0
  private var share = 0.0, timer: Timer?, cancelled = false
  private let lock = NSLock()

  init(stem: String, folder: URL) {
    self.stem = stem
    self.folder = folder
    temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
  }

  func report(_ value: Double) {
    lock.lock()
    share = ahead + (1 - ahead) * max(0, min(1, value))
    lock.unlock()
  }

  var stopped: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  /// The writer that has to stop when somebody cancels.
  fileprivate func use(_ writer: ProWriter?) {
    lock.lock()
    self.writer = writer
    lock.unlock()
    if stopped { writer?.cancel() }
  }

  /// Prepares all lanes and starts them.
  func work(_ writer: ProWriter) throws {}

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    let ticker = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      self.lock.lock()
      let now = self.share
      self.lock.unlock()
      progress(now)
    }
    RunLoop.main.add(ticker, forMode: .common)
    timer = ticker
    run { result in
      DispatchQueue.main.async {
        self.timer?.invalidate()
        self.timer = nil
        defer { try? FileManager.default.removeItem(at: self.temp) }
        done(result.flatMap { file in Result { try ProJob.place(file, in: self.folder, stem: self.stem, ext: file.pathExtension) } })
      }
    }
  }

  fileprivate func run(_ done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      do {
        if stopped { throw ProMovieError.cancelled }
        try? FileManager.default.removeItem(at: temp)
        let writer = try ProWriter(temp)
        lock.lock()
        self.writer = writer
        lock.unlock()
        try work(writer)
        writer.finish { error in
          if let error = error { done(.failure(error)) } else { done(.success(self.temp)) }
        }
      } catch { done(.failure(error)) }
    }
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let now = writer
    lock.unlock()
    now?.cancel()
  }
}

// MARK: - The whole playlist as one movie

/// Pictures and sounds are copied as they are, that takes seconds and loses nothing. Only what doesn't fit together is written again: the pictures if the clips
/// have another size or kind, the sound if that is different. Every new file is measured before anybody hears that it worked.
final class ProMerge: ProMovieTask {
  private let urls: [URL]
  /// How it was made, for the log and the tests.
  private(set) var copied = false, copiedSound = false
  private var films = [ProCopy](), leftovers = [URL]()

  init(_ urls: [URL], stem: String, folder: URL) {
    self.urls = urls
    super.init(stem: stem, folder: folder)
  }

  deinit { leftovers.forEach { try? FileManager.default.removeItem(at: $0) } }

  /// merged-24.12.26-05.06h
  static func name(_ date: Date = Date()) -> String {
    "merged-" + stamp(date)
  }

  /// 24.12.26-05.06h
  static func stamp(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "de_DE")
    f.dateFormat = "dd.MM.yy-HH.mm"
    return f.string(from: date) + "h"
  }

  private func spare() -> URL {
    let one = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    leftovers += ["", ".mp4", ".mov"].map { URL(fileURLWithPath: one.path + $0) }
    return one
  }

  private func goes(_ from: Double, _ to: Double) -> (Double) -> Bool {
    { [weak self] value in
      guard let self = self, !self.stopped else { return false }
      self.report(from + (to - from) * value)
      return true
    }
  }

  override fileprivate func run(_ done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      do {
        let clips = try read(), boxes = try? clips.map { try ProBoxes($0.asset.url) }
        if let boxes = boxes, ProBoxes.fit(boxes) {
          do {
            let whole = boxes.map { $0.whole }
            var file: URL
            if ProBoxes.soundsFit(boxes) {
              file = try ProBoxes.join(boxes, spare(), goes(0, 0.95))
              copiedSound = true
            } else {
              // Only the sound is different.
              let tone = try sound(clips, whole, goes(0, 0.5))
              file = try ProBoxes.join(boxes, heard: [(try ProBoxes(tone), whole.reduce(0, +))], spare(), goes(0.5, 0.95))
            }
            try check(file, whole, boxes)
            copied = true
            done(.success(file))
            return
          } catch {
            if stopped { throw ProMovieError.cancelled }
            // Better a little slower than a broken movie.
            copiedSound = false
          }
        }
        if stopped { throw ProMovieError.cancelled }
        done(.success(try encode(clips, boxes)))
      } catch { done(.failure(stopped ? ProMovieError.cancelled : error)) }
    }
  }

  /// Films that macOS or our own writer can't open are repacked first.
  private func read() throws -> [ProMovie.Clip] {
    let ready = urls.map { url -> ProMovie.Clip? in
      guard let clip = try? ProMovie.Clip(url) else { return nil }
      return (try? ProBoxes(url)) != nil || !ProCopy.possible(url) ? clip : nil
    }
    let missing = ready.filter { $0 == nil }.count
    guard missing > 0 else { return ready.compactMap { $0 } }
    var number = 0
    let all = try zip(urls, ready).map { (url, clip) -> ProMovie.Clip in
      if let clip = clip { return clip }
      let film = try ProCopy(url) { [weak self] value in
        guard let self = self, !self.stopped else { return false }
        self.report((Double(number) + value) / Double(missing) * 0.3)
        return true
      }
      number += 1
      films.append(film)
      return try ProMovie.Clip(film.url)
    }
    ahead = 0.3
    return all
  }

  // MARK: Checking

  enum Wrong: LocalizedError {
    case length(Double, Double), broken(Double)
    var errorDescription: String? {
      switch self {
      case .length(let is_, let should): return String(format: "The new video is %.2f s long instead of %.2f s, so it was not kept.", is_, should)
      case .broken(let at): return String(format: "The new video can’t be read at %.2f s, so it was not kept.", at)
      }
    }
  }

  /// Everything is there, picture and sound are equally long, no clip stands still, and it can be read on both sides of every join.
  private func check(_ file: URL, _ parts: [Double], _ sources: [ProBoxes]?) throws {
    let film = try ProBoxes(file), should = parts.reduce(0, +)
    guard film.isWhole, let first = film.lengths.first else { throw Wrong.broken(0) }
    guard abs(first - should) < 0.05 else { throw Wrong.length(first, should) }
    for one in film.lengths.dropFirst() where abs(one - first) > 0.05 { throw Wrong.length(one, first) }
    let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard asset.isPlayable, abs(asset.duration.seconds - should) < 0.1, let picture = asset.tracks(withMediaType: .video).first else { throw Wrong.length(asset.duration.seconds, should) }
    var at = 0.0
    for (n, part) in parts.enumerated() {
      // Clips with more than 60 pictures a second lose some of them when they are written again.
      if let source = sources?[n], Double(film.pictures(at, at + part)) < 0.9 * min(Double(source.pictures(0, part)), part * 60) - 2 { throw Wrong.broken(at) }
      for place in [at + min(0.05, part / 2), at + max(part / 2, part - 0.3)] {
        try Self.readable(asset, picture, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange], place)
        for tone in asset.tracks(withMediaType: .audio) { try Self.readable(asset, tone, ProWriter.pcm, place) }
      }
      at += part
    }
  }

  private static func readable(_ asset: AVAsset, _ track: AVAssetTrack, _ settings: [String: Any], _ place: Double) throws {
    let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    guard reader.canAdd(output) else { throw Wrong.broken(place) }
    reader.add(output)
    reader.timeRange = CMTimeRange(start: ProMovie.time(place), duration: ProMovie.time(0.2))
    guard reader.startReading() else { throw reader.error ?? Wrong.broken(place) }
    while output.copyNextSampleBuffer() != nil {}
    // Nothing at all is fine, a clip may be silent.
    if reader.status == .failed { throw reader.error ?? Wrong.broken(place) }
  }

  // MARK: Writing again

  /// Waits for a writer. Only called in the background.
  private func finish(_ writer: ProWriter) throws {
    let wait = DispatchSemaphore(value: 0)
    var bad: Error?
    writer.finish { bad = $0; wait.signal() }
    wait.wait()
    use(nil)
    if let bad = bad { throw bad }
  }

  /// One sound for all clips, each of them exactly at its place. As many channels as the richest one has.
  private func sound(_ clips: [ProMovie.Clip], _ whole: [Double], _ goes: @escaping (Double) -> Bool) throws -> URL {
    let movie = AVMutableComposition()
    guard let lane = movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
    var channels = 1, rate = 0.0, at = 0.0
    for (clip, length) in zip(clips, whole) {
      if let tone = clip.asset.tracks(withMediaType: .audio).first {
        for one in tone.formatDescriptions {
          guard let d = CMAudioFormatDescriptionGetStreamBasicDescription(one as! CMAudioFormatDescription)?.pointee else { continue }
          channels = max(channels, Int(d.mChannelsPerFrame))
          rate = max(rate, d.mSampleRate)
        }
        let range = CMTimeRange(start: .zero, end: ProMovie.time(length)).intersection(tone.timeRange)
        if range.duration.seconds > 0 { try lane.insertTimeRange(range, of: tone, at: ProMovie.time(at) + range.start) }
      }
      at += length
    }
    rate = rate > 44_100.5 ? 48_000 : 44_100
    channels = channels > 2 ? 6 : 2
    var layout = AudioChannelLayout()
    layout.mChannelLayoutTag = channels == 6 ? kAudioChannelLayoutTag_MPEG_5_1_D : kAudioChannelLayoutTag_Stereo
    let form = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size - MemoryLayout<AudioChannelDescription>.size)
    let raw: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                              AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVChannelLayoutKey: form]
    let target = URL(fileURLWithPath: spare().path + ".mp4"), writer = try ProWriter(target)
    // As much as the format takes, so nobody hears a difference.
    var press: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVChannelLayoutKey: form]
    for bits in channels == 6 ? [768_000, 640_000, 512_000, 384_000] : [320_000, 256_000] {
      press[AVEncoderBitRateKey] = bits
      if writer.canWrite(press, .audio) { break }
    }
    use(writer)
    let reader = try AVAssetReader(asset: movie), output = AVAssetReaderAudioMixOutput(audioTracks: [lane], audioSettings: raw), input = AVAssetWriterInput(mediaType: .audio, outputSettings: press)
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    try writer.add(input)
    try writer.read(reader)
    try writer.begin()
    let pump = ProWriter.pump(output, reader, input, writer)
    writer.lane(input, "sound") { goes(0.5) ? try pump() : false }
    try finish(writer)
    return target
  }

  private static func move(_ piece: CMSampleBuffer, by offset: CMTime) throws -> CMSampleBuffer {
    if offset == .zero { return piece }
    var time = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(piece), presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(piece) + offset, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: piece, sampleTimingEntryCount: 1, sampleTimingArray: &time, sampleBufferOut: &copy) == noErr,
          let result = copy else { throw CocoaError(.fileReadCorruptFile) }
    return result
  }

  /// The clips don't fit together, so all pictures are drawn again: with so much data that nobody sees a difference, and with 10 bits and HDR if the clips have that.
  private func encode(_ clips: [ProMovie.Clip], _ boxes: [ProBoxes]?) throws -> URL {
    let edit = try ProMovie.join(clips).1, whole = clips.map { $0.whole.seconds }, size = edit.renderSize
    var deep = false, most = 0.0, light = Set<String>()
    for clip in clips {
      most = max(most, Double(clip.video.estimatedDataRate))
      for one in clip.video.formatDescriptions {
        let format = one as! CMFormatDescription
        func value(_ key: CFString) -> Any? { CMFormatDescriptionGetExtension(format, extensionKey: key) }
        let atoms = value(kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        if let box = atoms?["hvcC"] as? Data, box.count > 18, box[box.startIndex + 17] & 7 > 0 { deep = true }
        if CMFormatDescriptionGetMediaSubType(format) != kCMVideoCodecType_HEVC, let bits = value(kCMFormatDescriptionExtension_BitsPerComponent) as? Int, bits > 8 { deep = true }
        light.insert(clip.video.hasMediaCharacteristic(.containsHDRVideo) ? value(kCMFormatDescriptionExtension_TransferFunction) as? String ?? "" : "")
      }
    }
    // HDR only if all clips have the same kind of it, otherwise nobody could show it right.
    var colours = (AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_709_2)
    if light.count == 1, let one = light.first, [AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoTransferFunction_ITU_R_2100_HLG].contains(one) {
      colours = (AVVideoColorPrimaries_ITU_R_2020, one, AVVideoYCbCrMatrix_ITU_R_2020)
      deep = true
    }
    (edit.colorPrimaries, edit.colorTransferFunction, edit.colorYCbCrMatrix) = colours
    let rate = 1 / max(0.001, edit.frameDuration.seconds), points = Double(size.width * size.height) * rate
    let writer = try ProWriter(URL(fileURLWithPath: spare().path + ".mp4"))
    func settings(_ deep: Bool) -> [String: Any] {
      let bits = min(200_000_000, max(10_000_000, points * (deep ? 0.3 : 0.4), most * (deep ? 1.5 : 2)))
      return [AVVideoCodecKey: deep ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
              AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: colours.0, AVVideoTransferFunctionKey: colours.1, AVVideoYCbCrMatrixKey: colours.2],
              AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(bits), AVVideoExpectedSourceFrameRateKey: Int(rate.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 2,
                                                AVVideoProfileLevelKey: deep ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel,
                                                AVVideoAllowFrameReorderingKey: true] as [String: Any]]
    }
    let wanted = settings(deep)
    guard writer.canWrite(wanted, .video) else { throw CocoaError(.fileWriteUnknown) }
    use(writer)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: wanted), total = max(0.1, whole.reduce(0, +))
    input.mediaTimeScale = 120_000
    try writer.add(input)
    writer.end = CMTime(seconds: total, preferredTimescale: 120_000)
    try writer.begin()
    // One clip after another, each with a reader of its own. The last picture of a clip waits for the end of its sound.
    var index = 0, start = CMTime.zero, reader: AVAssetReader?, output: AVAssetReaderVideoCompositionOutput?
    writer.lane(input, "picture") { [weak self] in
      while index < clips.count {
        if reader == nil {
          let (movie, look) = try ProMovie.join([clips[index]], like: edit)
          let next = try AVAssetReader(asset: movie), out = AVAssetReaderVideoCompositionOutput(videoTracks: movie.tracks(withMediaType: .video), videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
          out.videoComposition = look
          out.alwaysCopiesSampleData = false
          guard next.canAdd(out) else { throw CocoaError(.fileReadCorruptFile) }
          next.add(out)
          try writer.read(next)
          (reader, output) = (next, out)
        }
        guard let piece = output?.copyNextSampleBuffer() else {
          if let bad = reader, bad.status == .failed { throw bad.error ?? CocoaError(.fileReadCorruptFile) }
          (reader, output) = (nil, nil)
          start = start + clips[index].whole
          index += 1
          continue
        }
        let moved = try Self.move(piece, by: start + clips[index].range.start)
        guard input.append(moved) else { throw writer.error }
        self?.report(CMSampleBufferGetPresentationTimeStamp(moved).seconds / total * 0.85)
        return true
      }
      return false
    }
    try finish(writer)
    let film = try ProBoxes(writer.file)
    var file: URL?
    // The sound doesn't have to suffer from that.
    if let boxes = boxes, ProBoxes.soundsFit(boxes) {
      file = try? ProBoxes.join([film], heard: Array(zip(boxes, whole)).map { ($0.0, $0.1) }, spare(), goes(0.85, 0.95))
      if let made = file { do { try check(made, whole, boxes); copiedSound = true } catch { file = nil } }
      if stopped { throw ProMovieError.cancelled }
    }
    if file == nil {
      let tone = try sound(clips, whole, goes(0.85, 0.93))
      file = try ProBoxes.join([film], heard: [(try ProBoxes(tone), whole.reduce(0, +))], spare(), goes(0.93, 0.95))
    }
    guard let made = file else { throw CocoaError(.fileWriteUnknown) }
    try check(made, whole, boxes)
    return made
  }
}

// MARK: - 4:3 for tube televisions

/// 720 × 576 or 720 × 480 with the pixels of a television, H.264 and AAC. The PlayStation 3 with Movian plays that from its own chip,
/// one line of the film for one line of the tube.
final class ProTubeJob: ProMovieTask {
  private let movie: AVComposition, format: ProTube, region: CGRect, box: CGRect, transform: CGAffineTransform

  /// `movie` holds the parts that stay, `video` is the track of the source, `edges` count in the upright picture.
  init(_ movie: AVComposition, video: AVAssetTrack, edges: ProEdges, format: ProTube, stem: String, folder: URL) throws {
    guard movie.tracks(withMediaType: .video).first != nil else { throw CocoaError(.fileReadCorruptFile) }
    self.movie = movie
    self.format = format
    transform = video.preferredTransform
    box = CGRect(origin: .zero, size: video.naturalSize).applying(transform).standardized
    let part = edges.part(box.size)
    func even(_ v: CGFloat) -> CGFloat { (v / 2).rounded() * 2 }
    let x = even(part.minX * box.width), y = even(part.minY * box.height)
    region = CGRect(x: x, y: y, width: max(16, min(even(part.width * box.width), floor((box.width - x) / 2) * 2)),
                    height: max(16, min(even(part.height * box.height), floor((box.height - y) / 2) * 2)))
    super.init(stem: stem, folder: folder)
  }

  static func pictureSettings(_ format: ProTube, fps: Double) -> [String: Any] {
    [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: ProTube.width, AVVideoHeightKey: format.lines,
     AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
     AVVideoCompressionPropertiesKey: [
      AVVideoAverageBitRateKey: fps > 31 ? 8_000_000 : 5_500_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      AVVideoMaxKeyFrameIntervalDurationKey: 2, AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()), AVVideoAllowFrameReorderingKey: true,
      AVVideoPixelAspectRatioKey: [AVVideoPixelAspectRatioHorizontalSpacingKey: format.pixel.0, AVVideoPixelAspectRatioVerticalSpacingKey: format.pixel.1]] as [String: Any]]
  }

  override func work(_ writer: ProWriter) throws {
    guard let track = movie.tracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
    let edit = AVMutableVideoComposition(), layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track), whole = AVMutableVideoCompositionInstruction()
    edit.renderSize = region.size
    var step = track.minFrameDuration
    if !step.isNumeric || step.seconds <= 0 { step = CMTime(value: 1000, timescale: CMTimeScale(max(1, track.nominalFrameRate) * 1000)) }
    if step.seconds < 1 / 60.5 { step = CMTime(value: 1, timescale: 60) }
    edit.frameDuration = step
    // Movies with more colours and light become normal ones, the tube doesn't know HDR.
    edit.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    edit.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    edit.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -box.minX - region.minX, y: -box.minY - region.minY)), at: .zero)
    whole.timeRange = CMTimeRange(start: .zero, duration: movie.duration)
    whole.layerInstructions = [layer]
    edit.instructions = [whole]

    let reader = try AVAssetReader(asset: movie)
    let kind = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kind])
    output.videoComposition = edit
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    let settings = Self.pictureSettings(format, fps: 1 / step.seconds)
    guard writer.canWrite(settings, .video) else { throw CocoaError(.fileWriteUnknown) }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let lines = format.lines
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kind, kCVPixelBufferWidthKey as String: ProTube.width, kCVPixelBufferHeightKey as String: lines,
      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
    try writer.add(input)
    let play = try writer.sound(movie, movie.tracks(withMediaType: .audio))
    try writer.read(reader)
    try writer.begin()
    let total = max(0.1, movie.duration.seconds)
    writer.lane(input, "picture") { [weak self] in
      guard let piece = output.copyNextSampleBuffer() else {
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return false
      }
      guard let from = CMSampleBufferGetImageBuffer(piece) else { return true }
      var small: CVPixelBuffer?
      guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &small) == kCVReturnSuccess, let to = small,
            Self.shrink(from, to) else { throw CocoaError(.fileWriteUnknown) }
      let time = CMSampleBufferGetPresentationTimeStamp(piece)
      guard adaptor.append(to, withPresentationTime: time) else { throw writer.error }
      self?.report(time.seconds / total)
      return true
    }
    play?()
  }

  /// A good filter, otherwise fine lines would flicker on the television.
  static func shrink(_ from: CVPixelBuffer, _ to: CVPixelBuffer) -> Bool {
    CVPixelBufferLockBaseAddress(from, .readOnly)
    CVPixelBufferLockBaseAddress(to, [])
    defer {
      CVPixelBufferUnlockBaseAddress(from, .readOnly)
      CVPixelBufferUnlockBaseAddress(to, [])
    }
    func plane(_ b: CVPixelBuffer, _ i: Int) -> vImage_Buffer {
      vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(b, i), height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(b, i)),
                    width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(b, i)), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(b, i))
    }
    guard CVPixelBufferGetPlaneCount(from) == 2, CVPixelBufferGetPlaneCount(to) == 2 else { return false }
    var light = plane(from, 0), lightOut = plane(to, 0), colour = plane(from, 1), colourOut = plane(to, 1)
    let fine = vImage_Flags(kvImageHighQualityResampling)
    guard vImageScale_Planar8(&light, &lightOut, nil, fine) == kvImageNoError, vImageScale_CbCr8(&colour, &colourOut, nil, fine) == kvImageNoError else { return false }
    for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                         (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
      CVBufferSetAttachment(to, key, value, .shouldPropagate)
    }
    return true
  }
}
