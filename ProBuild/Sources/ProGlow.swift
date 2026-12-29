//
//  ProGlow.swift
//  IINA Pro
//
//  A thin line around the whole picture lights up when something is done. Without the line it did not work, nothing else tells it.
//

import Cocoa

enum ProGlow {
  /// R: the video has the red tag now.
  static let red = NSColor(pro: 0xFF453A)
  /// S: the picture is saved.
  static let white = NSColor.white
  /// ⌘E: the new film is there.
  static let green = NSColor(pro: 0x30D158)
  static let line: CGFloat = 4

  static func show(_ color: NSColor, _ window: NSWindow?, times: Int = 1) {
    guard let w = window, w.isVisible, !w.isMiniaturized, let content = w.contentView else { return }
    content.subviews.filter { $0 is ProGlowView }.forEach { $0.removeFromSuperview() }
    let view = ProGlowView(frame: content.bounds)
    view.autoresizingMask = [.width, .height]
    content.addSubview(view, positioned: .above, relativeTo: nil)
    Logger.log("Glow \(color == red ? "red" : color == green ? "green" : "white") \(times)")
    view.run(color, corner(w), times)
  }

  /// The line follows the round corners of the window. In full screen there are none.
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

private final class ProGlowView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func makeBackingLayer() -> CALayer {
    let layer = CALayer()
    layer.masksToBounds = false
    return layer
  }

  func run(_ color: NSColor, _ corner: CGFloat, _ times: Int) {
    wantsLayer = true
    guard let layer = layer else { removeFromSuperview(); return }
    layer.borderWidth = ProGlow.line
    layer.borderColor = color.cgColor
    layer.cornerRadius = corner
    layer.opacity = 0
    // Quickly there, and gone again before anybody feels disturbed.
    let light = CAKeyframeAnimation(keyPath: "opacity")
    light.values = [0, 1, 1, 0]
    light.keyTimes = [0, 0.15, 0.35, 1]
    light.duration = times > 1 ? 0.65 : 0.9
    light.repeatCount = Float(times)
    layer.add(light, forKey: "light")
    DispatchQueue.main.asyncAfter(deadline: .now() + light.duration * Double(times) + 0.05) { [weak self] in self?.removeFromSuperview() }
  }
}

// MARK: - The key R

enum ProRed {
  /// Tags what is seen with the red of the Finder. It never takes the tag away, two lights say that it was there before.
  static func tag() {
    guard let url = ProFiles.front else { return }
    let window = ProImageWindow.active?.window ?? PlayerCore.active.mainWindow.window
    guard let red = ProTags.colours.first(where: { $0.color == 6 }) else { return }
    let old = ProTags.of(url)
    if old.contains(where: { $0.color == 6 || $0.isNamed(red.name) }) { ProGlow.show(ProGlow.red, window, times: 2); return }
    guard (try? ProTags.set(old + [red], url)) != nil, ProTags.of(url).contains(where: { $0.color == 6 }) else { return }
    ProGlow.show(ProGlow.red, window)
  }
}
