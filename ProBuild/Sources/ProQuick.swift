//
//  ProQuick.swift
//  IINA Pro
//
//  The bar "Original QuickTime": it lies on the picture, two lines on dark glass. Everything is drawn here, with the glass and the symbols of macOS.
//

import Cocoa

final class ProQuickView: NSView {
  static let size = NSSize(width: 456, height: 100)

  var state = ProBarView.State() { didSet { if state != oldValue { face.needsDisplay = true } } }
  var act: ((ProBarView.Part) -> Void)?
  var seek: ((Double, Bool) -> Void)?
  var volume: ((Double) -> Void)?
  var context: (() -> NSMenu?)?
  var dragged: ProBarView.Part? { face.dragged }
  /// It is being moved to another place in the picture.
  var isMoving: Bool { face.start != nil }
  private let face = ProQuickFace(frame: NSRect(origin: .zero, size: ProQuickView.size))
  private var glass: NSView?

  init() {
    super.init(frame: NSRect(origin: .zero, size: Self.size))
    appearance = NSAppearance(named: .darkAqua)
    face.owner = self
  }
  required init?(coder: NSCoder) { return nil }

  /// Where it lies in a picture of this size. In small windows everything gets smaller together.
  static func place(in size: NSSize) -> NSRect {
    let k = max(0.4, min(1, (size.width - 16) / Self.size.width, size.height * 0.45 / Self.size.height))
    let w = Self.size.width * k, h = Self.size.height * k, free = NSSize(width: max(0, size.width - w - 16), height: max(0, size.height - h - 16))
    let d = UserDefaults.standard, x = d.object(forKey: "ProQuickX") as? Double ?? 0.5, y = d.object(forKey: "ProQuickY") as? Double
    return NSRect(x: 8 + free.width * CGFloat(max(0, min(1, x))), y: 8 + (y.map { free.height * CGFloat(max(0, min(1, $0))) } ?? min(free.height, 12 * k)), width: w, height: h).integral
  }

  static func remember(_ frame: NSRect, in size: NSSize) {
    let free = NSSize(width: max(1, size.width - frame.width - 16), height: max(1, size.height - frame.height - 16)), d = UserDefaults.standard
    var x = Double((frame.minX - 8) / free.width)
    // The middle is easy to find again.
    if abs((x - 0.5) * Double(free.width)) < 6 { x = 0.5 }
    d.set(max(0, min(1, x)), forKey: "ProQuickX")
    d.set(max(0, min(1, Double((frame.minY - 8) / free.height))), forKey: "ProQuickY")
  }

  /// The glass is made for the size that is needed now.
  func fit(_ frame: NSRect) {
    let changed = glass == nil || frame.size != self.frame.size
    self.frame = frame
    guard changed else { return }
    glass?.removeFromSuperview()
    face.removeFromSuperview()
    let k = frame.width / Self.size.width, round = 24 * k, new: NSView
    if #available(macOS 26.0, *) {
      let one = NSGlassEffectView(frame: bounds)
      one.cornerRadius = round
      one.style = .regular
      one.contentView = face
      new = one
    } else {
      let one = NSVisualEffectView(frame: bounds)
      one.material = .hudWindow
      one.blendingMode = .withinWindow
      one.state = .active
      one.wantsLayer = true
      one.layer?.cornerRadius = round
      one.layer?.cornerCurve = .continuous
      one.layer?.masksToBounds = true
      one.addSubview(face)
      new = one
    }
    new.frame = bounds
    addSubview(new)
    face.frame = new.bounds
    face.autoresizingMask = [.width, .height]
    face.setBoundsSize(Self.size)
    face.needsDisplay = true
    glass = new
  }

  func forgetMouse() { face.forget() }
}

private final class ProQuickFace: NSView {
  private typealias Part = ProBarView.Part
  weak var owner: ProQuickView?
  private(set) var dragged: ProBarView.Part?
  /// Where the mouse and the bar were when somebody began to move it.
  private(set) var start: (mouse: NSPoint, bar: NSPoint)?
  private var pressed: Part?, target = 0.0, hold = Date.distantPast

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    if newSize.width > 0, newSize.height > 0 { setBoundsSize(ProQuickView.size) }
  }

  private var state: ProBarView.State { owner?.state ?? ProBarView.State() }

  // MARK: Places

  private let top: CGFloat = 31.5, low: CGFloat = 74, knob = NSSize(width: 20, height: 16), thick: CGFloat = 6
  private let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
  private let sound = NSRect(x: 40, y: 28.5, width: 81, height: 6)

  static func clock(_ t: Double) -> String {
    let s = t.isFinite && t > 0 ? Int(t.rounded(.down)) : 0
    return s >= 3600 ? String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
  }
  private var width: CGFloat {
    let text = Self.clock(state.length).map { $0.isNumber ? "0" : String($0) }.joined()
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }
  private var line: NSRect {
    let w = width
    return NSRect(x: 16 + w + 17, y: low - thick / 2, width: max(40, 440 - w - 17 - 16 - w - 17), height: thick)
  }
  private func hit(_ p: NSPoint) -> Part? {
    if p.y < 54 {
      if p.x < 38 { return .speaker }
      if p.x < 132 { return .volume }
      if (168...208).contains(p.x) { return .previous }
      if (208...250).contains(p.x) { return .play }
      if (250...290).contains(p.x) { return .next }
      return nil
    }
    return line.insetBy(dx: -8, dy: -11).contains(p) ? .time : nil
  }

  // MARK: Drawing

  private static var signs = [String: NSImage]()
  /// A symbol of the system in one colour, as high as asked for.
  private func sign(_ name: String, _ center: NSPoint, _ height: CGFloat, _ alpha: CGFloat) {
    let key = "\(name)|\(height)"
    let picture: NSImage
    if let old = Self.signs[key] { picture = old } else {
      guard let raw = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: height, weight: .regular)) else { return }
      Self.signs[key] = raw
      picture = raw
    }
    // The drawing inside its frame decides, the frame has an edge.
    let size = picture.size, inner = picture.alignmentRect.isEmpty ? NSRect(origin: .zero, size: size) : picture.alignmentRect
    let k = height / max(1, inner.height), r = NSRect(x: center.x - inner.midX * k, y: center.y - (size.height - inner.midY) * k, width: size.width * k, height: size.height * k)
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.saveGState()
    c.setAlpha(alpha)
    c.beginTransparencyLayer(in: r.insetBy(dx: -2, dy: -2), auxiliaryInfo: nil)
    picture.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    c.setBlendMode(.sourceIn)
    c.setFillColor(.white)
    c.fill(r.insetBy(dx: -2, dy: -2))
    c.endTransparencyLayer()
    c.restoreGState()
  }

  private func track(_ r: NSRect, _ part: Double) {
    let x = r.minX + (r.width - knob.width) * CGFloat(max(0, min(1, part)))
    NSColor(white: 1, alpha: 0.16).setFill()
    NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
    NSColor(white: 1, alpha: 0.22).setFill()
    NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: x - r.minX + knob.width / 2, height: r.height), xRadius: r.height / 2, yRadius: r.height / 2).fill()
  }
  private func drop(_ r: NSRect, _ part: Double) {
    let x = r.minX + (r.width - knob.width) * CGFloat(max(0, min(1, part)))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
    shadow.shadowBlurRadius = 2
    shadow.shadowOffset = NSSize(width: 0, height: -0.5)
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: r.midY - knob.height / 2, width: knob.width, height: knob.height), xRadius: 7.5, yRadius: 7.5).fill()
    NSGraphicsContext.restoreGraphicsState()
  }

  private var place: Double { dragged == .time || Date() < hold ? target : state.position }

  override func draw(_ dirtyRect: NSRect) {
    let s = state
    func light(_ part: Part) -> CGFloat { pressed == part ? 1 : 0.8 }
    sign(s.muted || s.silent ? "speaker.slash.fill" : "speaker.wave.3.fill", NSPoint(x: 26.5, y: top), 11.4, pressed == .speaker ? 0.8 : 0.52)
    track(sound, s.muted ? 0 : s.volume)
    drop(sound, s.muted ? 0 : s.volume)
    sign("backward.end.alt.fill", NSPoint(x: 188, y: top), 13.3, light(.previous))
    sign(s.playing ? "pause.fill" : "play.fill", NSPoint(x: s.playing ? 228 : 230, y: top), s.playing ? 26 : 28.3, light(.play))
    sign("forward.end.alt.fill", NSPoint(x: 268.5, y: top), 13.3, light(.next))

    let grey = NSColor(white: 1, alpha: 0.48), w = width + 2, r = line, part = s.length > 0 ? place / s.length : 0
    ProGlass.text(Self.clock(place), NSRect(x: 16, y: low - 10, width: w, height: 20), font, grey, .left, .byClipping)
    ProGlass.text(Self.clock(s.length), NSRect(x: 440 - w, y: low - 10, width: w, height: 20), font, grey, .right, .byClipping)
    track(r, part)
    if s.length > 0 {
      func x(_ t: Double) -> CGFloat { r.minX + knob.width / 2 + (r.width - knob.width) * CGFloat(max(0, min(1, t / s.length))) }
      NSColor(pro: s.cuts ? 0xFF453A : 0x30D158).setFill()
      for one in s.keeps { NSBezierPath(roundedRect: NSRect(x: x(one.a), y: r.minY, width: max(3, x(one.b) - x(one.a)), height: r.height), xRadius: 2, yRadius: 2).fill() }
      for (value, name) in [(s.a, "A"), (s.b, "B")] where value > 0 {
        NSColor(pro: 0x64D2FF).setFill()
        NSBezierPath(roundedRect: NSRect(x: x(value) - 1, y: r.midY - 8, width: 2, height: 16), xRadius: 1, yRadius: 1).fill()
        ProGlass.text(name, NSRect(x: x(value) - 8, y: r.midY - 21, width: 16, height: 12), .systemFont(ofSize: 9, weight: .bold), NSColor(pro: 0x64D2FF), .center)
      }
    }
    drop(r, part)
  }

  // MARK: Mouse

  func forget() { (dragged, pressed, start) = (nil, nil, nil); needsDisplay = true }

  private func value(_ p: NSPoint, _ r: NSRect) -> Double { Double(max(0, min(1, (p.x - r.minX - knob.width / 2) / (r.width - knob.width)))) }

  private func drag(_ p: NSPoint, _ done: Bool) {
    if dragged == .volume { owner?.volume?(value(p, sound)) } else if dragged == .time {
      target = value(p, line) * state.length
      hold = done ? Date().addingTimeInterval(0.35) : .distantPast
      owner?.seek?(target, done)
    }
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
    let p = convert(event.locationInWindow, from: nil)
    pressed = hit(p)
    if pressed == .volume || pressed == .time && state.length > 0 { dragged = pressed; drag(p, false) }
    else if pressed == nil, let bar = owner { start = (event.locationInWindow, bar.frame.origin) }
    needsDisplay = true
  }

  override func mouseDragged(with event: NSEvent) {
    if dragged != nil { drag(convert(event.locationInWindow, from: nil), false); return }
    guard let from = start, let bar = owner, let room = bar.superview else { return }
    let far = NSPoint(x: event.locationInWindow.x - from.mouse.x, y: (event.locationInWindow.y - from.mouse.y) * (room.isFlipped ? -1 : 1)), size = room.bounds.size
    var next = bar.frame
    next.origin = NSPoint(x: max(8, min(max(8, size.width - next.width - 8), from.bar.x + far.x)), y: max(8, min(max(8, size.height - next.height - 8), from.bar.y + far.y)))
    bar.frame = next
    ProQuickView.remember(room.isFlipped ? NSRect(x: next.minX, y: size.height - next.maxY, width: next.width, height: next.height) : next, in: size)
  }

  override func mouseUp(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    if dragged != nil { drag(p, true); dragged = nil } else if let part = pressed, part == hit(p) { owner?.act?(part) }
    (pressed, start) = (nil, nil)
    needsDisplay = true
  }

  override func scrollWheel(with event: NSEvent) {
    guard let part = hit(convert(event.locationInWindow, from: nil)), part == .speaker || part == .volume else { return }
    var delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.03)
    if event.isDirectionInvertedFromDevice { delta = -delta }
    owner?.volume?(max(0, min(1, state.volume + delta)))
  }

  override func rightMouseDown(with event: NSEvent) { if let menu = owner?.context?() { NSMenu.popUpContextMenu(menu, with: event, for: self) } }
}
