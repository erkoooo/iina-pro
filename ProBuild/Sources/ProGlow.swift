//
//  ProGlow.swift
//  IINA Pro
//
//  The edge of the whole picture lights up once when something is done and twice when it did not work. Nothing else tells it.
//

import Cocoa
import UniformTypeIdentifiers

enum ProGlow {
  /// R: the video has the red tag now.
  static let red = NSColor(pro: 0xFF453A)
  /// S: the picture is saved.
  static let white = NSColor.white
  /// ⌘E: the new film is there.
  static let green = NSColor(pro: 0x30D158)
  /// Quick Sort: the file is in its folder. It is the colour the folders have on this Mac, whatever is set in the system.
  static var folder: NSColor {
    let usual = NSColor(pro: 0x40AAF5), n = 32
    guard let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB),
          let context = NSGraphicsContext(bitmapImageRep: map) else { return usual }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSWorkspace.shared.icon(for: .folder).draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    var sum = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), all: CGFloat(0))
    for y in 0..<n {
      for x in 0..<n {
        guard let c = map.colorAt(x: x, y: y), c.alphaComponent > 0.95 else { continue }
        // Coloured points count more than white paper and shadows. A grey folder stays grey.
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent, much = max(r, g, b) - min(r, g, b) + 0.02
        sum = (sum.r + r * much, sum.g + g * much, sum.b + b * much, sum.all + much)
      }
    }
    guard sum.all > 0 else { return usual }
    return NSColor(srgbRed: sum.r / sum.all, green: sum.g / sum.all, blue: sum.b / sum.all, alpha: 1)
  }

  /// Quick Sort: once when the file is in its folder, twice when it is not.
  static func sorted(_ window: NSWindow?, _ worked: Bool = true) {
    let color = folder
    Logger.log(String(format: "Folder colour %02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255)))
    show(color, window, times: worked ? 1 : 2, name: "blue")
  }

  static func show(_ color: NSColor, _ window: NSWindow?, times: Int = 1, name: String? = nil) {
    guard let w = window, w.isVisible, !w.isMiniaturized, let content = w.contentView else { return }
    content.subviews.filter { $0 is ProGlowView }.forEach { $0.removeFromSuperview() }
    let view = ProGlowView(frame: content.bounds)
    view.autoresizingMask = [.width, .height]
    content.addSubview(view, positioned: .above, relativeTo: nil)
    Logger.log("Glow \(name ?? (color == red ? "red" : color == green ? "green" : "white")) \(times)")
    view.run(color, corner(w), times)
  }

  /// The light follows the round corners of the window. In full screen there are none.
  static func corner(_ w: NSWindow) -> CGFloat {
    if w.styleMask.contains(.fullScreen) || !w.styleMask.contains(.titled) { return 0 }
    var usual: CGFloat = 10
    if #available(macOS 26, *) { usual = 16 }
    let name = NSSelectorFromString("_cornerRadius")
    guard let frame = w.contentView?.superview, frame.responds(to: name), let method = class_getInstanceMethod(type(of: frame), name) else { return usual }
    let kind = method_copyReturnType(method)
    defer { free(kind) }
    guard String(cString: kind) == "d" else { return usual }
    typealias Ask = @convention(c) (AnyObject, Selector) -> CGFloat
    let value = unsafeBitCast(method_getImplementation(method), to: Ask.self)(frame, name)
    return value.isFinite && value > 0 && value < 40 ? value : usual
  }
}

/// A strong light at the edge that gets softer towards the middle. It is painted once for the size of the window, only its strength moves.
private final class ProGlowView: NSView {
  private var color = NSColor.white, corner: CGFloat = 0, painted = NSSize.zero

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func makeBackingLayer() -> CALayer {
    let layer = CALayer()
    layer.masksToBounds = false
    return layer
  }

  /// The next clip may have another shape and the window changes with it.
  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    if painted != .zero { paint() }
  }

  func run(_ color: NSColor, _ corner: CGFloat, _ times: Int) {
    wantsLayer = true
    guard let layer = layer else { removeFromSuperview(); return }
    self.color = color
    self.corner = corner
    layer.contentsGravity = .resize
    paint()
    layer.opacity = 0
    let light = CAKeyframeAnimation(keyPath: "opacity")
    light.values = [0, 1, 1, 0]
    light.keyTimes = [0, 0.14, 0.45, 1]
    light.timingFunctions = [.init(name: .easeOut), .init(name: .linear), .init(name: .easeInEaseOut)]
    light.duration = times > 1 ? 0.8 : 1.2
    light.repeatCount = Float(times)
    layer.add(light, forKey: "light")
    DispatchQueue.main.asyncAfter(deadline: .now() + light.duration * Double(times) + 0.05) { [weak self] in self?.removeFromSuperview() }
  }

  private func paint() {
    let size = bounds.size
    guard size.width > 20, size.height > 20, size != painted, let c = color.usingColorSpace(.sRGB) else { return }
    painted = size
    // Soft light needs few points, the screen makes the rest.
    let scale = min(1, 640 / max(size.width, size.height)), w = max(2, Int(size.width * scale)), h = max(2, Int(size.height * scale))
    let short = Float(min(w, h)), line = 0.012 * short, soft = 0.055 * short, round = Float(corner * scale)
    let tone = [Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent)]
    // The light depends on the distance to the edge alone.
    var steps = [UInt8](repeating: 0, count: (Int(short) * 2 + 8) * 4)
    for i in 0..<steps.count / 4 {
      let d = Float(i) / 4, strength = 1.5 * exp(-d / line) + 0.85 * exp(-d / soft)
      // Brighter than the colour can be: it turns white there.
      let alpha = 1 - exp(-1.5 * strength), white = max(0, min(0.55, (strength - 1.15) * 0.6))
      for k in 0..<3 { steps[i * 4 + k] = UInt8(max(0, min(255, (tone[k] + (1 - tone[k]) * white) * alpha * 255))) }
      steps[i * 4 + 3] = UInt8(alpha * 255)
    }
    let last = steps.count / 4 - 1
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h {
      let qy = abs(Float(y) + 0.5 - Float(h) / 2) - Float(h) / 2 + round
      for x in 0..<w {
        let qx = abs(Float(x) + 0.5 - Float(w) / 2) - Float(w) / 2 + round
        let out = qx > 0 && qy > 0 ? (qx * qx + qy * qy).squareRoot() : max(qx, qy)
        let from = min(last, max(0, Int((round - out) * 4))) * 4, to = (y * w + x) * 4
        for k in 0..<4 { pixels[to + k] = steps[from + k] }
      }
    }
    guard let data = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.contents = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                              shouldInterpolate: true, intent: .defaultIntent)
    CATransaction.commit()
  }
}

// MARK: - The key R

enum ProRed {
  /// Tags what is seen with the red of the Finder. It never takes the tag away. Two lights: it was there before, or it did not work.
  static func tag() {
    guard let url = ProFiles.front else { return }
    let window = ProImageWindow.active?.window ?? PlayerCore.active.mainWindow.window
    guard let red = ProTags.colours.first(where: { $0.color == 6 }) else { return }
    let old = ProTags.of(url)
    if old.contains(where: { $0.color == 6 || $0.isNamed(red.name) }) { ProGlow.show(ProGlow.red, window, times: 2); return }
    guard (try? ProTags.set(old + [red], url)) != nil, ProTags.of(url).contains(where: { $0.color == 6 }) else { ProGlow.show(ProGlow.red, window, times: 2); return }
    ProGlow.show(ProGlow.red, window)
  }
}
