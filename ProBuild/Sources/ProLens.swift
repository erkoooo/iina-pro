//
//  ProLens.swift
//  IINA Pro
//
//  Draws pictures with the graphics chip: the looks, the pictures in between, and all of it in step with the display.
//

import AVFoundation
import Cocoa
import CoreVideo
import Metal
import QuartzCore

/// A look for the whole picture. Only one at a time.
enum ProStyle: String, Codable, CaseIterable {
  case sharp, digicam, blur, tv

  var title: String {
    switch self {
    case .sharp: return "Schärfer in 4K"
    case .digicam: return "Digicam Look"
    case .blur: return "Blur"
    case .tv: return "Fernseher Look"
    }
  }
}

/// The graphics chip and the steps of ProShader in its own language.
final class ProGPU {
  /// nil on a Mac that can't do it. Translating the steps takes a moment, so this is first asked for in the background.
  static let shared = ProGPU()
  /// Why it doesn't work, for the log.
  static private(set) var trouble = ""

  let device: MTLDevice
  /// One queue for what is seen at once, one for what is calculated ahead.
  let queue: MTLCommandQueue, ahead: MTLCommandQueue
  private let library: MTLLibrary, lock = NSLock()
  private var states = [String: MTLRenderPipelineState]()

  private init?() {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let ahead = device.makeCommandQueue() else {
      Self.trouble = "kein Metal"
      return nil
    }
    do { library = try device.makeLibrary(source: ProShader.metal, options: nil) } catch {
      Self.trouble = String(describing: error)
      return nil
    }
    (self.device, self.queue, self.ahead) = (device, queue, ahead)
  }

  /// What a step usually paints on.
  private static func paper(_ step: String) -> MTLPixelFormat {
    switch step {
    case "SHOW", "BETWEEN", "VIEW", "FIT", "HOLO": return .bgra8Unorm
    case "LUMA", "HALF", "DEPTH0", "DEPTH1": return .r16Float
    case "FLOW", "MEND": return .rg16Float
    default: return .rgba16Float
    }
  }

  private static let known = NSLock()
  private static var warmed = Set<String>()

  /// Whether these steps can be used at once.
  static func ready(_ steps: [String]) -> Bool {
    known.lock()
    defer { known.unlock() }
    return warmed.isSuperset(of: steps)
  }

  /// Gets steps ready in the background, so that no picture has to wait for them.
  static func warm(_ steps: [String] = ["SHOW"], then: ((Bool) -> Void)? = nil) {
    DispatchQueue.global(qos: .userInitiated).async {
      let gpu = shared
      steps.forEach { _ = gpu?.state($0, paper($0)) }
      known.lock()
      warmed.formUnion(steps)
      known.unlock()
      if let then = then { DispatchQueue.main.async { then(gpu != nil) } }
    }
  }

  func state(_ step: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
    let key = step + "\(format.rawValue)"
    lock.lock()
    let old = states[key]
    lock.unlock()
    if let old = old { return old }
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = library.makeFunction(name: "whole")
    d.fragmentFunction = library.makeFunction(name: "f_" + step)
    d.colorAttachments[0].pixelFormat = format
    guard let new = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
    lock.lock()
    states[key] = new
    lock.unlock()
    return new
  }

  func sheet(_ width: Int, _ height: Int, _ format: MTLPixelFormat, shared: Bool = false) -> MTLTexture? {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, width), height: max(1, height), mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = shared ? .managed : .private
    return device.makeTexture(descriptor: d)
  }

  /// The memory of a picture seen as a sheet, nothing is copied.
  func sheet(_ buffer: CVPixelBuffer) -> MTLTexture? {
    guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return nil }
    let kind = CVPixelBufferGetPixelFormatType(buffer)
    guard kind == kCVPixelFormatType_32BGRA || kind == kCVPixelFormatType_OneComponent8 else { return nil }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: kind == kCVPixelFormatType_32BGRA ? .bgra8Unorm : .r8Unorm, width: CVPixelBufferGetWidth(buffer),
                                                    height: CVPixelBufferGetHeight(buffer), mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    // Which kind of memory fits depends on the graphics chip, so whatever works is taken.
    for mode in [d.storageMode, .shared, .managed] {
      d.storageMode = mode
      if let made = device.makeTexture(descriptor: d, iosurface: surface, plane: 0) { return made }
    }
    return nil
  }

  static let pixels: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true,
                                      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]

  static func buffer(_ width: Int, _ height: Int, _ kind: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer? {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kind, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &made)
    return made
  }
}

/// A picture of the film on the graphics chip. It holds on to its memory, otherwise the system would paint the next picture there.
final class ProFrame {
  let buffer: CVPixelBuffer, sheet: MTLTexture
  /// When it is shown, in seconds of the film.
  let time: Double

  init?(_ buffer: CVPixelBuffer, _ time: Double, _ gpu: ProGPU) {
    guard let sheet = gpu.sheet(buffer) else { return nil }
    (self.buffer, self.time, self.sheet) = (buffer, time, sheet)
  }

  /// What its numbers mean. The same rule that Apple's own player follows, so no colour changes.
  var space: CGColorSpace? { Self.space(buffer) }

  static func space(_ buffer: CVPixelBuffer) -> CGColorSpace? {
    if let own = CVImageBufferGetColorSpace(buffer)?.takeUnretainedValue() { return own }
    if let notes = CVBufferCopyAttachments(buffer, .shouldPropagate), let made = CVImageBufferCreateColorSpaceFromAttachments(notes)?.takeRetainedValue() { return made }
    return CGColorSpace(name: CGColorSpace.itur_709)
  }
}

/// Carries out the steps. It keeps its sheets for the next picture.
final class ProBrush {
  struct Values {
    var k0 = SIMD4<Float>.zero, k1 = SIMD4<Float>.zero, k2 = SIMD4<Float>.zero
    var own = SIMD2<Float>.zero, seed: Float = 0
  }

  let gpu: ProGPU
  private var sheets = [String: MTLTexture]()

  init(_ gpu: ProGPU) { self.gpu = gpu }

  func sheet(_ name: String, _ size: (Int, Int), _ format: MTLPixelFormat = .rgba16Float) -> MTLTexture? {
    if let old = sheets[name], old.width == size.0, old.height == size.1, old.pixelFormat == format { return old }
    let new = gpu.sheet(size.0, size.1, format)
    sheets[name] = new
    return new
  }

  func forget() { sheets = [:] }

  func draw(_ step: String, _ to: MTLTexture?, _ from: [MTLTexture?], _ work: MTLCommandBuffer, _ k0: SIMD4<Float> = .zero, _ k1: SIMD4<Float> = .zero,
            _ k2: SIMD4<Float> = .zero, seed: Float = 0) {
    guard let to = to, let state = gpu.state(step, to.pixelFormat) else { return }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = to
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    guard let pen = work.makeRenderCommandEncoder(descriptor: pass) else { return }
    pen.setRenderPipelineState(state)
    for (i, one) in from.enumerated() { pen.setFragmentTexture(one, index: i) }
    var v = Values(k0: k0, k1: k1, k2: k2, own: SIMD2(Float(to.width), Float(to.height)), seed: seed)
    pen.setFragmentBytes(&v, length: MemoryLayout<Values>.stride, index: 0)
    pen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    pen.endEncoding()
  }

  /// `seen` is the size with square pixels, `out` what is needed on the screen, both not turned yet.
  func look(_ style: ProStyle, _ film: MTLTexture, seen: CGSize, out: CGSize, seed: Float, _ work: MTLCommandBuffer) -> MTLTexture {
    let stored = CGSize(width: film.width, height: film.height)
    if style == .sharp, out.width < stored.width * 1.05 {
      // Nothing to make larger, only sharper.
      guard let to = sheet("SHARP", (film.width, film.height)) else { return film }
      draw("SHARP", to, [film], work, SIMD4(0, 1, 0, 0))
      return to
    }
    var made = ["MAIN": film], last = film
    let k0 = SIMD4<Float>(Float(ProShader.weak(stored)), 1, 0, 0)
    for name in ProShader.chain(style) {
      guard let step = ProShader.steps[name], let to = sheet(name, ProShader.size(step.size, stored: stored, seen: seen, out: out)) else { return film }
      draw(name, to, step.reads.map { made[$0] }, work, k0, seed: seed)
      made[name] = to
      last = to
    }
    return last
  }

  /// The finished picture on the screen or into a new film. `part` counts in the upright picture.
  func show(_ picture: MTLTexture, _ to: MTLTexture, turn: Int = 0, part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), mirror: Bool = false, flip: Bool = false, _ work: MTLCommandBuffer) {
    draw("SHOW", to, [picture], work, SIMD4(Float(((turn / 90) % 4 + 4) % 4), mirror ? 1 : 0, flip ? 1 : 0, 0),
         SIMD4(Float(part.minX), Float(part.minY), Float(part.width), Float(part.height)))
  }
}

// MARK: - Pictures out of the player

/// Takes the pictures out of Apple's player, always from the copy of the film that is playing.
final class ProTap {
  private final class Pipe {
    weak var item: AVPlayerItem?
    let output: AVPlayerItemVideoOutput
    init(_ item: AVPlayerItem, _ output: AVPlayerItemVideoOutput) { (self.item, self.output) = (item, output) }
  }

  private let lock = NSLock()
  private var pipes = [Pipe](), now: Pipe?

  /// Films with more colours and light are turned into normal ones, the looks are made for those.
  static func output(plain: Bool) -> AVPlayerItemVideoOutput {
    var settings = ProGPU.pixels
    if plain {
      settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                             AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
      return AVPlayerItemVideoOutput(outputSettings: settings)
    }
    return AVPlayerItemVideoOutput(pixelBufferAttributes: settings)
  }

  func add(_ item: AVPlayerItem) {
    lock.lock()
    let there = pipes.contains { $0.item === item }
    lock.unlock()
    guard !there else { return }
    let bright = item.asset.tracks(withMediaType: .video).first?.hasMediaCharacteristic(.containsHDRVideo) ?? false
    let pipe = Pipe(item, Self.output(plain: bright))
    item.add(pipe.output)
    lock.lock()
    pipes = pipes.filter { $0.item != nil } + [pipe]
    lock.unlock()
  }

  func use(_ item: AVPlayerItem?) {
    lock.lock()
    now = pipes.first { $0.item === item && item != nil }
    lock.unlock()
  }

  /// Takes everything away again.
  func close() {
    lock.lock()
    let old = pipes
    (pipes, now) = ([], nil)
    lock.unlock()
    for pipe in old { pipe.item?.remove(pipe.output) }
  }

  private var output: AVPlayerItemVideoOutput? {
    lock.lock()
    defer { lock.unlock() }
    return now?.output
  }

  /// Where the film is at a moment of the clock of the Mac.
  func time(_ host: UInt64) -> CMTime? { output.map { $0.itemTime(forMachAbsoluteTime: Int64(bitPattern: host)) } }

  /// A picture that was not taken yet.
  func take(_ time: CMTime, _ gpu: ProGPU) -> ProFrame? {
    guard let output = output, output.hasNewPixelBuffer(forItemTime: time) else { return nil }
    var at = CMTime.invalid
    guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &at) else { return nil }
    return ProFrame(buffer, at.isNumeric ? at.seconds : time.seconds, gpu)
  }
}

// MARK: - In step with the display

/// Calls once for every picture of a display, from a thread of its own.
final class ProBeat: NSObject {
  private var link: CVDisplayLink?, spare: AnyObject?
  /// For the measurements: how far the time of the display lies ahead.
  private(set) var ahead = 0.0
  /// The time when the picture will be seen, and how long one picture stays.
  var tick: ((UInt64, Double) -> Void)?

  func start(_ display: CGDirectDisplayID?) {
    if link == nil {
      CVDisplayLinkCreateWithActiveCGDisplays(&link)
      if let link = link {
        CVDisplayLinkSetOutputHandler(link) { [weak self] link, _, out, _, _ in
          let real = CVDisplayLinkGetActualOutputVideoRefreshPeriod(link), period = real > 0.002 && real < 0.1 ? real : 1.0 / 60
          let now = mach_absolute_time(), second = CVGetHostClockFrequency(), ahead = (Double(out.pointee.hostTime) - Double(now)) / second
          self?.ahead = ahead
          // Some displays tell a time that has nothing to do with the clock of the Mac.
          let at = ahead > -0.03 && ahead < 0.12 ? out.pointee.hostTime : now + UInt64(period * second)
          autoreleasepool { self?.tick?(at, period) }
          return kCVReturnSuccess
        }
      }
    }
    if let link = link {
      if let display = display { CVDisplayLinkSetCurrentCGDisplay(link, display) }
      if CVDisplayLinkIsRunning(link) || CVDisplayLinkStart(link) == kCVReturnSuccess { return }
    }
    // The old way is on its way out. Should a system no longer have it, the new one takes over.
    guard #available(macOS 14.0, *), let screen = NSScreen.screens.first(where: { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == display }) ?? NSScreen.main else { return }
    (spare as? CADisplayLink)?.invalidate()
    let new = screen.displayLink(target: self, selector: #selector(beat(_:)))
    new.add(to: .main, forMode: .common)
    spare = new
  }

  @available(macOS 14.0, *)
  @objc private func beat(_ link: CADisplayLink) {
    autoreleasepool { tick?(UInt64(link.targetTimestamp * CVGetHostClockFrequency()), max(0.002, link.targetTimestamp - link.timestamp)) }
  }

  func stop() {
    // Waits for a call that is under way.
    if let link = link, CVDisplayLinkIsRunning(link) { CVDisplayLinkStop(link) }
    if #available(macOS 14.0, *) { (spare as? CADisplayLink)?.invalidate() }
    spare = nil
  }

  deinit { stop() }
}

/// The running film with its effects. The layer lies on top of Apple's own picture, so switching off shows that one at once.
final class ProPane {
  struct Scene {
    var style: ProStyle?
    var smooth: ProSmooth?
    /// Turned to the right on the way to the screen, as it is written in the file.
    var turn = 0
    /// The size of the upright picture with square pixels.
    var seen = CGSize.zero
    var playing = false
    /// How far away everything is, only while the film stands still.
    var depth: MTLTexture?
    var eye = SIMD2<Float>.zero
  }

  let layer = CAMetalLayer(), tap = ProTap()
  private let gpu: ProGPU, brush: ProBrush, beat = ProBeat(), lock = NSLock()
  private var held = Scene(), pixels = CGSize.zero, fresh = true, hidden = true, awake = true
  private var last: ProFrame?, count: Float = 0, drawn = false, space: CGColorSpace?, place = 0.0
  /// The first picture is there. On the main thread.
  var ready: (() -> Void)?
  /// For the measurements: pictures drawn, pictures that were calculated, moments without a calculated one, and the time of the graphics chip.
  struct Tally { var all = 0, made = 0, late = 0, chip = 0.0, longest = 0.0 }
  private var counts = Tally()
  var tally: Tally { lock.lock(); defer { lock.unlock() }; return counts }

  init(_ gpu: ProGPU) {
    self.gpu = gpu
    brush = ProBrush(gpu)
    layer.device = gpu.device
    layer.pixelFormat = .bgra8Unorm
    layer.framebufferOnly = true
    layer.isOpaque = true
    layer.contentsGravity = .resize
    layer.opacity = 0
    layer.actions = ["contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
    beat.tick = { [weak self] host, period in self?.tick(host, period) }
  }

  var scene: Scene {
    get { lock.lock(); defer { lock.unlock() }; return held }
    set { lock.lock(); held = newValue; fresh = true; lock.unlock() }
  }

  /// The size in real pixels of the screen, not turned yet. On the main thread, like everything that belongs to the layer.
  func resize(_ size: CGSize) {
    let limit = min(1, 3840 / max(1, max(size.width, size.height))), new = CGSize(width: max(2, (size.width * limit).rounded()), height: max(2, (size.height * limit).rounded()))
    lock.lock()
    if new != pixels { (pixels, fresh) = (new, true) }
    lock.unlock()
    if layer.drawableSize != new { layer.drawableSize = new }
  }

  /// Draws once more, although nothing has changed.
  private func again() {
    lock.lock()
    fresh = true
    lock.unlock()
  }

  /// For the measurements: the time of the display and the time of the film.
  var clock: String { String(format: "Uhr %+.1f ms, Video bei %.3f", beat.ahead * 1000, place) }

  /// Nobody can see the window.
  var asleep: Bool {
    get { lock.lock(); defer { lock.unlock() }; return !awake }
    set { lock.lock(); (awake, fresh) = (!newValue, true); lock.unlock() }
  }

  func start(_ display: CGDirectDisplayID?) { beat.start(display) }

  func stop() {
    beat.stop()
    tap.close()
  }

  /// The picture that is seen now, for the 3D view and for the hologram.
  var frame: ProFrame? { lock.lock(); defer { lock.unlock() }; return last }

  private func tick(_ host: UInt64, _ period: Double) {
    guard let time = tap.time(host), time.isNumeric else { return }
    lock.lock()
    let s = held, size = pixels, again = fresh, on = awake
    if on, size.width > 2 { fresh = false }
    lock.unlock()
    guard on, size.width > 2 else { return }
    let second = time.seconds
    var new = tap.take(time, gpu)
    // On a busy Mac the picture for the next moment may not be there yet, but the one for now.
    if new == nil, let now = tap.time(mach_absolute_time()), now.isNumeric { new = tap.take(now, gpu) }
    place = second
    if let new = new {
      lock.lock()
      last = new
      lock.unlock()
    }
    var between: (pair: ProSmooth.Pair, part: Float)?
    if s.playing, let smooth = s.smooth {
      between = smooth.at(second)
      if between == nil { lock.lock(); counts.late += 1; lock.unlock() }
    }
    guard between != nil || new != nil || again, let frame = between?.pair.a ?? last else { return }
    if let own = frame.space, own != space {
      // The meaning of the colours comes first, and only the main thread may tell the layer.
      space = own
      DispatchQueue.main.async { [weak self] in self?.layer.colorspace = own; self?.again() }
      return
    }
    guard let work = gpu.queue.makeCommandBuffer() else { return }
    // The next picture has other grain, but one that is only drawn again stays the same.
    if new != nil || between != nil { count = count >= 4095 ? 1 : count + 1 }
    var film = frame.sheet, hold: [Any] = [frame]
    if let (pair, part) = between {
      hold.append(pair)
      if !pair.cut, let to = brush.sheet("M", (film.width, film.height), .bgra8Unorm) {
        brush.draw("BETWEEN", to, [pair.a.sheet, pair.b.sheet, pair.forth, pair.back], work, SIMD4(part, 0.02, 0, 0))
        film = to
        lock.lock()
        counts.made += 1
        lock.unlock()
      }
    }
    let side = s.turn % 180 != 0, out = side ? CGSize(width: size.height, height: size.width) : size, seen = side ? CGSize(width: s.seen.height, height: s.seen.width) : s.seen
    if let style = s.style { film = brush.look(style, film, seen: seen, out: out, seed: count, work) }
    var turn = s.turn
    if let depth = s.depth, let to = brush.sheet("V", (Int(size.width), Int(size.height)), .bgra8Unorm) {
      // The depth stands upright, so the picture has to stand upright as well.
      if turn % 360 != 0, let flat = brush.sheet("U", (Int(size.width), Int(size.height)), .bgra8Unorm) {
        brush.show(film, flat, turn: turn, work)
        (film, turn) = (flat, 0)
      }
      brush.draw("VIEW", to, [film, depth], work, SIMD4(s.eye.x, s.eye.y, 0.35, 0.955))
      film = to
    }
    guard let paper = layer.nextDrawable() else { self.again(); return }
    brush.show(film, paper.texture, turn: turn, work)
    work.present(paper)
    let first = !drawn
    drawn = true
    work.addCompletedHandler { [weak self] work in
      withExtendedLifetime(hold) {}
      if let self = self {
        let took = work.gpuEndTime - work.gpuStartTime
        self.lock.lock()
        self.counts.all += 1
        self.counts.chip += took
        self.counts.longest = max(self.counts.longest, took)
        self.lock.unlock()
      }
      if first { DispatchQueue.main.async { self?.ready?() } }
    }
    work.commit()
  }
}

// MARK: - Smooth movement

/// Reads the film a little ahead of the player and finds out where everything moves to. So any moment between two pictures can be drawn,
/// exactly when the display needs one. That also makes films even that have a changing number of pictures.
final class ProSmooth {
  final class Pair {
    let a: ProFrame, b: ProFrame, from: Double, to: Double
    /// Two different scenes, or a picture that lasts too long. There is nothing between them.
    let cut: Bool
    let forth: MTLTexture, back: MTLTexture
    private let give: ([MTLTexture]) -> Void

    fileprivate init(_ a: ProFrame, _ b: ProFrame, _ from: Double, _ to: Double, _ cut: Bool, _ forth: MTLTexture, _ back: MTLTexture, _ give: @escaping ([MTLTexture]) -> Void) {
      (self.a, self.b, self.from, self.to, self.cut) = (a, b, from, to, cut)
      (self.forth, self.back, self.give) = (forth, back, give)
    }
    deinit { give([forth, back]) }
  }

  private let asset: AVAsset, track: AVAssetTrack, gpu: ProGPU, brush: ProBrush, plain: Bool
  /// What lies between the time in the file and the time of the film.
  private lazy var lead = Self.lead(asset, track)
  private let queue = DispatchQueue(label: "IINAPro.smooth", qos: .userInitiated), lock = NSCondition()
  private var ring = [Pair](), run = 0, place = 0.0, round: (Double, Double)?, spare = [MTLTexture](), closed = false, finished = false
  /// How often the player went back to the beginning of the loop, and when it was found at a wrong place the last time.
  private var turns = 0, lost = 0.0, broken = 0
  /// For the measurements: where the reader is, and how many pairs were left out.
  private var reading = (0, 0.0), skipped = 0
  var trace: String {
    lock.lock()
    defer { lock.unlock() }
    return String(format: "Spieler %d/%.2f, Leser %d/%.2f, Start %d, ausgelassen %d", turns, place, reading.0, reading.1, run, skipped)
  }
  private let most: Int
  /// How long the last pair took, in seconds.
  private(set) var effort = 0.0
  /// The film is playing, so nobody waits. A Mac that is too slow leaves out what would come too late anyway.
  var hurry = false
  static let steps = ["LUMA", "HALF", "GRAD", "SEEK", "PATCH", "FLOW", "MEND", "BETWEEN"]

  init(_ asset: AVAsset, _ track: AVAssetTrack, _ gpu: ProGPU) {
    (self.asset, self.track, self.gpu) = (asset, track, gpu)
    brush = ProBrush(gpu)
    plain = track.hasMediaCharacteristic(.containsHDRVideo)
    // Large pictures need a lot of memory.
    most = track.naturalSize.width * track.naturalSize.height > 4_000_000 ? 4 : 7
  }

  /// The reader of the system tells the time of the film or the time in the file, depending on how the film was opened. So it is asked first.
  static func lead(_ asset: AVAsset, _ track: AVAssetTrack) -> Double {
    guard let map = track.segments.first(where: { !$0.isEmpty })?.timeMapping else { return 0 }
    let file = map.source.start.seconds, film = map.target.start.seconds
    guard abs(file - film) > 0.0005, let reader = try? AVAssetReader(asset: asset) else { return 0 }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    guard reader.canAdd(output) else { return 0 }
    reader.add(output)
    guard reader.startReading() else { return 0 }
    var least = Double.infinity, count = 0
    while count < 8, let piece = output.copyNextSampleBuffer() {
      guard CMSampleBufferGetNumSamples(piece) > 0 else { continue }
      least = min(least, CMSampleBufferGetPresentationTimeStamp(piece).seconds)
      count += 1
    }
    reader.cancelReading()
    return abs(least - file) < abs(least - film) ? film - file : 0
  }

  /// Starts again at another place.
  func start(at second: Double) {
    lock.lock()
    run += 1
    let mine = run
    ring = []
    finished = false
    (place, turns) = (second, 0)
    lost = ProcessInfo.processInfo.systemUptime
    lock.broadcast()
    lock.unlock()
    queue.async { [weak self] in
      guard let self = self else { return }
      self.work(mine, second)
      self.lock.lock()
      if self.run == mine { self.finished = true }
      self.lock.unlock()
    }
  }

  func close() {
    lock.lock()
    run += 1
    closed = true
    ring = []
    spare = []
    lock.broadcast()
    lock.unlock()
  }

  /// The part that is played again and again. nil: only once.
  var lap: (Double, Double)? {
    get { lock.lock(); defer { lock.unlock() }; return round }
    set { lock.lock(); round = newValue; lock.unlock() }
  }

  /// It goes on after a pause. Single steps in between may have led somewhere else.
  func resume(at second: Double) {
    lock.lock()
    let near = abs(second - place) < 0.06
    lock.unlock()
    if !near { start(at: second) }
  }

  /// The two pictures around a moment, and how far it is on the way from the first to the second.
  func at(_ second: Double, live: Bool = true) -> (Pair, Float)? {
    lock.lock()
    defer { lock.unlock() }
    if second < place - min(0.1, round.map { ($0.1 - $0.0) / 2 } ?? 0.1) { turns += 1 }
    place = second
    guard let i = ring.firstIndex(where: { second >= $0.from - 0.0005 && second < $0.to }) else {
      if let end = ring.last, second >= end.to, second < end.to + 1 { ring = []; lock.broadcast(); return nil }
      // The film is somewhere else than expected.
      let now = ProcessInfo.processInfo.systemUptime
      if live, ring.count >= most || finished, now - lost > 0.3, broken < 3 {
        lost = now
        DispatchQueue.main.async { [weak self] in if let self = self, !self.over { self.start(at: second) } }
      }
      return nil
    }
    if i > 0 { ring.removeFirst(i); lock.broadcast() }
    let pair = ring[0]
    return (pair, Float(max(0, min(1, (second - pair.from) / max(0.001, pair.to - pair.from)))))
  }

  private var over: Bool { lock.lock(); defer { lock.unlock() }; return closed }

  /// The same, but it waits until the pair is there. nil: the film is over.
  func wait(_ second: Double) -> (Pair, Float)? {
    for _ in 0..<6000 {
      if let found = at(second, live: false) { return found }
      lock.lock()
      let over = closed || finished && ring.isEmpty
      lock.unlock()
      if over { return nil }
      Thread.sleep(forTimeInterval: 0.005)
    }
    return nil
  }

  /// How many pairs are ready.
  var stock: Int { lock.lock(); defer { lock.unlock() }; return ring.count }

  private func goes(_ mine: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return run == mine }

  /// Opens the film a little before a place and up to a little after another one. Whatever is too much is left out later.
  private func reader(_ from: Double, _ to: Double?) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
    let room = 3 / Double(track.nominalFrameRate > 1 ? track.nominalFrameRate : 25) + abs(lead)
    let reader = try AVAssetReader(asset: asset)
    var settings = ProGPU.pixels
    if plain {
      settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                             AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    let start = CMTime(seconds: max(0, from - room), preferredTimescale: 90000)
    reader.timeRange = CMTimeRange(start: start, end: to.map { CMTime(seconds: $0 + room, preferredTimescale: 90000) } ?? .positiveInfinity)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    return (reader, output)
  }

  private struct Look { let frame: ProFrame; let tiny: [UInt8]; var slot: Int }

  /// The pictures of a part one after another, beginning with the one that is seen at `from`. The second answer ends the reading.
  private func pictures(_ from: Double, _ end: Double?) -> (() -> Look?, () -> Void)? {
    guard let (reader, output) = try? reader(from, end) else { return nil }
    var early: Look?, held: Look?, over = false
    func raw() -> Look? {
      autoreleasepool {
        while let piece = output.copyNextSampleBuffer() {
          guard let buffer = CMSampleBufferGetImageBuffer(piece) else { continue }
          let time = CMSampleBufferGetPresentationTimeStamp(piece).seconds + lead
          if let end = end, time >= end - 0.0005 { return nil }
          guard let frame = ProFrame(buffer, time, gpu) else { continue }
          return Look(frame: frame, tiny: Self.tiny(buffer), slot: 0)
        }
        return nil
      }
    }
    return ({
      if let one = held { held = nil; return one }
      while !over {
        guard let one = raw() else { over = true; break }
        if one.frame.time <= from + 0.0005 { early = one; continue }
        guard let first = early else { return one }
        (early, held) = (nil, one)
        return first
      }
      defer { early = nil }
      return early
    }, { reader.cancelReading() })
  }

  /// The first pictures of a loop stay in memory. Opening the film again at that place takes a moment, and nobody should notice that.
  private var head = [Look](), headOf = -1.0
  private let side = DispatchQueue(label: "IINAPro.smooth.next", qos: .userInitiated)

  private func remember(_ loop: (Double, Double)?, _ mine: Int) {
    guard let (a, b) = loop, headOf != a, goes(mine), let (next, stop) = pictures(a, b) else { return }
    (head, headOf) = ([], a)
    while head.count < (most > 5 ? 12 : 6), goes(mine), let one = next() { head.append(one) }
    stop()
    if !goes(mine) { (head, headOf) = ([], -1) }
  }

  private func work(_ mine: Int, _ start: Double) {
    let rate = Double(track.nominalFrameRate > 1 ? track.nominalFrameRate : 25), length = asset.duration.seconds
    var from = max(0, start), last: Look?, slot = 0, fails = 0, number = 0

    /// One more picture, and with the one before it a pair.
    func take(_ one: Look, _ loop: (Double, Double)?) {
      slot = 1 - slot
      var now = one
      now.slot = slot
      if let old = last {
        // The last picture of a round lasts until B, and then the first one of the next round follows.
        let same = now.frame.time > old.frame.time, to = same ? now.frame.time : loop?.1 ?? length
        add(mine, number, old, now, old.frame.time, max(old.frame.time + 0.001, to), rate)
        if !same { number += 1 }
      } else if one.frame.time > start + 0.0005 {
        // Some films have no picture at their very beginning.
        add(mine, number, now, now, start, one.frame.time, rate)
      }
      last = now
    }

    if lap == nil { (head, headOf) = ([], -1) }
    while goes(mine) {
      let loop = lap
      var open: (() -> Look?, () -> Void)?, seen = 0, after = -1.0
      if let (a, b) = loop, from == a, headOf == a, let end = head.last {
        // While the first pictures are used the film is opened behind them.
        let group = DispatchGroup()
        side.async(group: group) { open = self.pictures(end.frame.time, b) }
        for one in head where goes(mine) && one.frame.time < b - 0.0005 { take(one, loop); seen += 1 }
        group.wait()
        after = end.frame.time + 0.0005
      } else { open = pictures(from, loop.map { $0.1 }) }
      guard let (next, stop) = open else { lock.lock(); broken += 1; lock.unlock(); return }
      while goes(mine), let one = next() {
        guard one.frame.time > after else { continue }
        seen += 1
        take(one, loop)
        // The start of the loop is fetched as soon as there is time for it.
        if seen == most + 2 { remember(loop, mine) }
      }
      stop()
      guard goes(mine), let (a, _) = loop ?? lap else {
        // The last picture stays until the end.
        if let old = last { add(mine, number, old, old, old.frame.time, max(length, old.frame.time + 1 / rate), rate) }
        return
      }
      remember(loop, mine)
      fails = seen == 0 ? fails + 1 : 0
      if fails > 2 { return }
      from = a
    }
  }

  private func add(_ mine: Int, _ number: Int, _ old: Look, _ now: Look, _ from: Double, _ to: Double, _ rate: Double) {
    lock.lock()
    while ring.count >= most, run == mine { lock.wait() }
    // The player has already passed this place.
    let late = number < turns || number == turns && place + (hurry ? effort * 0.8 : 0) > to, good = run == mine
    if good { reading = (number, to) }
    if late { skipped += 1 }
    lock.unlock()
    guard good, !late, let forth = blank(old.frame), let back = blank(old.frame) else { return }
    // Pictures that last much longer than usual are meant to stand still.
    let cut = old.frame === now.frame || to - from > 3.5 / rate + 0.03 || Self.other(old.tiny, now.tiny)
    if !cut {
      let began = ProcessInfo.processInfo.systemUptime
      movement(old, now, forth, back)
      effort = ProcessInfo.processInfo.systemUptime - began
    }
    let pair = Pair(old.frame, now.frame, from, to, cut, forth, back) { [weak self] in self?.keep($0) }
    lock.lock()
    if run == mine { ring.append(pair); broken = 0 }
    lock.unlock()
  }

  private func keep(_ sheets: [MTLTexture]) {
    // Often called with the lock already taken, when a pair leaves the ring.
    DispatchQueue.global(qos: .utility).async { [weak self] in
      guard let self = self else { return }
      self.lock.lock()
      if !self.closed, self.spare.count < 20 { self.spare += sheets }
      self.lock.unlock()
    }
  }

  private func blank(_ frame: ProFrame) -> MTLTexture? {
    let (w, h) = Self.base(frame.sheet.width, frame.sheet.height)
    lock.lock()
    let i = spare.firstIndex { $0.width == w && $0.height == h }
    let old = i.map { spare.remove(at: $0) }
    lock.unlock()
    return old ?? gpu.sheet(w, h, .rg16Float)
  }

  static func base(_ width: Int, _ height: Int) -> (Int, Int) {
    let c = min(1, 960 / Double(max(1, max(width, height))))
    func even(_ v: Double) -> Int { max(8, Int((v / 2).rounded()) * 2) }
    return (even(Double(width) * c), even(Double(height) * c))
  }

  /// From coarse to fine, in both directions.
  private func movement(_ a: Look, _ b: Look, _ forth: MTLTexture, _ back: MTLTexture) {
    guard let work = gpu.ahead.makeCommandBuffer() else { return }
    let levels = Self.levels(forth.width, forth.height)
    for one in [a, b] { pyramid(one.frame.sheet, one.slot, levels, work) }
    work.commit()
    for (from, to, result) in [(a.slot, b.slot, forth), (b.slot, a.slot, back)] {
      guard let work = gpu.ahead.makeCommandBuffer() else { return }
      follow(from, to, levels, result, work)
      work.commit()
      if result === back { work.waitUntilCompleted() }
    }
  }

  static func levels(_ width: Int, _ height: Int) -> [(Int, Int)] {
    var all = [(width, height)]
    while min(all[all.count - 1].0, all[all.count - 1].1) >= 36, all.count < 6 { let l = all[all.count - 1]; all.append(((l.0 + 1) / 2, (l.1 + 1) / 2)) }
    return all
  }

  private func pyramid(_ film: MTLTexture, _ slot: Int, _ levels: [(Int, Int)], _ work: MTLCommandBuffer) {
    for (i, size) in levels.enumerated() {
      let to = brush.sheet("l\(slot)\(i)", size, .r16Float)
      if i == 0 { brush.draw("LUMA", to, [film], work) } else { brush.draw("HALF", to, [brush.sheet("l\(slot)\(i - 1)", levels[i - 1], .r16Float)], work) }
      brush.draw("GRAD", brush.sheet("g\(slot)\(i)", size), [to], work)
    }
  }

  private func follow(_ a: Int, _ b: Int, _ levels: [(Int, Int)], _ result: MTLTexture, _ work: MTLCommandBuffer) {
    var rough: MTLTexture?
    for i in stride(from: levels.count - 1, through: 0, by: -1) {
      let size = levels[i], few = ((size.0 + 3) / 4, (size.1 + 3) / 4), g = brush.sheet("g\(a)\(i)", size), l = brush.sheet("l\(b)\(i)", size, .r16Float)
      var one = brush.sheet("p\(i)", few), two = brush.sheet("q\(i)", few)
      if let rough = rough { brush.draw("PATCH", one, [g, l, rough, two], work, SIMD4(1, 0, 0, 0)) } else { brush.draw("SEEK", one, [g, l], work) }
      for far in [Float(1), 3] {
        brush.draw("PATCH", two, [g, l, rough ?? one, one], work, SIMD4(0, 1, far, 0))
        swap(&one, &two)
      }
      let flow = brush.sheet("f\(i)", size, .rg16Float), to = i == 0 ? result : brush.sheet("m\(i)", size, .rg16Float)
      brush.draw("FLOW", flow, [one, g, l], work)
      brush.draw("MEND", to, [flow, g], work, SIMD4(1.5, 0, 0, 0))
      rough = to
    }
  }

  // MARK: Scenes

  /// 48 x 27 values of brightness, enough to recognise a new scene.
  static func tiny(_ buffer: CVPixelBuffer) -> [UInt8] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return [] }
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
    var out = [UInt8](repeating: 0, count: 48 * 27)
    for y in 0..<27 {
      for x in 0..<48 {
        var sum = 0
        for k in 0..<9 {
          let px = min(w - 1, (x * 3 + k % 3) * w / 144 + w / 288), py = min(h - 1, (y * 3 + k / 3) * h / 81 + h / 162), p = base + py * row + px * 4
          sum += Int(p[0]) * 29 + Int(p[1]) * 150 + Int(p[2]) * 77
        }
        out[y * 48 + x] = UInt8((sum / 9) >> 8)
      }
    }
    return out
  }

  /// Whether two pictures belong to different scenes.
  static func other(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard a.count == b.count, !a.isEmpty else { return false }
    let n = Double(a.count), ma = a.reduce(0.0) { $0 + Double($1) } / n, mb = b.reduce(0.0) { $0 + Double($1) } / n
    var gap = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
    for i in a.indices {
      let x = Double(a[i]) - ma, y = Double(b[i]) - mb
      gap += abs(Double(a[i]) - Double(b[i])); aa += x * x; bb += y * y; ab += x * y
    }
    let like = aa < 50 * n / 100 || bb < 50 * n / 100 ? (gap / n < 12 ? 1 : 0) : ab / (aa * bb).squareRoot()
    return gap / n > 14 && like < 0.62 || gap / n > 60
  }
}
