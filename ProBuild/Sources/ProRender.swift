//
//  ProRender.swift
//  IINA Pro
//
//  Saves a film the way it is seen: with its look, smooth, in 4K, or following somebody. The original is never changed.
//

import AVFoundation
import Cocoa
import Metal
import VideoToolbox

/// A part of a film as a new movie, drawn picture by picture with the graphics chip.
final class ProFilmJob: ProMovieTask {
  struct Plan {
    var url: URL, from = 0.0, to = 0.0
    var style: ProStyle?, smooth = false, trail: ProTrail?
    /// What is seen of the upright picture, then mirrored and turned by hand.
    var part = ProSource.whole, mirror = false, flip = false, turn = 0
    /// 3840 pixels on the long side.
    var four = false
    /// The sound track that is heard. nil: the first one.
    var sound: CMPersistentTrackID?
    /// Pictures a second for smooth movement.
    var beat = 60.0
  }

  private let plan: Plan, gpu: ProGPU, asset: AVURLAsset, track: AVAssetTrack, brush: ProBrush
  /// How the picture lies in the file: turned to the right by this much, and its size when it stands upright.
  private let lies: Int, upright: CGSize
  let size: CGSize
  private var smooth: ProSmooth?
  /// Apple's network for larger pictures, if this Mac has it.
  private var mind: ProEnlarger?
  private(set) var usedMind = false

  init(_ plan: Plan, _ gpu: ProGPU, stem: String, folder: URL) throws {
    let asset = AVURLAsset(url: plan.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard let track = asset.tracks(withMediaType: .video).first, track.isDecodable else { throw ProMovieError.unsupported(plan.url.lastPathComponent) }
    var plan = plan
    let length = asset.duration.seconds
    if plan.to <= plan.from { (plan.from, plan.to) = (0, length) }
    plan.from = max(0, plan.from)
    plan.to = min(length, plan.to)
    guard plan.to - plan.from >= 0.1 else { throw ProMovieError.tooShort }
    (self.plan, self.gpu, self.asset, self.track) = (plan, gpu, asset, track)
    brush = ProBrush(gpu)
    let m = track.preferredTransform
    lies = ((Int((atan2(m.b, m.a) * 180 / .pi / 90).rounded()) * 90) % 360 + 360) % 360
    upright = CGRect(origin: .zero, size: track.naturalSize).applying(m).standardized.size
    let cut = plan.trail?.part(plan.from, upright.width / max(1, upright.height)) ?? plan.part
    var w = upright.width * cut.width, h = upright.height * cut.height
    if plan.four { let k = max(1, 3840 / max(w, h)); w *= k; h *= k }
    if plan.turn % 180 != 0 { swap(&w, &h) }
    func even(_ v: CGFloat) -> CGFloat { max(16, (v / 2).rounded() * 2) }
    size = CGSize(width: even(w), height: even(h))
    super.init(stem: stem, folder: folder)
  }

  /// What the numbers of the colours mean. Films with more colours and light become normal ones.
  private var colours: [String: Any] {
    let normal = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    guard !track.hasMediaCharacteristic(.containsHDRVideo), let first = track.formatDescriptions.first else { return normal }
    let format = first as! CMFormatDescription
    func value(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
    guard let a = value(kCMFormatDescriptionExtension_ColorPrimaries), let b = value(kCMFormatDescriptionExtension_TransferFunction), let c = value(kCMFormatDescriptionExtension_YCbCrMatrix),
          [AVVideoColorPrimaries_ITU_R_709_2, AVVideoColorPrimaries_SMPTE_C, AVVideoColorPrimaries_P3_D65].contains(a), b == AVVideoTransferFunction_ITU_R_709_2,
          [AVVideoYCbCrMatrix_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_601_4].contains(c) else { return normal }
    return [AVVideoColorPrimariesKey: a, AVVideoTransferFunctionKey: b, AVVideoYCbCrMatrixKey: c]
  }

  private func settings(_ rate: Double) -> [String: Any] {
    let many = Double(size.width * size.height), large = max(size.width, size.height) > 2560
    // Enough for grain and fine lines, a film of 1080 lines gets about 20 million bits a second.
    let bits = many * min(60, max(24, rate)) * (large ? 0.16 : 0.32) * (plan.style == .tv || plan.style == .digicam ? 1.3 : 1)
    var press: [String: Any] = [AVVideoAverageBitRateKey: Int(max(3_000_000, min(90_000_000, bits))), AVVideoExpectedSourceFrameRateKey: Int(rate.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 2,
                                AVVideoAllowFrameReorderingKey: true]
    if !large { press[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
    return [AVVideoCodecKey: large ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: colours, AVVideoCompressionPropertiesKey: press]
  }

  override func cancel() {
    super.cancel()
    smooth?.close()
  }

  override func work(_ writer: ProWriter) throws {
    let rate = plan.smooth ? plan.beat : Double(track.nominalFrameRate > 1 ? track.nominalFrameRate : 25), total = plan.to - plan.from
    let wanted = settings(rate)
    guard writer.canWrite(wanted, .video) else { throw CocoaError(.fileWriteUnknown) }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: wanted)
    input.mediaTimeScale = 60000
    let pen = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: ProGPU.pixels.merging([
      kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)]) { $1 })
    try writer.add(input)

    let tones = asset.tracks(withMediaType: .audio), heard = tones.first { $0.trackID == plan.sound } ?? tones.first { $0.isEnabled } ?? tones.first
    let sound = AVMutableComposition(), range = CMTimeRange(start: ProMovie.time(plan.from), end: ProMovie.time(plan.to))
    if let heard = heard, let lane = sound.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
      let shared = range.intersection(heard.timeRange)
      if shared.duration.seconds > 0 { try lane.insertTimeRange(shared, of: heard, at: shared.start - range.start) }
    }
    let play = try writer.sound(sound, sound.tracks(withMediaType: .audio).filter { $0.timeRange.duration.seconds > 0 })
    writer.end = CMTime(seconds: total, preferredTimescale: 60000)
    if plan.four { mind = ProEnlarger.make(track.naturalSize, CGSize(width: size.width, height: size.height)) }

    let next = plan.smooth ? smoothly(total) : try plainly(writer, total)
    try writer.begin()
    var count = 0
    writer.lane(input, "picture") { [weak self] in
      guard let self = self else { return false }
      guard let (time, film, hold) = try next() else {
        if count == 0, !self.stopped { throw CocoaError(.fileReadCorruptFile) }
        return false
      }
      var paper: CVPixelBuffer?
      guard let pool = pen.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &paper) == kCVReturnSuccess, let to = paper, let sheet = self.gpu.sheet(to) else { throw CocoaError(.fileWriteUnknown) }
      count += 1
      try self.paint(film, sheet, time + self.plan.from, Float(count % 4096))
      withExtendedLifetime(hold) {}
      for (key, value) in [(kCVImageBufferColorPrimariesKey, AVVideoColorPrimariesKey), (kCVImageBufferTransferFunctionKey, AVVideoTransferFunctionKey), (kCVImageBufferYCbCrMatrixKey, AVVideoYCbCrMatrixKey)] {
        if let text = self.colours[value] as? String { CVBufferSetAttachment(to, key, text as CFString, .shouldPropagate) }
      }
      guard pen.append(to, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60000)) else { throw writer.error }
      self.report(time / total)
      return true
    }
    play?()
  }

  /// Every picture of the film at its own time.
  private func plainly(_ writer: ProWriter, _ total: Double) throws -> () throws -> (Double, MTLTexture, Any)? {
    let reader = try AVAssetReader(asset: asset)
    var settings = ProGPU.pixels
    if track.hasMediaCharacteristic(.containsHDRVideo) { settings[AVVideoColorPropertiesKey] = colours }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    let lead = ProSmooth.lead(asset, track), step = 1 / Double(track.nominalFrameRate > 1 ? track.nominalFrameRate : 25)
    // A little more on both sides, the picture that is seen at the first moment may have begun before it.
    let room = 3 * step + abs(lead)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, plan.from - room), preferredTimescale: 60000), end: CMTime(seconds: plan.to + room, preferredTimescale: 60000))
    try writer.read(reader)
    var early: (Double, ProFrame)?, last = -1.0
    return { [self] in
      if let (time, frame) = waiting { waiting = nil; last = time; return (time, try larger(frame), frame) }
      while true {
        guard let piece = output.copyNextSampleBuffer() else {
          if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
          defer { early = nil }
          return try early.map { (0, try larger($0.1), $0.1) }
        }
        guard let buffer = CMSampleBufferGetImageBuffer(piece) else { continue }
        let time = CMSampleBufferGetPresentationTimeStamp(piece).seconds + lead - plan.from
        if time >= total - 0.0005 { reader.cancelReading(); defer { early = nil }; return try early.map { (0, try larger($0.1), $0.1) } }
        guard let frame = ProFrame(buffer, time, gpu) else { throw CocoaError(.fileReadCorruptFile) }
        if time < 0.0005 { early = (time, frame); continue }
        if let first = early {
          // The picture before stays the first one until this one comes.
          early = nil
          if time > 0.004 { waiting = (time, frame); last = 0; return (0, try larger(first.1), first.1) }
        }
        guard time > last else { continue }
        last = time
        return (time, try larger(frame), frame)
      }
    }
  }
  private var waiting: (Double, ProFrame)?

  /// A new picture for every beat, wherever the film has none.
  private func smoothly(_ total: Double) -> () throws -> (Double, MTLTexture, Any)? {
    let ahead = ProSmooth(asset, track, gpu)
    smooth = ahead
    ahead.start(at: plan.from)
    var number = 0
    return { [self] in
      let time = Double(number) / plan.beat, at = plan.from + time
      guard time < total - 0.0005, !stopped, let (pair, part) = ahead.wait(at) else { ahead.close(); return nil }
      number += 1
      if pair.cut || part < 0.004 { return (time, try larger(pair.a), pair) }
      guard let to = brush.sheet("M", (pair.a.sheet.width, pair.a.sheet.height), .bgra8Unorm), let work = gpu.queue.makeCommandBuffer() else { throw CocoaError(.fileWriteUnknown) }
      brush.draw("BETWEEN", to, [pair.a.sheet, pair.b.sheet, pair.forth, pair.back], work, SIMD4(part, 0.02, 0, 0))
      work.commit()
      return (time, to, pair)
    }
  }

  private func larger(_ frame: ProFrame) throws -> MTLTexture {
    guard let mind = mind else { return frame.sheet }
    if let sheet = mind.enlarge(frame, gpu) { usedMind = true; return sheet }
    self.mind = nil
    return frame.sheet
  }

  private func paint(_ film: MTLTexture, _ paper: MTLTexture, _ second: Double, _ seed: Float) throws {
    guard let work = gpu.queue.makeCommandBuffer() else { throw CocoaError(.fileWriteUnknown) }
    let cut = plan.trail?.part(second, upright.width / max(1, upright.height)) ?? plan.part, turned = plan.turn % 180 != 0
    // The size that the whole picture would have in the new film.
    let whole = CGSize(width: (turned ? size.height : size.width) / cut.width, height: (turned ? size.width : size.height) / cut.height)
    let out = lies % 180 != 0 ? CGSize(width: whole.height, height: whole.width) : whole, seen = lies % 180 != 0 ? CGSize(width: upright.height, height: upright.width) : upright
    var picture = film
    let style = plan.style ?? (plan.four && mind == nil ? .sharp : nil)
    if let style = style { picture = brush.look(style, film, seen: seen, out: out, seed: seed, work) }
    if plan.turn % 360 == 0 {
      brush.show(picture, paper, turn: lies, part: cut, mirror: plan.mirror, flip: plan.flip, work)
    } else if let middle = brush.sheet("R", turned ? (Int(size.height), Int(size.width)) : (Int(size.width), Int(size.height)), .bgra8Unorm) {
      brush.show(picture, middle, turn: lies, part: cut, mirror: plan.mirror, flip: plan.flip, work)
      brush.show(middle, paper, turn: plan.turn, work)
    }
    work.commit()
    work.waitUntilCompleted()
    if let error = work.error { throw error }
  }
}

// MARK: - Apple's network for larger pictures

/// Paints four times as many pixels with a trained network of macOS. Only on Macs with an M chip and only when the system has the model.
class ProEnlarger {
  func enlarge(_ frame: ProFrame, _ gpu: ProGPU) -> MTLTexture? { nil }

  static func make(_ from: CGSize, _ to: CGSize) -> ProEnlarger? {
    #if arch(arm64)
    if #available(macOS 26.0, *) { return ProMind(Int(from.width), Int(from.height), to) }
    #endif
    return nil
  }

  enum State { case no, load, ready }

  /// Whether this film could be enlarged that way, and whether macOS has to fetch the model first.
  static func state(_ from: CGSize) -> State {
    #if arch(arm64)
    if #available(macOS 26.0, *), let config = ProMind.config(Int(from.width), Int(from.height)) { return config.configurationModelStatus == .ready ? .ready : .load }
    #endif
    return .no
  }

  /// macOS fetches the model. The part that is there is reported on the main thread.
  static func fetch(_ from: CGSize, _ progress: @escaping (Double) -> Void, _ done: @escaping (Bool) -> Void) {
    #if arch(arm64)
    if #available(macOS 26.0, *), let config = ProMind.config(Int(from.width), Int(from.height)) {
      let timer = Timer(timeInterval: 0.3, repeats: true) { _ in progress(Double(config.configurationModelPercentageAvailable)) }
      RunLoop.main.add(timer, forMode: .common)
      config.downloadConfigurationModel { error in
        DispatchQueue.main.async {
          timer.invalidate()
          done(error == nil && config.configurationModelStatus == .ready)
        }
      }
      return
    }
    #endif
    done(false)
  }
}

#if arch(arm64)
@available(macOS 26.0, *)
private final class ProMind: ProEnlarger {
  private let processor = VTFrameProcessor(), config: VTSuperResolutionScalerConfiguration, size: CGSize
  private var into: CVPixelBufferPool?, outof: CVPixelBufferPool?, first: VTPixelTransferSession?, second: VTPixelTransferSession?
  private var before: (VTFrameProcessorFrame, VTFrameProcessorFrame)?, checked = false

  static func config(_ w: Int, _ h: Int) -> VTSuperResolutionScalerConfiguration? {
    guard VTSuperResolutionScalerConfiguration.isSupported, let factor = VTSuperResolutionScalerConfiguration.supportedScaleFactors.sorted().first(where: { $0 >= 2 }) else { return nil }
    // A film may be 1920 x 1080 at most, single pictures may also stand upright.
    let kind: VTSuperResolutionScalerConfiguration.InputType = w <= 1920 && h <= 1080 ? .video : .image
    return VTSuperResolutionScalerConfiguration(frameWidth: w, frameHeight: h, scaleFactor: factor, inputType: kind, usePrecomputedFlow: false, qualityPrioritization: .normal,
                                                revision: VTSuperResolutionScalerConfiguration.defaultRevision)
  }

  init?(_ w: Int, _ h: Int, _ to: CGSize) {
    guard let config = Self.config(w, h), config.configurationModelStatus == .ready, (try? processor.startSession(configuration: config)) != nil else { return nil }
    self.config = config
    // Not larger than what is needed, the rest is only made smaller again.
    let k = min(CGFloat(config.scaleFactor), max(to.width, to.height) / CGFloat(max(w, h)))
    size = CGSize(width: (CGFloat(w) * k / 2).rounded() * 2, height: (CGFloat(h) * k / 2).rounded() * 2)
    super.init()
    let extra: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    CVPixelBufferPoolCreate(nil, nil, config.sourcePixelBufferAttributes.merging(extra) { a, _ in a } as CFDictionary, &into)
    CVPixelBufferPoolCreate(nil, nil, config.destinationPixelBufferAttributes.merging(extra) { a, _ in a } as CFDictionary, &outof)
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &first)
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &second)
    if let second = second { VTSessionSetProperty(second, key: kVTPixelTransferPropertyKey_DownsamplingMode, value: kVTDownsamplingMode_Average) }
  }

  deinit { processor.endSession() }

  override func enlarge(_ frame: ProFrame, _ gpu: ProGPU) -> MTLTexture? {
    var a: CVPixelBuffer?, b: CVPixelBuffer?
    guard let into = into, let outof = outof, let first = first, let second = second, CVPixelBufferPoolCreatePixelBuffer(nil, into, &a) == kCVReturnSuccess, CVPixelBufferPoolCreatePixelBuffer(nil, outof, &b) == kCVReturnSuccess,
          let source = a, let target = b, let result = ProGPU.buffer(Int(size.width), Int(size.height)) else { return nil }
    CVBufferPropagateAttachments(frame.buffer, source)
    guard VTPixelTransferSessionTransferImage(first, from: frame.buffer, to: source) == noErr else { return nil }
    let time = CMTime(seconds: max(0, frame.time) + 1, preferredTimescale: 60000)
    guard let now = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: time), let new = VTFrameProcessorFrame(buffer: target, presentationTimeStamp: time) else { return nil }
    let old = config.inputType == .video ? before : nil
    guard let order = VTSuperResolutionScalerParameters(sourceFrame: now, previousFrame: old?.0, previousOutputFrame: old?.1, opticalFlow: nil, submissionMode: old == nil ? .random : .sequential, destinationFrame: new) else { return nil }
    let done = DispatchSemaphore(value: 0)
    var trouble: Error?
    processor.process(parameters: order) { _, error in trouble = error; done.signal() }
    guard done.wait(timeout: .now() + 30) == .success, trouble == nil else { return nil }
    before = (now, new)
    CVBufferPropagateAttachments(frame.buffer, target)
    CVBufferPropagateAttachments(frame.buffer, result)
    guard VTPixelTransferSessionTransferImage(second, from: target, to: result) == noErr else { return nil }
    // Some systems report success and leave the picture as it was.
    if !checked {
      checked = true
      if ProSmooth.other(ProSmooth.tiny(frame.buffer), ProSmooth.tiny(result)) { return nil }
    }
    guard let sheet = gpu.sheet(result) else { return nil }
    keep = [result]
    return sheet
  }
  private var keep = [CVPixelBuffer]()
}
#endif

// MARK: - From the menu

enum ProRender {
  /// ⌘E and „Als 4K speichern“: the part between A and B, or the whole film, exactly as it is seen.
  static func save(_ p: PlayerCore, four: Bool) {
    guard p.info.state.loaded, p.info.vid != 0, let url = p.info.currentURL, url.isFileURL else { NSSound.beep(); return }
    var plan = ProFilmJob.Plan(url: url)
    let wish = p.magic.wish, a = p.abLoopA, b = p.abLoopB
    if a > 0, b > 0 { (plan.from, plan.to) = (min(a, b), max(a, b)) }
    // "Schärfer in 4K" means the same as saving in 4K.
    plan.four = four || wish.style == .sharp
    plan.style = wish.style == .sharp ? nil : wish.style
    plan.smooth = wish.isSmooth
    plan.trail = wish.trail
    if let picture = p.proPicture, let cut = p.proCutNow { plan.part = upright(picture, cut) }
    plan.mirror = p.info.mirrorFilter != nil
    plan.flip = p.info.flipFilter != nil
    plan.turn = p.mpv.getInt(MPVOption.Video.videoRotate)
    plan.sound = p.engine.soundTrack
    open(p, url) { file, copy in
      plan.url = file
      if copy != nil { plan.sound = nil }
      let order = plan
      ProMain.later { start(order, copy, url) }
    }
  }

  /// The crop counts in the picture as it lies in the file, with the turning by hand already in it.
  private static func upright(_ picture: ProSource, _ cut: ProCut) -> CGRect {
    var plain = picture
    (plain.mirror, plain.flip, plain.turn) = (false, false, 0)
    return plain.part(cut)
  }

  /// Films from other containers are repacked first, nothing is encoded for that.
  static func open(_ p: PlayerCore, _ url: URL, _ then: @escaping (URL, ProCopy?) -> Void) {
    let asset = AVURLAsset(url: url)
    if let track = asset.tracks(withMediaType: .video).first, track.isDecodable, asset.duration.seconds > 0 { then(url, nil); return }
    let film = ProOpening(url, sound: p.mpv.real("current-tracks/audio/ff-index").flatMap { Int($0) } ?? -1)
    ProProgress.run("Video wird vorbereitet", film, quiet: true) { file in
      if let file = file { then(file, film.copy) }
    }
  }

  private static func start(_ plan: ProFilmJob.Plan, _ copy: ProCopy?, _ url: URL) {
    guard plan.four, let size = AVURLAsset(url: plan.url).tracks(withMediaType: .video).first?.naturalSize, ProEnlarger.state(size) == .load else { run(plan, copy, url); return }
    let alert = NSAlert()
    alert.messageText = "Für die beste 4K-Qualität lädt macOS einmal ein Modell von Apple"
    alert.informativeText = "Das passiert nur beim ersten Mal. Ohne das Modell macht IINA Pro das Bild selbst größer und schärfer."
    alert.addButton(withTitle: "Laden")
    alert.addButton(withTitle: "Ohne Modell")
    alert.proCancel()
    switch alert.runModal() {
    case .alertFirstButtonReturn: ProProgress.run("Modell für 4K wird geladen", ProFetch(size), quiet: true) { _ in run(plan, copy, url) }
    case .alertSecondButtonReturn: run(plan, copy, url)
    default: return
    }
  }

  private static func run(_ plan: ProFilmJob.Plan, _ copy: ProCopy?, _ url: URL) {
    ProGPU.warm { good in
      guard good, let gpu = ProGPU.shared else { ProMedia.notify("Dieser Mac kann die Effekte nicht zeichnen."); return }
      do {
        let name = url.deletingPathExtension().lastPathComponent + " – " + title(plan)
        let job = try ProFilmJob(plan, gpu, stem: name, folder: try ProProgress.desktop())
        // The repacked film has to stay until the new one is finished.
        ProProgress.run(title(plan), job) { _ in withExtendedLifetime(copy) {} }
      } catch { ProMedia.notify(error.localizedDescription) }
    }
  }

  static func title(_ plan: ProFilmJob.Plan) -> String {
    var parts = [String]()
    if plan.trail != nil { parts.append("Folgen") }
    if let style = plan.style, style != .sharp { parts.append(style.title) }
    if plan.smooth { parts.append("Butterweich") }
    if plan.four { parts.append("4K") }
    return parts.isEmpty ? "Kopie" : parts.joined(separator: " ")
  }
}

/// Waits for the model with a progress window.
private final class ProFetch: ProTask {
  private let size: CGSize
  private var done: ((Result<URL, Error>) -> Void)?
  init(_ size: CGSize) { self.size = size }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    self.done = done
    ProEnlarger.fetch(size, progress) { [weak self] good in
      self?.done?(good ? .success(URL(fileURLWithPath: "/")) : .failure(ProMovieError.cancelled))
      self?.done = nil
    }
  }

  func cancel() {
    done?(.failure(ProMovieError.cancelled))
    done = nil
  }
}
