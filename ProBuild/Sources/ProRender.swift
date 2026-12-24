//
//  ProRender.swift
//  IINA Pro
//
//  Saves a film the way it is seen: with its look, smooth, in 4K, or following somebody. The original is never changed.
//

import AVFoundation
import Cocoa
import Metal

/// A part of a film as a new movie, drawn picture by picture with the graphics chip.
final class ProFilmJob: ProMovieTask {
  struct Plan {
    var url: URL, from = 0.0, to = 0.0
    var style: ProStyle?, smooth = false, trail: ProTrail?
    /// What is seen of the upright picture, then mirrored and turned by hand.
    var part = ProSource.whole, mirror = false, flip = false, turn = 0
    /// 3840 pixels on the long side. `quick`: without the network.
    var four = false, quick = false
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
  /// The network for larger pictures, if it is wanted and this Mac can use it. `goal`: how large a whole picture becomes, as it lies in the file.
  private var fine: ProFine?, goal = (0, 0), large = [(ObjectIdentifier, MTLTexture)]()
  private(set) var usedFine = false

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
    let pen = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: ProGPU.pixels().merging([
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
    if let want = Self.enlarged(plan, track) { (fine, goal) = (ProFine.shared(gpu), want) }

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
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: ProGPU.pixels(fine: track.hasMediaCharacteristic(.containsHDRVideo)))
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    let step = 1 / Double(track.nominalFrameRate > 1 ? track.nominalFrameRate : 25)
    // A little more on both sides, the picture that is seen at the first moment may have begun before it.
    let room = 3 * step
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
        let time = CMSampleBufferGetOutputPresentationTimeStamp(piece).seconds - plan.from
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
      let a = try larger(pair.a)
      if pair.cut || part < 0.004 { return (time, a, pair) }
      // Both neighbours become larger once, whatever is between them is drawn from that.
      let b = try larger(pair.b)
      guard let to = brush.sheet("M", (a.width, a.height), .bgra8Unorm), let work = gpu.queue.makeCommandBuffer() else { throw CocoaError(.fileWriteUnknown) }
      brush.draw("BETWEEN", to, [a, b, pair.forth, pair.back], work, SIMD4(part, 0.02, 0, 0))
      work.commit()
      return (time, to, pair)
    }
  }

  private func larger(_ frame: ProFrame) throws -> MTLTexture {
    guard let fine = fine else { return frame.sheet }
    if let old = large.first(where: { $0.0 == ObjectIdentifier(frame) }) { return old.1 }
    // Somebody who is followed only needs a part of the picture.
    var need = CGRect(x: 0, y: 0, width: 1, height: 1)
    if let trail = plan.trail {
      let ratio = upright.width / max(1, upright.height), one = trail.part(frame.time, ratio), two = trail.part(frame.time + 0.3, ratio)
      need = Self.lying(one.union(two).insetBy(dx: -0.04, dy: -0.04), lies)
    } else if plan.part != ProSource.whole { need = Self.lying(plan.part.insetBy(dx: -0.04, dy: -0.04), lies) }
    guard let sheet = fine.enlarge(frame.sheet, goal, need: need, { !self.stopped }) else {
      if stopped { throw ProMovieError.cancelled }
      // Then the graphics chip does it alone.
      self.fine = nil
      return frame.sheet
    }
    usedFine = true
    large = large.suffix(1) + [(ObjectIdentifier(frame), sheet)]
    kept = kept.suffix(1) + [frame]
    return sheet
  }
  /// As long as they are here no other picture gets their number.
  private var kept = [ProFrame]()

  /// A part of the upright picture as a part of the picture as it lies in the file.
  static func lying(_ r: CGRect, _ turn: Int) -> CGRect {
    switch turn {
    case 90: return CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    case 180: return CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
    case 270: return CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
    default: return r
    }
  }

  /// How large the network should make a whole picture, or nil if it is not needed. The looks are soft on purpose, there it would be of no use.
  static func enlarged(_ plan: Plan, _ track: AVAssetTrack) -> (Int, Int)? {
    guard plan.four, !plan.quick, plan.style == nil, ProFine.exists else { return nil }
    let size = track.naturalSize, m = track.preferredTransform, seen = CGRect(origin: .zero, size: size).applying(m).standardized.size
    let cut = plan.trail?.part(plan.from, seen.width / max(1, seen.height)) ?? plan.part, k = 3840 / max(1, max(seen.width * cut.width, seen.height * cut.height))
    guard k > 1.05 else { return nil }
    return (Int((size.width * min(4, k)).rounded()), Int((size.height * min(4, k)).rounded()))
  }

  private func paint(_ film: MTLTexture, _ paper: MTLTexture, _ second: Double, _ seed: Float) throws {
    guard let work = gpu.queue.makeCommandBuffer() else { throw CocoaError(.fileWriteUnknown) }
    let cut = plan.trail?.part(second, upright.width / max(1, upright.height)) ?? plan.part, turned = plan.turn % 180 != 0
    // The size that the whole picture would have in the new film.
    let whole = CGSize(width: (turned ? size.height : size.width) / cut.width, height: (turned ? size.width : size.height) / cut.height)
    let out = lies % 180 != 0 ? CGSize(width: whole.height, height: whole.width) : whole, seen = lies % 180 != 0 ? CGSize(width: upright.height, height: upright.width) : upright
    var picture = film
    let style = plan.style ?? (plan.four && fine == nil ? .sharp : nil)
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
    let asset = AVURLAsset(url: plan.url)
    guard let track = asset.tracks(withMediaType: .video).first, ProFilmJob.enlarged(plan, track) != nil else { run(plan, copy, url); return }
    // The network needs its time. Whoever has a long film may want to have it quicker.
    let size = track.naturalSize, pieces = ProFine.places(Int(size.width)).count * ProFine.places(Int(size.height)).count
    let long = plan.to > plan.from ? plan.to - plan.from : asset.duration.seconds, pictures = long * Double(track.nominalFrameRate)
    let minutes: Double = pictures * Double(pieces) * ProFine.pace / 60
    guard minutes > 4 else { run(plan, copy, url); return }
    let alert = NSAlert()
    alert.messageText = "Beste Qualität dauert ungefähr \(Int(minutes.rounded())) Minuten"
    alert.informativeText = "Dabei malt ein Netz jedes Bild neu. Ohne das Netz geht es viel schneller, das Bild wird dann nur geschärft."
    alert.addButton(withTitle: "Beste Qualität")
    alert.addButton(withTitle: "Schnell")
    alert.proCancel()
    switch alert.runModal() {
    case .alertFirstButtonReturn: run(plan, copy, url)
    case .alertSecondButtonReturn:
      var quick = plan
      quick.quick = true
      run(quick, copy, url)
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
