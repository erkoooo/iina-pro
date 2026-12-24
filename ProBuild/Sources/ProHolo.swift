//
//  ProHolo.swift
//  IINA Pro
//
//  Somebody from a film stands on the desktop, without the background and in front of all windows. The film itself goes on in its own window,
//  which can't be seen for that time, so the keys, the sound and the loops work as always.
//

import AVFoundation
import Cocoa
import CoreML
import Metal
import QuartzCore
import Vision

// MARK: - Who is in the picture

/// Separates people from the background. "Robust Video Matting" by Peter Lin and others (GPL 3.0) remembers the pictures before,
/// so the edges don't flicker. Without a person it takes whatever stands out in front.
final class ProMatte {
  struct Cut {
    /// How solid every place is, and the colours without the background.
    let solid: CVPixelBuffer, colours: CVPixelBuffer?
    /// Where the film lies in both.
    let place: CGRect
    /// The share of the picture that belongs to somebody.
    let share: Double
  }

  static let size = (1280, 720)
  private let model: MLModel, gpu: ProGPU, brush: ProBrush
  private var memory = [String: MLFeatureValue](), empty = 0
  /// Nobody was found, so the thing in front is cut out.
  private(set) var things = false

  init?(_ gpu: ProGPU) {
    guard let url = Bundle.main.url(forResource: "ProMatte", withExtension: "mlmodelc") else { return nil }
    let setup = MLModelConfiguration()
    setup.computeUnits = .all
    guard let model = try? MLModel(contentsOf: url, configuration: setup) else { return nil }
    (self.model, self.gpu) = (model, gpu)
    brush = ProBrush(gpu)
  }

  /// After a jump the memory would only be in the way.
  func forget() { memory = [:] }

  /// `shape`: width by height of the upright picture.
  func cut(_ film: MTLTexture, turn: Int, shape: CGFloat) -> Cut? {
    let (w, h) = Self.size, wide = CGFloat(w) / CGFloat(h)
    let place = shape >= wide ? CGRect(x: 0, y: (1 - wide / shape) / 2, width: 1, height: wide / shape) : CGRect(x: (1 - shape / wide) / 2, y: 0, width: shape / wide, height: 1)
    guard let paper = ProGPU.buffer(w, h), let sheet = gpu.sheet(paper), let work = gpu.ahead.makeCommandBuffer() else { return nil }
    brush.draw("FIT", sheet, [film], work, SIMD4(Float(turn / 90), 0, 0, 0), SIMD4(Float(place.minX), Float(place.minY), Float(place.width), Float(place.height)))
    work.commit()
    work.waitUntilCompleted()
    if things { return thing(paper, place) }
    // The very first picture is looked at a few times, until the memory has settled.
    let rounds = memory.isEmpty ? 3 : 1
    var answer: MLFeatureProvider?
    for _ in 0..<rounds {
      var input = memory
      input["src"] = MLFeatureValue(pixelBuffer: paper)
      guard let order = try? MLDictionaryFeatureProvider(dictionary: input), let out = try? model.prediction(from: order) else { return nil }
      for i in 1...4 { if let old = out.featureValue(for: "r\(i)o") { memory["r\(i)i"] = old } }
      answer = out
    }
    guard let solid = answer?.featureValue(for: "pha")?.imageBufferValue else { return nil }
    let share = Self.share(solid)
    if share < 0.004 {
      empty += 1
      if empty > 6, #available(macOS 14.0, *) { things = true }
    } else { empty = 0 }
    return Cut(solid: solid, colours: answer?.featureValue(for: "fgr")?.imageBufferValue, place: place, share: share)
  }

  private func thing(_ paper: CVPixelBuffer, _ place: CGRect) -> Cut? {
    guard #available(macOS 14.0, *) else { return nil }
    let order = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cvPixelBuffer: paper, options: [:])
    guard (try? handler.perform([order])) != nil, let found = order.results?.first, let mask = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
    let (w, h) = (CVPixelBufferGetWidth(mask), CVPixelBufferGetHeight(mask))
    guard let out = ProGPU.buffer(w, h, kCVPixelFormatType_OneComponent8) else { return nil }
    CVPixelBufferLockBaseAddress(mask, .readOnly)
    CVPixelBufferLockBaseAddress(out, [])
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly); CVPixelBufferUnlockBaseAddress(out, []) }
    guard let from = CVPixelBufferGetBaseAddress(mask), let to = CVPixelBufferGetBaseAddress(out) else { return nil }
    let a = CVPixelBufferGetBytesPerRow(mask), b = CVPixelBufferGetBytesPerRow(out)
    for y in 0..<h {
      let line = (from + y * a).assumingMemoryBound(to: Float.self), into = (to + y * b).assumingMemoryBound(to: UInt8.self)
      for x in 0..<w { into[x] = UInt8(max(0, min(255, line[x] * 255))) }
    }
    return Cut(solid: out, colours: nil, place: place, share: Self.share(out))
  }

  static func share(_ solid: CVPixelBuffer) -> Double {
    CVPixelBufferLockBaseAddress(solid, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(solid, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(solid)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
    let w = CVPixelBufferGetWidth(solid), h = CVPixelBufferGetHeight(solid), row = CVPixelBufferGetBytesPerRow(solid)
    var sum = 0, count = 0
    for y in stride(from: 4, to: h, by: 8) { for x in stride(from: 4, to: w, by: 8) { sum += base[y * row + x] > 127 ? 1 : 0; count += 1 } }
    return Double(sum) / Double(max(1, count))
  }

  /// Whether somebody is at a place of the film, 0 to 1 from the upper left corner.
  static func solid(_ cut: Cut, _ p: CGPoint) -> Double {
    guard p.x >= 0, p.x < 1, p.y >= 0, p.y < 1 else { return 0 }
    CVPixelBufferLockBaseAddress(cut.solid, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(cut.solid, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(cut.solid)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
    let w = CVPixelBufferGetWidth(cut.solid), h = CVPixelBufferGetHeight(cut.solid)
    let x = min(w - 1, Int((cut.place.minX + p.x * cut.place.width) * CGFloat(w))), y = min(h - 1, Int((cut.place.minY + p.y * cut.place.height) * CGFloat(h)))
    return Double(base[y * CVPixelBufferGetBytesPerRow(cut.solid) + x]) / 255
  }
}

extension ProGPU {
  /// A sheet with the content of a picture, copied if its memory can't be shared.
  func copy(_ buffer: CVPixelBuffer) -> MTLTexture? {
    if let sheet = sheet(buffer) { return sheet }
    let kind = CVPixelBufferGetPixelFormatType(buffer), w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
    let format: MTLPixelFormat
    switch kind {
    case kCVPixelFormatType_32BGRA: format = .bgra8Unorm
    case kCVPixelFormatType_OneComponent8: format = .r8Unorm
    case kCVPixelFormatType_OneComponent16Half: format = .r16Float
    case kCVPixelFormatType_OneComponent32Float: format = .r32Float
    default: return nil
    }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
    d.usage = .shaderRead
    guard let sheet = device.makeTexture(descriptor: d) else { return nil }
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
    sheet.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
    return sheet
  }
}

// MARK: - On the desktop

private final class ProHoloWindow: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  /// It may also stand half outside of the screen.
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

private final class ProHoloView: NSView {
  weak var owner: ProHolo?
  private var grab: (mouse: NSPoint, origin: NSPoint)?, moved = false

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    guard let window = window else { return }
    if event.clickCount == 2 { owner?.close(); return }
    grab = (NSEvent.mouseLocation, window.frame.origin)
    moved = false
    owner?.held = true
    owner?.front()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let grab = grab, let window = window else { return }
    let now = NSEvent.mouseLocation
    if event.modifierFlags.contains(.option) { owner?.grow(1 + (now.y - grab.mouse.y) / 200, at: nil); self.grab = (now, window.frame.origin); return }
    moved = true
    window.setFrameOrigin(NSPoint(x: grab.origin.x + now.x - grab.mouse.x, y: grab.origin.y + now.y - grab.mouse.y))
  }

  override func mouseUp(with event: NSEvent) { grab = nil; owner?.held = false }
  override func rightMouseDown(with event: NSEvent) { owner?.player.togglePause() }
  override func rightMouseUp(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {
    let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.05
    owner?.grow(exp(max(-0.3, min(0.3, step))), at: NSEvent.mouseLocation)
  }
  override func magnify(with event: NSEvent) { owner?.grow(1 + event.magnification, at: NSEvent.mouseLocation) }
}

final class ProHolo: NSObject {
  enum Kind: Int, CaseIterable {
    case pure, shadow, edge, holo
    var title: String {
      switch self {
      case .pure: return "Pur"
      case .shadow: return "Schatten"
      case .edge: return "Lichtkante"
      case .holo: return "Hologramm"
      }
    }
  }

  private static var open = [ProHolo]()
  static func of(_ p: PlayerCore) -> ProHolo? { open.first { $0.player === p } }

  static func show(_ p: PlayerCore, _ kind: Kind) {
    if let now = of(p) { now.kind = kind; return }
    guard p.engine.film?.hasPicture == true else { p.magic.tell("Hologramm geht mit MP4 und MOV"); return }
    if p.mainWindow.fsState.isFullscreen { p.mainWindow.toggleWindowFullScreen() }
    p.magic.tell("Hologramm wird vorbereitet")
    ProGPU.warm(["FIT", "KEY", "HALO0", "HALOH", "HALO", "HOLO"])
    DispatchQueue.global(qos: .userInitiated).async {
      let gpu = ProGPU.shared, matte = gpu.flatMap { ProMatte($0) }
      DispatchQueue.main.async {
        guard let gpu = gpu, let matte = matte else { p.magic.tell("Dieser Mac kann kein Hologramm zeigen"); return }
        guard of(p) == nil, p.engine.film?.hasPicture == true, !p.mainWindow.fsState.isFullscreen else { return }
        let holo = ProHolo(p, gpu, matte, kind)
        open.append(holo)
        holo.begin()
      }
    }
  }

  let player: PlayerCore
  var kind: Kind { didSet { lock.lock(); (look, fresh) = (kind, true); lock.unlock() } }
  var held = false
  private let gpu: ProGPU, matte: ProMatte, brush: ProBrush, tap = ProTap(), beat = ProBeat(), lock = NSLock()
  private let queue = DispatchQueue(label: "IINAPro.holo", qos: .userInteractive)
  private let window: ProHoloWindow, layer = CAMetalLayer()
  private var eye: Timer?, notes = [NSObjectProtocol]()
  /// Only with the lock: what is drawn now, and whether something new is there.
  private var look: Kind, fresh = true, busy = false, pixels = CGSize.zero, key: MTLTexture?, cut: ProMatte.Cut?, last: ProFrame?, seen = false, over = false
  private let turn: Int, shape: CGFloat, url: URL?
  private var tall: CGFloat = 480
  /// Room around the film for light and shadow, as a share of its height.
  private static let rim: CGFloat = 0.16

  private init(_ p: PlayerCore, _ gpu: ProGPU, _ matte: ProMatte, _ kind: Kind) {
    (player, self.gpu, self.matte, self.kind, look) = (p, gpu, matte, kind, kind)
    brush = ProBrush(gpu)
    let film = p.engine.film
    turn = film?.turn ?? 0
    let size = film?.size ?? CGSize(width: 16, height: 9), side = turn % 180 != 0
    shape = side ? size.height / max(1, size.width) : size.width / max(1, size.height)
    url = p.info.currentURL
    window = ProHoloWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    super.init()
  }

  private func begin() {
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.isExcludedFromWindowsMenu = true
    // In front of all windows and the Dock, only the menu bar stays above it.
    window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    window.ignoresMouseEvents = true
    let view = ProHoloView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
    view.owner = self
    layer.device = gpu.device
    layer.pixelFormat = .bgra8Unorm
    layer.isOpaque = false
    layer.framebufferOnly = true
    layer.contentsGravity = .resize
    view.layer = layer
    view.wantsLayer = true
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.image)
    view.setAccessibilityLabel("Hologramm")
    window.contentView = view

    let home = player.mainWindow.window?.frame ?? NSRect(x: 200, y: 200, width: 800, height: 450)
    tall = max(220, home.height)
    let size = self.size
    window.setFrame(NSRect(x: home.midX - size.width / 2, y: home.midY - size.height / 2, width: size.width, height: size.height), display: false)
    resized()

    let center = NotificationCenter.default
    notes = [center.addObserver(forName: .iinaFileLoaded, object: player, queue: .main) { [weak self] _ in
      // The next film stands in its own window again.
      if let self = self, self.player.info.currentURL != self.url { self.close() }
    }]
    if let main = player.mainWindow.window {
      notes.append(center.addObserver(forName: NSWindow.willCloseNotification, object: main, queue: .main) { [weak self] _ in self?.close(quiet: true) })
    }
    beat.tick = { [weak self] host, _ in self?.tick(host) }
    player.magic.listen(tap)
    beat.start(nil)
    let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.watch() }
    RunLoop.main.add(timer, forMode: .common)
    eye = timer
  }

  /// The first picture is there, now the normal window can go.
  private func appear() {
    guard !over else { return }
    window.orderFrontRegardless()
    player.mainWindow.proHide(true)
  }

  func close(quiet: Bool = false) {
    guard !over else { return }
    lock.lock()
    over = true
    lock.unlock()
    eye?.invalidate()
    beat.stop()
    player.magic.forget(tap)
    notes.forEach { NotificationCenter.default.removeObserver($0) }
    window.orderOut(nil)
    player.mainWindow.proHide(false)
    if !quiet { player.mainWindow.window?.makeKeyAndOrderFront(nil) }
    Self.open.removeAll { $0 === self }
  }

  /// The keys belong to this film now.
  func front() {
    NSApp.activate(ignoringOtherApps: true)
    player.mainWindow.window?.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
  }

  // MARK: Size and place

  private var size: NSSize { NSSize(width: (shape + 2 * Self.rim) * tall, height: (1 + 2 * Self.rim) * tall) }

  func grow(_ factor: CGFloat, at point: NSPoint?) {
    let most = (window.screen ?? NSScreen.main).map { $0.frame.height * 3 } ?? 3000, old = window.frame, next = max(90, min(most, tall * factor))
    guard next != tall else { return }
    let p = point ?? NSPoint(x: old.midX, y: old.midY), k = next / tall
    tall = next
    let size = self.size
    window.setFrame(NSRect(x: p.x - (p.x - old.minX) * k, y: p.y - (p.y - old.minY) * k, width: size.width, height: size.height), display: false)
    resized()
  }

  private func resized() {
    let scale = window.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2, limit = min(1, 3000 / max(1, max(size.width, size.height) * scale))
    let next = CGSize(width: (size.width * scale * limit).rounded(), height: (size.height * scale * limit).rounded())
    layer.contentsScale = scale
    layer.drawableSize = next
    lock.lock()
    (pixels, fresh) = (next, true)
    lock.unlock()
  }

  /// Clicks beside the person go to whatever is behind.
  private func watch() {
    guard !held, NSEvent.pressedMouseButtons == 0 else { return }
    lock.lock()
    let now = cut
    lock.unlock()
    let f = window.frame, mouse = NSEvent.mouseLocation, rim = Self.rim * tall
    guard f.contains(mouse), let cut = now else { window.ignoresMouseEvents = true; return }
    let p = CGPoint(x: (mouse.x - f.minX - rim) / (shape * tall), y: (f.maxY - mouse.y - rim) / tall)
    window.ignoresMouseEvents = ProMatte.solid(cut, p) < 0.3
  }

  // MARK: Drawing

  private func tick(_ host: UInt64) {
    if let time = tap.time(host), time.isNumeric, let new = tap.take(time, gpu) {
      lock.lock()
      let jump = last.map { new.time < $0.time - 0.001 || new.time > $0.time + 0.5 } ?? false, free = !busy
      last = new
      if free { busy = true }
      lock.unlock()
      if free { queue.async { [weak self] in self?.solve(jump) } }
    }
    lock.lock()
    let kind = look, again = fresh, size = pixels, sheet = key
    fresh = false
    lock.unlock()
    guard let film = sheet, size.width > 2, again || kind == .holo, let work = gpu.queue.makeCommandBuffer(), let halo = brush.sheet("HALO", (Int(size.width) / 3, Int(size.height) / 3)),
          let half = brush.sheet("HALOH", (halo.width, halo.height)), let start = brush.sheet("HALO0", (halo.width, halo.height)) else { return }
    let high = Float(size.height / (1 + 2 * Self.rim)), rim = Float(Self.rim) * high, k1 = SIMD4<Float>(Float(size.width), Float(size.height), 0, 0), k2 = SIMD4<Float>(rim, rim, Float(shape) * high, high)
    let soft = SIMD4<Float>(0.044 * high / 3, 0.0155 * high / 3, 0, 0)
    brush.draw("HALO0", start, [film], work, soft, k1, k2)
    brush.draw("HALOH", half, [start], work, soft, k1, k2)
    brush.draw("HALO", halo, [half], work, soft, k1, k2)
    guard let paper = layer.nextDrawable() else { return }
    let second = Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 600))
    brush.draw("HOLO", paper.texture, [film, halo], work, SIMD4(Float(kind.rawValue), second, Float(layer.contentsScale), 1), k1, k2)
    work.present(paper)
    work.commit()
    if !seen { seen = true; DispatchQueue.main.async { [weak self] in self?.appear() } }
  }

  /// For the measurements: how many pictures were cut out, and how long that took.
  private(set) var tally = (0, 0.0)

  /// Cuts somebody out of the newest picture. While that takes, the last one stays.
  private func solve(_ jump: Bool) {
    let began = ProcessInfo.processInfo.systemUptime
    lock.lock()
    let frame = last, end = over
    lock.unlock()
    defer { lock.lock(); busy = false; lock.unlock() }
    guard !end, let frame = frame else { return }
    autoreleasepool {
      if jump { matte.forget() }
      guard let cut = matte.cut(frame.sheet, turn: turn, shape: shape), let solid = gpu.copy(cut.solid), let work = gpu.queue.makeCommandBuffer() else { return }
      let colours = cut.colours.flatMap { gpu.copy($0) }, side = turn % 180 != 0, w = side ? frame.sheet.height : frame.sheet.width, h = side ? frame.sheet.width : frame.sheet.height
      let k = min(1, 1920 / Double(max(w, h)))
      // Two sheets in turn, one is still seen while the other is painted.
      number += 1
      guard let to = brushOfKeys.sheet("KEY\(number % 3)", (Int(Double(w) * k), Int(Double(h) * k)), .rgba16Float) else { return }
      brushOfKeys.draw("KEY", to, [frame.sheet, solid, colours ?? solid], work, SIMD4(Float(turn / 90), colours == nil ? 1 : 0, 0, 0),
                       SIMD4(Float(cut.place.minX), Float(cut.place.minY), Float(cut.place.width), Float(cut.place.height)))
      work.addCompletedHandler { _ in withExtendedLifetime([frame.buffer, cut.solid] + [cut.colours].compactMap { $0 }) {} }
      work.commit()
      work.waitUntilCompleted()
      if let own = frame.space, own != space {
        space = own
        DispatchQueue.main.sync { layer.colorspace = own }
      }
      lock.lock()
      (key, self.cut, fresh) = (to, cut, true)
      tally = (tally.0 + 1, tally.1 + ProcessInfo.processInfo.systemUptime - began)
      lock.unlock()
    }
  }
  private var number = 0, space: CGColorSpace?
  private lazy var brushOfKeys = ProBrush(gpu)
}
