//
//  ProMovies.swift
//  IINA Pro
//
//  Movies that the export of the system can't write: joined without encoding, and 4:3 for tube televisions. And films that it can't read.
//

import Accelerate
import AVFoundation
import Foundation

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

  init(_ file: URL) throws {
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
        done(result.flatMap { file in Result { try ProJob.place(file, in: self.folder, stem: self.stem, ext: "mp4") } })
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

/// Clips of the same kind are put together without encoding, that takes seconds and loses nothing. All others are drawn into one new movie.
final class ProMerge: ProMovieTask {
  private let urls: [URL]
  private var encoder: ProJob?
  /// How it was made, for the log and the tests.
  private(set) var copied = false
  private var films = [ProCopy]()

  init(_ urls: [URL], stem: String, folder: URL) {
    self.urls = urls
    super.init(stem: stem, folder: folder)
  }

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

  /// What a decoder has to know before the first picture. Only clips with the same description fit together.
  private static func recipe(_ track: AVAssetTrack) -> (CMFormatDescription, Data)? {
    guard track.formatDescriptions.count == 1 else { return nil }
    let format = track.formatDescriptions[0] as! CMFormatDescription
    let kind = CMFormatDescriptionGetMediaSubType(format)
    guard [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains(kind),
          let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
          let box = (atoms["avcC"] ?? atoms["hvcC"]) as? Data else { return nil }
    return (format, box)
  }

  static func alike(_ clips: [ProMovie.Clip]) -> Bool {
    guard let first = clips.first, let (format, box) = recipe(first.video) else { return false }
    let size = CMVideoFormatDescriptionGetDimensions(format), kind = CMFormatDescriptionGetMediaSubType(format)
    return clips.allSatisfy { clip in
      guard let (other, its) = recipe(clip.video), its == box, CMFormatDescriptionGetMediaSubType(other) == kind else { return false }
      let d = CMVideoFormatDescriptionGetDimensions(other)
      return d.width == size.width && d.height == size.height && clip.video.preferredTransform == first.video.preferredTransform &&
        clip.video.naturalSize == first.video.naturalSize
    }
  }

  override fileprivate func run(_ done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      do {
        let clips = try read()
        guard Self.alike(clips) else { encode(clips, done); return }
        copied = true
        self.clips = clips
        copy { result in
          let length = clips.reduce(0) { $0 + $1.range.duration.seconds }
          if case .success(let file) = result, self.complete(file, length) { done(result); return }
          if self.stopped { done(.failure(ProMovieError.cancelled)); return }
          // Better a little slower than a broken movie.
          self.copied = false
          self.encode(clips, done)
        }
      } catch { done(.failure(error)) }
    }
  }
  private var clips = [ProMovie.Clip]()

  /// Films that macOS can't open are repacked first.
  private func read() throws -> [ProMovie.Clip] {
    let ready = urls.map { try? ProMovie.Clip($0) }, missing = ready.filter { $0 == nil }.count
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

  private func copy(_ done: @escaping (Result<URL, Error>) -> Void) { super.run(done) }

  /// Whether the finished file is as long as it should be and its pictures can be read.
  private func complete(_ file: URL, _ length: Double) -> Bool {
    let asset = AVURLAsset(url: file)
    return asset.isPlayable && abs(asset.duration.seconds - length) < 0.3 && asset.tracks(withMediaType: .video).count == 1
  }

  private func encode(_ clips: [ProMovie.Clip], _ done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.main.async { [self] in
      do {
        if stopped { throw ProMovieError.cancelled }
        let (movie, edit) = try ProMovie.join(clips)
        // The finished file goes to the temporary folder first and from there to its place, like the other one.
        let job = try ProJob(movie, edit: edit, stem: temp.deletingPathExtension().lastPathComponent + "-e", folder: temp.deletingLastPathComponent())
        encoder = job
        job.start(progress: { [weak self] in self?.report($0) }, done: done)
      } catch { done(.failure(error)) }
    }
  }

  override func cancel() {
    super.cancel()
    DispatchQueue.main.async { self.encoder?.cancel() }
  }

  override func work(_ writer: ProWriter) throws {
    guard let first = clips.first, let (format, _) = Self.recipe(first.video) else { throw CocoaError(.fileReadCorruptFile) }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
    input.transform = first.video.preferredTransform
    // Precise enough for 24, 25, 30 and 60 pictures and for 23.976.
    input.mediaTimeScale = 120_000
    try writer.add(input)
    let sounds = AVMutableComposition()
    var track: AVMutableCompositionTrack?, cursor = CMTime.zero, places = [CMTime]()
    for clip in clips {
      places.append(cursor)
      try ProMovie.add(clip, to: sounds, &track, at: cursor)
      cursor = cursor + clip.range.duration
    }
    let play = try writer.sound(sounds, sounds.tracks(withMediaType: .audio))
    try writer.begin()
    let total = max(0.1, cursor.seconds), clips = self.clips
    var index = 0, reader: AVAssetReader?, output: AVAssetReaderTrackOutput?
    writer.lane(input, "picture") { [weak self] in
      while index < clips.count {
        if reader == nil {
          let next = try AVAssetReader(asset: clips[index].asset), out = AVAssetReaderTrackOutput(track: clips[index].video, outputSettings: nil)
          out.alwaysCopiesSampleData = false
          guard next.canAdd(out) else { throw CocoaError(.fileReadCorruptFile) }
          next.add(out)
          try writer.read(next)
          (reader, output) = (next, out)
        }
        guard let piece = output?.copyNextSampleBuffer() else {
          if let bad = reader, bad.status == .failed { throw bad.error ?? CocoaError(.fileReadCorruptFile) }
          (reader, output) = (nil, nil)
          index += 1
          continue
        }
        guard CMSampleBufferGetNumSamples(piece) > 0 else { continue }
        let moved = try Self.move(piece, by: places[index] + Self.lead(clips[index]))
        guard input.append(moved) else { throw writer.error }
        self?.report(CMSampleBufferGetPresentationTimeStamp(moved).seconds / total)
        return true
      }
      return false
    }
    play?()
  }

  /// Pictures come with the time they have in the file. Often the first one is a little later than zero there, and a note in the file takes
  /// that away again. Without looking at the note the picture would come after its sound.
  private static func lead(_ clip: ProMovie.Clip) -> CMTime {
    guard let map = clip.video.segments.first(where: { !$0.isEmpty })?.timeMapping else { return CMTime.zero - clip.range.start }
    return map.target.start - map.source.start - clip.range.start
  }

  private static func move(_ piece: CMSampleBuffer, by offset: CMTime) throws -> CMSampleBuffer {
    var count = 0
    CMSampleBufferGetSampleTimingInfoArray(piece, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
    var times = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(1, count))
    guard CMSampleBufferGetSampleTimingInfoArray(piece, entryCount: times.count, arrayToFill: &times, entriesNeededOut: &count) == noErr else {
      throw CocoaError(.fileReadCorruptFile)
    }
    for i in times.indices {
      times[i].presentationTimeStamp = times[i].presentationTimeStamp + offset
      if times[i].decodeTimeStamp.isValid { times[i].decodeTimeStamp = times[i].decodeTimeStamp + offset }
    }
    var copy: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: piece, sampleTimingEntryCount: times.count, sampleTimingArray: &times,
                                                sampleBufferOut: &copy) == noErr, let result = copy else { throw CocoaError(.fileReadCorruptFile) }
    return result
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
