//
//  ProBar.swift
//  IINA Pro
//
//  The slim glass bar below the picture, the choice between the four bars and the lists that open above it.
//

import Cocoa

enum ProSkin: Int, CaseIterable {
  // The numbers are stored in the settings.
  case light, dark, original, quick
  static var allCases: [ProSkin] { [.original, .light, .dark, .quick] }

  static let key = "ProSkin"
  static var current: ProSkin {
    get { ProSkin(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .light }
    set {
      guard newValue != current else { return }
      UserDefaults.standard.set(newValue.rawValue, forKey: key)
      NotificationCenter.default.post(name: .proSkinChanged, object: nil)
    }
  }
  var title: String {
    switch self {
    case .light: return "IINA Pro Light"
    case .dark: return "IINA Pro Dark"
    case .original: return "IINA Original"
    case .quick: return "Original QuickTime"
    }
  }
  /// 1 as it is made, 0 can't be seen at all. It belongs to the whole bar.
  var opacity: CGFloat {
    get { CGFloat(max(0, min(1, UserDefaults.standard.object(forKey: "ProOpacity.\(rawValue)") as? Double ?? 1))) }
    nonmutating set {
      UserDefaults.standard.set(Double(newValue), forKey: "ProOpacity.\(rawValue)")
      NotificationCenter.default.post(name: .proOpacityChanged, object: nil)
    }
  }
  /// How much of it stays while the mouse is somewhere else. Never more than with the mouse.
  static let faint: CGFloat = 0.2
  var rest: CGFloat { min(Self.faint, opacity) }
  /// Pictures always use the slim bar.
  static var isDark: Bool { current == .dark }
  static var slim: ProSkin { isDark ? .dark : .light }

  static func menu(_ parent: NSMenu) {
    for skin in allCases {
      let row = parent.addItem(withTitle: skin.title, action: #selector(ProSkinAction.pick(_:)), keyEquivalent: "")
      row.target = ProSkinAction.shared
      row.tag = skin.rawValue
      row.state = skin == current ? .on : .off
    }
  }
}

final class ProSkinAction: NSObject, NSMenuDelegate {
  static let shared = ProSkinAction()
  @objc func pick(_ item: NSMenuItem) { ProSkin.current = ProSkin(rawValue: item.tag) ?? .light }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    ProSkin.menu(menu)
  }
}

extension Notification.Name {
  static let proSkinChanged = Notification.Name("ProSkinChanged")
  static let proOpacityChanged = Notification.Name("ProOpacityChanged")
}

extension NSColor {
  convenience init(pro hex: UInt32, _ alpha: CGFloat = 1) {
    self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
}

// MARK: - Drawing

/// The light glass: a drop of water, almost clear, with shine and a bright edge.
enum ProWater {
  static let top = NSColor(pro: 0xE2ECFF, 0.3), middle = NSColor(pro: 0x96B0E2, 0.2), bottom = NSColor(pro: 0xB0E6FF, 0.42), glow = NSColor(pro: 0xA0EBFF, 0.75)
  /// How much of the frosted layer lies below it. Without any of it nobody could read white signs on a white window.
  static let frost: CGFloat = 0.5
}

enum ProGlass {
  enum Icon: String {
    case play = "M 7 4.6 L 7 19.4 C 7 20.6 8.3 21.3 9.3 20.7 L 20.5 13.3 C 21.4 12.7 21.4 11.3 20.5 10.7 L 9.3 3.3 C 8.3 2.7 7 3.4 7 4.6 Z"
    case next = "M 4 5.8 L 4 18.2 C 4 19.2 5.1 19.8 5.9 19.2 L 14.5 13 C 15.2 12.5 15.2 11.5 14.5 11 L 5.9 4.8 C 5.1 4.2 4 4.8 4 5.8 Z M 16.6 6.2 C 16.6 5.86 16.71 5.53 16.91 5.26 C 17.1 4.99 17.38 4.78 17.71 4.68 C 18.03 4.57 18.37 4.57 18.69 4.68 C 19.02 4.78 19.3 4.99 19.49 5.26 C 19.69 5.53 19.8 5.86 19.8 6.2 L 19.8 17.8 C 19.8 18.14 19.69 18.47 19.49 18.74 C 19.3 19.01 19.02 19.22 18.69 19.32 C 18.37 19.43 18.03 19.43 17.71 19.32 C 17.38 19.22 17.1 19.01 16.91 18.74 C 16.71 18.47 16.6 18.14 16.6 17.8 Z"
    case pause = "M 5.5 5.7 C 5.5 4.76 6.26 4 7.2 4 L 8.4 4 C 9.34 4 10.1 4.76 10.1 5.7 L 10.1 18.3 C 10.1 19.24 9.34 20 8.4 20 L 7.2 20 C 6.26 20 5.5 19.24 5.5 18.3 Z M 13.9 5.7 C 13.9 4.76 14.66 4 15.6 4 L 16.8 4 C 17.74 4 18.5 4.76 18.5 5.7 L 18.5 18.3 C 18.5 19.24 17.74 20 16.8 20 L 15.6 20 C 14.66 20 13.9 19.24 13.9 18.3 Z"
    case speaker = "M 3 9.8 L 3 14.2 C 3 14.8 3.5 15.3 4.1 15.3 L 6.8 15.3 L 10.8 18.8 C 11.5 19.4 12.5 18.9 12.5 18 L 12.5 6 C 12.5 5.1 11.5 4.6 10.8 5.2 L 6.8 8.7 L 4.1 8.7 C 3.5 8.7 3 9.2 3 9.8 Z"
    case waves = "M 15.3 9.2 C 15.79 9.69 16.13 10.31 16.31 10.98 C 16.49 11.65 16.49 12.35 16.31 13.02 C 16.13 13.69 15.79 14.31 15.3 14.8 M 17.9 6.7 C 18.81 7.64 19.47 8.8 19.8 10.07 C 20.14 11.33 20.14 12.67 19.8 13.93 C 19.47 15.2 18.81 16.36 17.9 17.3"
    case cross = "M 15.8 9.6 L 20.6 14.4 M 20.6 9.6 L 15.8 14.4"
    case note = "M 9 4.5 L 9 14.7 C 8.41 14.43 7.75 14.34 7.1 14.43 C 6.46 14.53 5.86 14.81 5.37 15.24 C 4.87 15.66 4.52 16.22 4.34 16.85 C 4.15 17.47 4.15 18.14 4.34 18.76 C 4.52 19.39 4.88 19.95 5.38 20.37 C 5.87 20.8 6.47 21.07 7.12 21.16 C 7.76 21.26 8.42 21.16 9.01 20.89 C 9.61 20.62 10.11 20.18 10.46 19.64 C 10.81 19.09 11 18.45 11 17.8 L 11 8.3 L 18 6.8 L 18 12.8 C 17.41 12.53 16.76 12.44 16.12 12.53 C 15.47 12.63 14.87 12.9 14.38 13.32 C 13.89 13.75 13.53 14.3 13.35 14.92 C 13.16 15.54 13.15 16.2 13.33 16.82 C 13.5 17.45 13.85 18.01 14.34 18.44 C 14.82 18.87 15.42 19.15 16.06 19.26 C 16.7 19.36 17.35 19.28 17.95 19.02 C 18.54 18.77 19.05 18.35 19.41 17.81 C 19.78 17.28 19.98 16.65 20 16 L 20 2.6 Z"
  }
  private static var paths = [Icon: NSBezierPath]()

  private static func path(_ icon: Icon) -> NSBezierPath {
    if let done = paths[icon] { return done }
    let p = NSBezierPath()
    var n = [CGFloat](), command = ""
    func point(_ i: Int) -> NSPoint { NSPoint(x: n[i], y: n[i + 1]) }
    func finish() {
      switch command {
      case "M" where n.count == 2: p.move(to: point(0))
      case "L" where n.count == 2: p.line(to: point(0))
      case "C" where n.count == 6: p.curve(to: point(4), controlPoint1: point(0), controlPoint2: point(2))
      case "Z": p.close()
      default: break
      }
      n = []
    }
    for part in icon.rawValue.split(separator: " ") {
      if let value = Double(part) { n.append(CGFloat(value)) } else { finish(); command = String(part) }
    }
    finish()
    paths[icon] = p
    return p
  }

  /// Flipped coordinates: the drawings have their origin at the top left.
  static func draw(_ icon: Icon, _ center: NSPoint, _ size: CGFloat, _ color: NSColor, mirror: Bool = false, line: CGFloat? = nil) {
    guard let p = path(icon).copy() as? NSBezierPath else { return }
    let s = size / 24
    var t = AffineTransform(translationByX: center.x - (mirror ? -size : size) / 2, byY: center.y - size / 2)
    t.scale(x: mirror ? -s : s, y: s)
    p.transform(using: t)
    if let line = line {
      color.setStroke()
      p.lineWidth = line * s
      p.lineCapStyle = .round
      p.stroke()
    } else {
      color.setFill()
      p.fill()
    }
  }

  static func gradient(_ colors: [(NSColor, CGFloat)], _ path: NSBezierPath, _ angle: CGFloat) {
    NSGradient(colors: colors.map { $0.0 }, atLocations: colors.map { $0.1 }, colorSpace: .sRGB)?.draw(in: path, angle: angle)
  }

  /// The body of the bar in a flipped view.
  static func capsule(_ r: NSRect, dark: Bool) {
    let shape = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
    if dark {
      if let glass = NSImage(named: "ProGlasDunkel") {
        let cap = r.height / 2, w = glass.size.width, h = glass.size.height
        func part(_ from: NSRect, _ to: NSRect) {
          glass.draw(in: to, from: from, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        part(NSRect(x: 0, y: 0, width: 14, height: h), NSRect(x: r.minX, y: r.minY, width: cap, height: r.height))
        part(NSRect(x: 16, y: 0, width: w - 32, height: h), NSRect(x: r.minX + cap, y: r.minY, width: r.width - 2 * cap, height: r.height))
        part(NSRect(x: w - 14, y: 0, width: 14, height: h), NSRect(x: r.maxX - cap, y: r.minY, width: cap, height: r.height))
      } else {
        gradient([(NSColor(pro: 0x0C1236), 0), (NSColor(pro: 0x04071D), 0.55), (NSColor(pro: 0x0A1A5A), 1)], shape, 90)
      }
      return
    }
    gradient([(ProWater.top, 0), (ProWater.middle, 0.5), (ProWater.bottom, 1)], shape, 90)
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    // Light runs along the inside of the edge and gathers at the bottom.
    NSGraphicsContext.saveGraphicsState()
    let light = NSShadow(), outside = NSBezierPath(rect: r.insetBy(dx: -20, dy: -20))
    light.shadowColor = NSColor(white: 1, alpha: 0.6)
    light.shadowBlurRadius = 6
    light.shadowOffset = .zero
    light.set()
    outside.append(NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2))
    outside.windingRule = .evenOdd
    NSColor.black.setFill()
    outside.fill()
    NSGraphicsContext.restoreGraphicsState()
    let glow = ProWater.glow, deep: CGFloat = 8
    NSGradient(colors: [glow.withAlphaComponent(0), glow.withAlphaComponent(glow.alphaComponent * 0.32), glow], atLocations: [0, 0.55, 1], colorSpace: .sRGB)?
      .draw(in: NSRect(x: r.minX, y: r.maxY - deep, width: r.width, height: deep), angle: 90)
    let shine = NSRect(x: r.minX + 7, y: r.minY + 1.6, width: max(1, r.width - 14), height: r.height * 0.36)
    gradient([(NSColor(white: 1, alpha: 0.62), 0), (NSColor(white: 1, alpha: 0.02), 1)],
             NSBezierPath(roundedRect: shine, xRadius: min(9, shine.height / 2), yRadius: min(9, shine.height / 2)), 90)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    let ring = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2), inner = r.insetBy(dx: 1, dy: 1)
    ring.append(NSBezierPath(roundedRect: inner, xRadius: inner.height / 2, yRadius: inner.height / 2))
    ring.windingRule = .evenOdd
    ring.addClip()
    NSGradient(colors: [NSColor(white: 1, alpha: 1), NSColor(white: 1, alpha: 0.2), NSColor(white: 1, alpha: 0.9)], atLocations: [0, 0.45, 1], colorSpace: .sRGB)?
      .draw(in: r, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
  }

  /// The glass drop that marks the place under the mouse.
  static func drop(_ center: NSPoint, _ size: NSSize, _ alpha: CGFloat) {
    guard alpha > 0.01, let c = NSGraphicsContext.current else { return }
    let r = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    let shape = NSBezierPath(roundedRect: r, xRadius: size.height / 2, yRadius: size.height / 2)
    c.saveGraphicsState()
    c.cgContext.setAlpha(alpha)
    c.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    c.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.45)
    shadow.shadowBlurRadius = 5
    shadow.shadowOffset = NSSize(width: 0, height: -1.5)
    shadow.set()
    NSColor(pro: 0x9FB4DC, 0.5).setFill()
    shape.fill()
    c.restoreGraphicsState()
    gradient([(NSColor(white: 1, alpha: 0.62), 0), (NSColor(pro: 0xCFE0FF, 0.2), 0.45), (NSColor(pro: 0x7FDCFF, 0.34), 0.62), (NSColor(pro: 0xC9F4FF, 0.82), 1)], shape, 90)
    c.saveGraphicsState()
    shape.addClip()
    let shine = NSBezierPath(roundedRect: NSRect(x: r.minX + size.height * 0.36, y: r.minY + 1.5, width: r.width - size.height * 0.72, height: size.height * 0.24),
                             xRadius: 4, yRadius: 4)
    gradient([(NSColor(white: 1, alpha: 0.95), 0), (NSColor(white: 1, alpha: 0.1), 1)], shine, 90)
    c.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.85).setStroke()
    let rim = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: size.height / 2, yRadius: size.height / 2)
    rim.lineWidth = 1
    rim.stroke()
    c.cgContext.endTransparencyLayer()
    c.restoreGraphicsState()
  }

  static func text(_ s: String, _ r: NSRect, _ font: NSFont, _ color: NSColor, _ align: NSTextAlignment = .left, _ cut: NSLineBreakMode = .byTruncatingMiddle) {
    let style = NSMutableParagraphStyle()
    style.alignment = align
    style.lineBreakMode = cut
    let value = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    let h = ceil(value.size().height)
    value.draw(in: NSRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h))
  }

  /// Frosted glass behind a window without a frame.
  static func frost(_ size: NSSize, _ radius: CGFloat) -> NSVisualEffectView {
    let view = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    view.material = .hudWindow
    view.blendingMode = .behindWindow
    view.state = .active
    view.appearance = NSAppearance(named: .darkAqua)
    let edge = radius * 2 + 1
    let mask = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { r in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
      return true
    }
    mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    mask.resizingMode = .stretch
    view.maskImage = mask
    return view
  }

  static func time(_ t: Double) -> String {
    guard t.isFinite, t > 0 else { return "0:00" }
    let s = Int(t.rounded(.down))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

// MARK: - The bar

final class ProBarView: NSView {
  enum Part { case previous, play, next, speaker, volume, time, pointA, pointB, effect, duration, music }
  struct State: Equatable {
    var playing = false
    var volume = 1.0
    var muted = false
    var silent = false
    var position = 0.0
    var length = 0.0
    var a = 0.0
    var b = 0.0
    /// Scenes that were marked with K, or with D to go away.
    var keeps = [ProScene]()
    var cuts = false
    var count = ""
    var seconds = ""
    var music = false
    var open: Part?
  }
  static let height: CGFloat = 28

  let images: Bool
  var state = State() { didSet { if state != oldValue { needsDisplay = true } } }
  var act: ((Part) -> Void)?
  var seek: ((Double, Bool) -> Void)?
  var volume: ((Double) -> Void)?
  var loop: ((Double, Double) -> Void)?
  var context: (() -> NSMenu?)?
  private(set) var dragged: Part?
  private var hovered: Part?
  private var pressed: Part?
  private var drops: [Part: CGFloat] = [:]
  private var target = 0.0
  private var hold = Date.distantPast
  private var fade: Timer?
  private var area: NSTrackingArea?
  private var font: NSFont { .monospacedDigitSystemFont(ofSize: images ? 12.5 : 11 + 1.5 * ProBarPlan.room(bounds.width), weight: .medium) }

  init(images: Bool) {
    self.images = images
    super.init(frame: NSRect(x: 0, y: 0, width: 400, height: Self.height))
    wantsLayer = true
  }
  required init?(coder: NSCoder) { return nil }
  deinit { fade?.invalidate() }

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  /// Every part with its area; the whole height of the bar reacts.
  private func places() -> [(part: Part, rect: NSRect)] {
    let h = bounds.height, w = bounds.width
    var result = [(part: Part, rect: NSRect)]()
    if !images {
      let p = plan
      for (part, span) in [(Part.previous, p.previous), (.play, p.play), (.next, p.next), (.speaker, p.speaker), (.volume, p.volume), (.time, p.time)] {
        result.append((part, NSRect(x: span.x, y: 0, width: span.width, height: h)))
      }
      return result
    }
    var x: CGFloat = 11
    func add(_ part: Part, _ width: CGFloat) {
      result.append((part, NSRect(x: x, y: 0, width: width, height: h)))
      x += width
    }
    add(.previous, 27)
    add(.play, 29)
    add(.next, 27)
    var right = w - 11
    for (part, width) in [(Part.music, CGFloat(33)), (.duration, 46), (.effect, 58)] {
      right -= width
      result.append((part, NSRect(x: right, y: 0, width: width, height: h)))
      right -= 9
    }
    return result
  }

  /// The places in the bar of a video.
  private var plan: ProBarPlan {
    let text = String(ProGlass.time(state.length).map { $0.isNumber ? "0" : $0 }), font = self.font
    func wide(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) + 1 }
    return ProBarPlan(width: bounds.width, clock: wide(text), rest: wide("−" + text))
  }

  func rect(of part: Part) -> NSRect? { places().first { $0.part == part }?.rect }

  private func track(_ part: Part) -> NSRect? {
    guard let r = rect(of: part) else { return nil }
    let free = plan.inset
    return NSRect(x: r.minX + free, y: r.midY - 1.5, width: max(1, r.width - 2 * free), height: 3)
  }

  private var shownPosition: Double { dragged == .time || Date() < hold ? target : state.position }

  override func draw(_ dirtyRect: NSRect) {
    let dark = ProSkin.isDark
    ProGlass.capsule(bounds, dark: dark)
    let white = NSColor(white: 1, alpha: 0.96), y = bounds.midY, room = images ? 1 : ProBarPlan.room(bounds.width), small = 12 + 3 * room, large = 13.5 + 3.5 * room
    if !dark {
      // White on bright glass needs a fine edge.
      let edge = NSShadow()
      edge.shadowColor = NSColor(pro: 0x05143C, 0.6)
      edge.shadowBlurRadius = 1.2
      edge.shadowOffset = NSSize(width: 0, height: -0.6)
      edge.set()
    }
    func center(_ part: Part) -> NSPoint? { rect(of: part).map { NSPoint(x: $0.midX, y: y) } }
    func glow(_ part: Part) {
      guard hovered == part || state.open == part, let r = rect(of: part) else { return }
      let open = state.open == part
      let pill = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 4), xRadius: 10, yRadius: 10)
      if dark, open { ProGlass.gradient([(NSColor(pro: 0x9A72EE, 0.6), 0), (NSColor(pro: 0x48C8EE, 0.6), 1)], pill, 0) }
      else { NSColor(white: 1, alpha: open ? 0.3 : 0.14).setFill(); pill.fill() }
    }
    for part in [Part.previous, .play, .next, .speaker, .effect, .duration, .music] { glow(part) }
    if let c = center(.previous) { ProGlass.draw(.next, c, small, white, mirror: true) }
    if let c = center(.play) { ProGlass.draw(state.playing ? .pause : .play, c, large, white) }
    if let c = center(.next) { ProGlass.draw(.next, c, small, white) }
    func divider(_ x: CGFloat) {
      NSColor(white: 1, alpha: 0.32).setFill()
      NSRect(x: x, y: y - 7, width: 1, height: 14).fill()
    }
    if images {
      if let r = rect(of: .next) {
        divider(r.maxX + 5)
        let stop = rect(of: .effect)?.minX ?? bounds.maxX
        if stop - r.maxX > 90 { ProGlass.text(state.count, NSRect(x: r.maxX + 16, y: 0, width: stop - r.maxX - 24, height: bounds.height), font, white) }
      }
      if let r = rect(of: .effect) { ProGlass.text("Effect", r, font, white, .center); divider(r.maxX + 4) }
      if let r = rect(of: .duration) { ProGlass.text(state.seconds, r, font, white, .center); divider(r.maxX + 4) }
      if let c = center(.music) { ProGlass.draw(.note, c, 15, state.music ? white : NSColor(white: 1, alpha: 0.6)) }
      return
    }
    if let c = center(.speaker) {
      let tone = state.silent ? NSColor(white: 1, alpha: 0.4) : white
      ProGlass.draw(.speaker, c, large, tone)
      let quiet = state.muted || state.silent || state.volume <= 0
      ProGlass.draw(quiet ? .cross : .waves, c, large, tone, line: 1.9)
    }
    func line(_ r: NSRect, _ part: Double) {
      let full = NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5)
      (dark ? NSColor(white: 1, alpha: 0.18) : NSColor(pro: 0x10183A, 0.33)).setFill()
      full.fill()
      let done = NSRect(x: r.minX, y: r.minY, width: r.width * CGFloat(max(0, min(1, part))), height: r.height)
      guard done.width > 0.5 else { return }
      let path = NSBezierPath(roundedRect: done, xRadius: 1.5, yRadius: 1.5)
      if dark { ProGlass.gradient([(NSColor(pro: 0xA98BFF), 0), (NSColor(pro: 0x4FD5F3), 1)], path, 0) } else { NSColor.white.setFill(); path.fill() }
    }
    if let r = track(.volume) {
      let v = state.muted ? 0 : state.volume
      line(r, v)
      let big = dragged == .volume
      let size = 1 - 0.2 * (1 - room)
      ProGlass.drop(NSPoint(x: r.minX + r.width * CGFloat(v), y: y), NSSize(width: (big ? 28 : 24) * size, height: (big ? 18 : 16) * size), drops[.volume] ?? 0)
    }
    let plan = self.plan
    divider(plan.divider)
    ProGlass.text(ProGlass.time(shownPosition), NSRect(x: plan.clock, y: 0, width: plan.time.x - plan.clock, height: bounds.height), font, white, .left, .byClipping)
    guard let r = track(.time) else { return }
    let part = state.length > 0 ? shownPosition / state.length : 0
    line(r, part)
    if let edge = plan.rest {
      let rest = max(0, state.length - shownPosition)
      ProGlass.text("−" + ProGlass.time(rest), NSRect(x: plan.time.end, y: 0, width: edge - plan.time.end, height: bounds.height), font, white, .right, .byClipping)
    }
    if state.length > 0 {
      NSColor(pro: state.cuts ? 0xFF453A : dark ? 0x3DDC84 : 0x1FBF63).setFill()
      for one in state.keeps {
        let from = r.minX + r.width * CGFloat(min(1, one.a / state.length)), to = r.minX + r.width * CGFloat(min(1, one.b / state.length))
        NSBezierPath(roundedRect: NSRect(x: from, y: y - 4, width: max(3, to - from), height: 8), xRadius: 2.5, yRadius: 2.5).fill()
      }
      for (value, name) in [(state.a, "A"), (state.b, "B")] where value > 0 {
        let x = r.minX + r.width * CGFloat(min(1, value / state.length))
        let flag = NSBezierPath(roundedRect: NSRect(x: x - 6, y: 2.5, width: 12, height: 10), xRadius: 3, yRadius: 3)
        (dark ? NSColor(pro: 0x4FD5F3) : NSColor.white).setFill()
        flag.fill()
        NSRect(x: x - 0.75, y: 8, width: 1.5, height: 14).fill()
        ProGlass.text(name, NSRect(x: x - 6, y: 2, width: 12, height: 11), .systemFont(ofSize: 8.5, weight: .bold), NSColor(pro: 0x10183A), .center)
      }
    }
    let big = dragged == .time
    ProGlass.drop(NSPoint(x: r.minX + r.width * CGFloat(max(0, min(1, part))), y: y), NSSize(width: (big ? 44 : 36) - 10 * (1 - room), height: (big ? 24 : 19) - 3 * (1 - room)), drops[.time] ?? 0)
  }

  // MARK: Mouse

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }

  private func hit(_ point: NSPoint) -> Part? {
    guard bounds.insetBy(dx: 0, dy: -6).contains(point) else { return nil }
    if !images, state.length > 0, let r = track(.time) {
      // The flags sit in the upper half, below them the time can still be dragged.
      var near: Part?, best: CGFloat = 7
      for (flag, value) in [(Part.pointA, state.a), (Part.pointB, state.b)] where value > 0 {
        let x: CGFloat = r.minX + r.width * CGFloat(value / state.length)
        let far = abs(x - point.x)
        if far < best { near = flag; best = far }
      }
      if let near = near, point.y < bounds.midY { return near }
    }
    return places().first { $0.rect.minX <= point.x && point.x < $0.rect.maxX }?.part
  }

  private func hover(_ part: Part?) {
    if part != hovered { hovered = part; needsDisplay = true }
    for key in [Part.time, .volume] {
      if part == key || dragged == key { drops[key] = 1; needsDisplay = true }
    }
    if drops.contains(where: { $0.value > 0 && $0.key != hovered && $0.key != dragged }) { startFade() }
  }

  private func startFade() {
    guard fade == nil else { return }
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
      guard let self = self else { timer.invalidate(); return }
      var busy = false
      for key in [Part.time, .volume] where key != self.hovered && key != self.dragged {
        guard let now = self.drops[key], now > 0 else { continue }
        self.drops[key] = max(0, now - 0.1)
        busy = true
      }
      self.needsDisplay = true
      if !busy { timer.invalidate(); self.fade = nil }
    }
    RunLoop.main.add(timer, forMode: .common)
    fade = timer
  }

  func forgetMouse() {
    dragged = nil
    pressed = nil
    hovered = nil
    drops = [:]
    needsDisplay = true
  }

  override func mouseMoved(with event: NSEvent) { hover(hit(convert(event.locationInWindow, from: nil))) }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) { if dragged == nil { hover(nil) } }

  private func value(_ point: NSPoint, _ part: Part) -> Double {
    guard let r = track(part) else { return 0 }
    return Double(max(0, min(1, (point.x - r.minX) / r.width)))
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
    let point = convert(event.locationInWindow, from: nil)
    pressed = hit(point)
    switch pressed {
    case .time?, .volume?, .pointA?, .pointB?:
      if pressed == .volume || state.length > 0 { dragged = pressed; hover(pressed); drag(point, false) }
    default: break
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard dragged != nil else { return }
    drag(convert(event.locationInWindow, from: nil), false)
  }

  override func mouseUp(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if dragged != nil {
      drag(point, true)
      dragged = nil
      hover(hit(point))
    } else if let part = pressed, part == hit(point) { act?(part) }
    pressed = nil
  }

  private func drag(_ point: NSPoint, _ done: Bool) {
    switch dragged {
    case .volume?: volume?(value(point, .volume))
    case .time?:
      target = value(point, .time) * state.length
      hold = done ? Date().addingTimeInterval(0.35) : .distantPast
      seek?(target, done)
    case .pointA?, .pointB?:
      let t = max(0.001, value(point, .time) * state.length)
      if dragged == .pointA { state.a = state.b > 0 ? min(t, state.b - 0.1) : t } else { state.b = max(t, state.a + 0.1) }
      if done { loop?(state.a, state.b) }
    default: break
    }
    needsDisplay = true
  }

  override func scrollWheel(with event: NSEvent) {
    guard let part = hit(convert(event.locationInWindow, from: nil)), [.speaker, .volume, .music].contains(part) else { return }
    var delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.03)
    if event.isDirectionInvertedFromDevice { delta = -delta }
    volume?(max(0, min(1, state.volume + delta)))
  }

  override func rightMouseDown(with event: NSEvent) {
    if let menu = context?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
  }
}

// MARK: - Showing and hiding

private final class ProBarPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// Puts the bar below a window, or into the black border in full screen. The bar of QuickTime always lies on the picture.
/// With a film it is faint while the mouse moves over the picture, strong with the mouse on it and gone when the mouse rests.
final class ProBarHost: NSObject {
  static let gap: CGFloat = 8
  static let least: CGFloat = 285
  static var need: CGFloat { gap + ProBarView.height + 4 }

  let bar: ProBarView
  private lazy var quick: ProQuickView = {
    let q = ProQuickView()
    q.act = { [weak self] part in self?.bar.act?(part) }
    q.seek = { [weak self] time, done in self?.bar.seek?(time, done) }
    q.volume = { [weak self] value in self?.bar.volume?(value) }
    q.context = { [weak self] in self?.bar.context?() }
    return q
  }()
  private var isQuick: Bool { !bar.images && ProSkin.current == .quick }
  /// The one that is seen.
  private var face: NSView { isQuick ? quick : bar }
  private var skin: ProSkin { isQuick ? .quick : ProSkin.slim }
  private weak var window: NSWindow?
  var fullscreen: () -> Bool = { false }
  var ready: () -> Bool = { true }
  /// Height of the black border below the picture in full screen.
  var border: () -> CGFloat = { 0 }
  /// Keeps the lower part of a full screen window free for the bar.
  var reserve: (CGFloat) -> Void = { _ in }
  var update: () -> Void = {}
  /// It is there with all of its strength, because the mouse is on it.
  private(set) var shown = false
  /// It is there, but faint.
  private var resting = false
  private var beat = 0
  /// Where the mouse was and when it last moved over the film.
  private var seen: NSPoint?
  private var stirred = Date.distantPast
  /// It hides after the same time as IINA's own bar, by the same settings.
  private var awake: Bool {
    let time = Date().timeIntervalSince(stirred)
    return Preference.bool(for: .enableControlBarAutoHide) ? time < Double(Preference.float(for: .controlBarAutoHideTimeout)) : stirred != .distantPast
  }
  private var panel: ProBarPanel?
  private var timer: Timer?
  private var outside: Date?
  /// Since when the mouse is where the bar belongs.
  private var entered: Date?
  /// Where the mouse stood still until the bar went away in full screen.
  private var rested: NSPoint?
  private var scout: Timer?
  private var lastMove = Date()
  private var lastPoint = NSPoint.zero
  private var original: NSRect?
  private var placed: NSRect?
  private var moving = false
  private var overlay = false
  private var popup: ProPopup?
  private var observers = [NSObjectProtocol]()

  init(_ window: NSWindow, images: Bool) {
    self.window = window
    bar = ProBarView(images: images)
    super.init()
    let center = NotificationCenter.default
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in self?.follow() })
    }
    observers.append(center.addObserver(forName: .proSkinChanged, object: nil, queue: .main) { [weak self] _ in
      // Light and dark are built differently.
      if self?.resting == true { self?.hideNow() }
      self?.bar.needsDisplay = true
    })
    observers.append(center.addObserver(forName: .proOpacityChanged, object: nil, queue: .main) { [weak self] _ in
      guard let self = self, self.shown || self.resting else { return }
      let full = self.shown ? self.skin.opacity : self.skin.rest
      if self.overlay { self.face.alphaValue = full } else { self.panel?.alphaValue = full }
    })
    let next = Timer(timeInterval: 1 / 20, repeats: true) { [weak self] _ in self?.mouseMoved() }
    next.tolerance = 0.01
    RunLoop.main.add(next, forMode: .common)
    scout = next
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    timer?.invalidate()
    scout?.invalidate()
    panel?.orderOut(nil)
  }

  /// Where the window belongs while the bar has moved it.
  var home: NSRect? { shown && !overlay ? original : nil }

  func contains(_ event: NSEvent) -> Bool {
    shown && overlay && face.superview != nil && face.bounds.contains(face.convert(event.locationInWindow, from: nil))
  }

  /// The bar inside a full screen window: in the black border, if that is high enough.
  private func inner(_ size: NSSize) -> NSRect {
    let free = border(), width = min(1100, size.width - 40)
    return NSRect(x: (size.width - width) / 2, y: free >= ProBarView.height + 12 ? (free - ProBarView.height) / 2 : Self.gap, width: width, height: ProBarView.height)
  }

  /// Only here does the mouse bring up the bar: where the bar itself lies, never over the picture.
  private var zone: NSRect {
    guard let w = window else { return .zero }
    let f = w.frame
    if isQuick { return ProQuickView.place(in: w.contentView?.bounds.size ?? f.size).offsetBy(dx: f.minX, dy: f.minY).insetBy(dx: -3, dy: -3) }
    if fullscreen() {
      let place = inner(w.contentView?.bounds.size ?? f.size)
      return NSRect(x: f.minX + place.minX, y: f.minY, width: place.width, height: place.maxY + 4)
    }
    if resting, !overlay, let p = panel { return p.frame.insetBy(dx: 0, dy: -3) }
    let below = under(f), place = NSRect(x: below.minX, y: below.minY, width: below.width, height: below.height + 3)
    guard let area = (w.screen ?? NSScreen.main)?.visibleFrame, place.minY < area.minY - 0.5 else { return place }
    // There is no space below the window, so its lowest visible edge has to do.
    let edge = max(f.minY, area.minY)
    return NSRect(x: f.minX, y: area.minY, width: f.width, height: edge - area.minY + 8)
  }

  /// Below a window. Very narrow windows get a bar that is wider than they are.
  private func under(_ f: NSRect) -> NSRect {
    let width = max(Self.least, f.width), area = (window?.screen ?? NSScreen.main)?.visibleFrame ?? f
    let x = width > f.width ? max(area.minX, min(f.midX - width / 2, area.maxX - width)) : f.minX
    return NSRect(x: x, y: f.minY - Self.gap - ProBarView.height, width: width, height: ProBarView.height)
  }

  /// Another window may lie over the place of the bar.
  private func covered(_ point: NSPoint) -> Bool {
    // Before a window is on the screen and after it has gone its number is -1. Nothing can be asked about it then.
    guard let w = window, w.isVisible, let own = CGWindowID(exactly: w.windowNumber), own > 0 else { return true }
    let top = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
    guard top > 0, top != w.windowNumber, !(resting && top == panel?.windowNumber) else { return false }
    let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], own) as? [[String: Any]] ?? []
    return above.contains { ($0[kCGWindowNumber as String] as? Int) == top }
  }

  /// Looks for the mouse. Outside of the window it sends no events.
  func mouseMoved() {
    if !bar.images { stir() }
    stay()
    guard !shown, !moving, let w = window, w.isVisible, !w.isMiniaturized, w.isOnActiveSpace, NSEvent.pressedMouseButtons == 0 else { entered = nil; return }
    let point = NSEvent.mouseLocation
    if let rested = rested {
      if rested == point { return }
      self.rested = nil
    }
    guard zone.contains(point), ready(), !covered(point) else { entered = nil; return }
    // A mouse that only passes by changes nothing.
    guard let since = entered else { entered = Date(); return }
    if Date().timeIntervalSince(since) > 0.03 { show() }
  }

  private func stir() {
    let point = NSEvent.mouseLocation
    defer { seen = point }
    // A film that opens under the mouse has not been touched yet.
    guard let old = seen, old != point, let w = window else { return }
    var place = w.frame
    if !fullscreen(), !isQuick { place = place.union(zone) }
    stirred = place.contains(point) && !covered(point) ? Date() : .distantPast
  }

  /// The faint bar: it comes when the mouse moves over the film and goes when it rests or leaves.
  private func stay() {
    guard !bar.images, !shown, !moving else { return }
    guard let w = window, w.isVisible, !w.isMiniaturized, ready(), skin.rest > 0 else {
      if resting { hideNow() }
      return
    }
    guard awake else {
      if resting {
        resting = false
        let inFull = overlay
        fade(0, 0.25) { [weak self] in
          guard let self = self, !self.shown, !self.resting else { return }
          self.remove(inFull)
        }
      }
      return
    }
    let inside = fullscreen() || isQuick
    if resting, overlay != inside || (overlay ? face.superview !== w.contentView : panel?.parent !== w) { hideNow() }
    if resting {
      beat += 1
      if beat % 3 == 0, w.occlusionState.contains(.visible) {
        refresh()
        // Whatever has moved it, it belongs to the film.
        follow()
      }
      return
    }
    resting = true
    overlay = inside
    // It may still be fading away.
    let there = overlay ? face.superview === w.contentView : panel?.parent === w
    forgetMouse()
    refresh()
    if overlay { showInside(w) } else { showBelow(w) }
    if !there { set(0) }
    fade(skin.rest, 0.2)
  }

  /// The strength of the whole bar.
  private func set(_ strength: CGFloat) {
    if !overlay { bar.alphaValue = 1 }
    if overlay { face.alphaValue = strength } else { panel?.alphaValue = strength }
  }

  private func fade(_ strength: CGFloat, _ time: TimeInterval, _ done: @escaping () -> Void = {}) {
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = time
      if overlay { face.animator().alphaValue = strength } else { panel?.animator().alphaValue = strength }
    }) { done() }
  }

  func show() {
    guard !shown, !moving, let w = window else { return }
    let there = resting && overlay == (fullscreen() || isQuick)
    if resting, !there { hideNow() }
    resting = false
    shown = true
    outside = nil
    entered = nil
    lastMove = Date()
    overlay = fullscreen() || isQuick
    forgetMouse()
    refresh()
    if !overlay, there { makeRoom() } else if overlay { showInside(w) } else { showBelow(w) }
    if !there { set(0) }
    fade(skin.opacity, 0.12)
    let next = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(next, forMode: .common)
    timer = next
  }

  private func refresh() {
    update()
    if isQuick { quick.state = bar.state }
  }
  private func forgetMouse() {
    bar.forgetMouse()
    if isQuick { quick.forgetMouse() }
  }

  private func showInside(_ w: NSWindow) {
    guard let content = w.contentView else { return }
    if isQuick {
      quick.removeFromSuperview()
      content.addSubview(quick, positioned: .above, relativeTo: nil)
      place(quick, content)
      return
    }
    let size = content.bounds.size, place = inner(size), roomy = border() >= ProBarView.height + 12
    bar.removeFromSuperview()
    content.addSubview(bar, positioned: .above, relativeTo: nil)
    bar.frame = NSRect(x: place.minX, y: content.isFlipped ? size.height - place.maxY : place.minY, width: place.width, height: place.height)
    if shown { reserve(roomy ? 0 : Self.need + 4) }
  }

  private func place(_ view: ProQuickView, _ content: NSView) {
    let size = content.bounds.size, r = ProQuickView.place(in: size)
    view.fit(NSRect(x: r.minX, y: content.isFlipped ? size.height - r.maxY : r.minY, width: r.width, height: r.height))
  }

  private func showBelow(_ w: NSWindow) {
    if shown { makeRoom() }
    let p = panel ?? {
      let p = ProBarPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: ProBarView.height), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
      p.title = "IINA Pro Bar"
      p.isOpaque = false
      p.backgroundColor = .clear
      p.hasShadow = false
      p.hidesOnDeactivate = false
      p.isReleasedWhenClosed = false
      p.isExcludedFromWindowsMenu = true
      p.acceptsMouseMovedEvents = true
      p.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
      p.animationBehavior = .none
      panel = p
      return p
    }()
    bar.removeFromSuperview()
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: ProBarView.height))
    if !ProSkin.isDark {
      let frost = ProGlass.frost(host.bounds.size, ProBarView.height / 2)
      frost.alphaValue = ProWater.frost
      frost.autoresizingMask = [.width, .height]
      host.addSubview(frost)
    }
    bar.frame = host.bounds
    bar.autoresizingMask = [.width, .height]
    host.addSubview(bar)
    p.contentView = host
    p.level = w.level
    follow()
    w.addChildWindow(p, ordered: .above)
  }

  private func follow() {
    if shown || resting, isQuick, !quick.isMoving, let content = window?.contentView, quick.superview === content { place(quick, content) }
    if resting, overlay, !isQuick, let content = window?.contentView, bar.superview === content {
      let r = inner(content.bounds.size)
      bar.frame = NSRect(x: r.minX, y: content.isFlipped ? content.bounds.height - r.maxY : r.minY, width: r.width, height: r.height)
    }
    guard shown || resting, !overlay, let w = window, let p = panel else { return }
    var next = under(w.frame)
    // Without space below the window it lies on the lower edge of the picture, where it also is once the window has moved up.
    if !bar.images, let area = (w.screen ?? NSScreen.main)?.visibleFrame { next.origin.y = max(next.minY, area.minY + 4) }
    if p.frame != next { p.setFrame(next, display: true) }
  }

  /// The window moves up, or gets smaller, if there is no space left below it.
  private func makeRoom() {
    guard let w = window, let area = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
    let f = w.frame
    guard f.minY - Self.need < area.minY - 0.5 else { return }
    var next = f
    next.origin.y = area.minY + Self.need
    if next.maxY > area.maxY {
      let height = area.maxY - next.minY
      let width = f.width * height / max(1, f.height)
      next = NSRect(x: f.midX - width / 2, y: next.minY, width: width, height: height)
    }
    original = f
    glide(w, next)
  }

  private func glide(_ w: NSWindow, _ frame: NSRect) {
    placed = frame
    moving = true
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.14
      w.animator().setFrame(frame, display: true)
    }) { [weak self] in
      guard let self = self else { return }
      self.moving = false
      self.follow()
    }
  }

  private func tick() {
    guard let w = window else { hideNow(); return }
    guard w.isVisible, !w.isMiniaturized, (fullscreen() || isQuick) == overlay, face.superview != nil, ready() else { hideNow(); return }
    refresh()
    let point = NSEvent.mouseLocation
    if point != lastPoint { lastPoint = point; lastMove = Date() }
    let busy = bar.dragged != nil || isQuick && (quick.dragged != nil || quick.isMoving) || popup != nil || bar.state.open != nil
    if !overlay, !moving, NSEvent.pressedMouseButtons == 0, placed.map({ !w.frame.isClose($0) }) ?? true {
      // Moved by the user or resized for another video.
      original = nil
      placed = nil
      makeRoom()
    }
    let inside = overlay ? zone.insetBy(dx: -10, dy: -6).contains(point) : panel.map { $0.frame.insetBy(dx: -8, dy: -Self.gap).contains(point) } ?? false
    // With a film it stays as long as the mouse is on it, like IINA's own bar.
    if bar.images, fullscreen(), !busy, Date().timeIntervalSince(lastMove) > 3 {
      NSCursor.setHiddenUntilMouseMoves(true)
      rested = point
      hide()
      return
    }
    if inside || busy || moving { outside = nil; return }
    if let since = outside { if Date().timeIntervalSince(since) > 0.2 { hide() } } else { outside = Date() }
  }

  func hide() {
    guard shown else { return }
    let inFull = overlay
    finish()
    resting = !bar.images && awake && skin.rest > 0 && ready()
    fade(resting ? skin.rest : 0, 0.15) { [weak self] in
      guard let self = self, !self.shown, !self.resting else { return }
      self.remove(inFull)
    }
  }

  func hideNow() {
    guard shown || bar.superview != nil || !bar.images && quick.superview != nil else { return }
    let inFull = overlay
    resting = false
    if shown { finish(animated: false) }
    remove(inFull)
  }

  private func finish(animated: Bool = true) {
    shown = false
    timer?.invalidate()
    timer = nil
    closePopup()
    forgetMouse()
    if overlay { reserve(0) }
    if !overlay, let w = window, let back = original, let here = placed, w.frame.isClose(here) || moving, !fullscreen() {
      if animated { glide(w, back) } else { w.setFrame(back, display: true) }
    }
    original = nil
    placed = nil
  }

  private func remove(_ inFull: Bool) {
    bar.removeFromSuperview()
    if !bar.images { quick.removeFromSuperview() }
    if let p = panel { window?.removeChildWindow(p); p.orderOut(nil) }
  }

  // MARK: Lists

  func toggle(_ part: ProBarView.Part, width: CGFloat, rows: @escaping () -> [ProPopup.Row], pick: @escaping (Int) -> Bool, remove: ((Int) -> Void)? = nil) {
    let again = bar.state.open == part
    closePopup()
    guard !again, let w = window, let host = bar.window, let place = bar.rect(of: part) else { return }
    let area = host.convertToScreen(bar.convert(place, to: nil))
    let list = ProPopup(rows: rows, width: width)
    list.pick = pick
    list.remove = remove
    list.closed = { [weak self] in
      self?.popup = nil
      self?.bar.state.open = nil
    }
    popup = list
    bar.state.open = part
    list.show(above: area, of: w)
  }

  func closePopup() { popup?.close() }
}

extension NSRect {
  func isClose(_ o: NSRect) -> Bool {
    abs(minX - o.minX) < 3 && abs(minY - o.minY) < 3 && abs(width - o.width) < 3 && abs(height - o.height) < 3
  }
}

// MARK: - Lists above the bar

final class ProPopup: NSObject {
  struct Row {
    var title: String
    var on = false
    var add = false
    var removable = false
    var faded = false
  }
  fileprivate let rows: () -> [Row]
  var pick: ((Int) -> Bool)?
  var remove: ((Int) -> Void)?
  var closed: (() -> Void)?
  private let panel: ProBarPanel
  private let list: ProPopupView
  private let width: CGFloat
  private var anchor = NSRect.zero
  private var monitors = [Any]()

  init(rows: @escaping () -> [Row], width: CGFloat) {
    self.rows = rows
    self.width = width
    panel = ProBarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    list = ProPopupView()
    super.init()
    list.owner = self
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.acceptsMouseMovedEvents = true
    panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
  }

  func show(above area: NSRect, of window: NSWindow) {
    anchor = area
    panel.level = window.level
    fit()
    window.addChildWindow(panel, ordered: .above)
    panel.alphaValue = 0
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.12
      panel.animator().alphaValue = 1
    }
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
    if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
      guard let self = self else { return event }
      if event.type == .keyDown {
        guard event.keyCode == 53 else { return event }
        self.close()
        return nil
      }
      // The bar itself decides what a click on it means.
      if event.window !== self.panel, !(event.window?.contentView?.hitTest(event.locationInWindow) is ProBarView) { self.close() }
      return event
    }) { monitors.append(m) }
    if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in self?.close() }) { monitors.append(m) }
  }

  fileprivate func fit() {
    list.rows = rows()
    let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
    let room = (screen?.visibleFrame.maxY ?? 800) - anchor.maxY - 20
    let most = max(3, min(18, Int((room - 12) / ProPopupView.row)))
    list.visibleRows = min(list.rows.count, most)
    let size = NSSize(width: width, height: CGFloat(list.visibleRows) * ProPopupView.row + 12)
    var x = anchor.maxX + 6 - width
    if let f = screen?.visibleFrame { x = max(f.minX + 6, min(x, f.maxX - width - 6)) }
    panel.setFrame(NSRect(x: x, y: anchor.maxY + 6, width: size.width, height: size.height), display: false)
    let host = NSView(frame: NSRect(origin: .zero, size: size))
    host.addSubview(ProGlass.frost(size, 16))
    list.frame = host.bounds
    host.addSubview(list)
    panel.contentView = host
    list.needsDisplay = true
  }

  fileprivate func chosen(_ index: Int) {
    if pick?(index) ?? true { close() } else if panel.isVisible { fit() }
  }

  fileprivate func removed(_ index: Int) {
    remove?(index)
    fit()
  }

  func close() {
    monitors.forEach { NSEvent.removeMonitor($0) }
    monitors = []
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    let done = closed
    closed = nil
    done?()
  }
}

private final class ProPopupView: NSView {
  static let row: CGFloat = 27
  weak var owner: ProPopup?
  var rows = [ProPopup.Row]()
  var visibleRows = 0 { didSet { offset = max(0, min(offset, rows.count - visibleRows)) } }
  private var offset = 0
  private var travel: CGFloat = 0
  private var hovered: Int?
  private var overCross = false
  private var area: NSTrackingArea?

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func rect(_ line: Int) -> NSRect { NSRect(x: 6, y: 6 + CGFloat(line) * Self.row, width: bounds.width - 12, height: Self.row) }

  override func draw(_ dirtyRect: NSRect) {
    let dark = ProSkin.isDark
    let shape = NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16)
    if dark { ProGlass.gradient([(NSColor(pro: 0x0C1236, 0.94), 0), (NSColor(pro: 0x04071D, 0.95), 0.55), (NSColor(pro: 0x0A1A5A, 0.94), 1)], shape, 90) }
    else { ProGlass.gradient([(NSColor(pro: 0x9299B4, 0.82), 0), (NSColor(pro: 0x6B738F, 0.86), 1)], shape, 90) }
    let rim = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
    (dark ? NSColor(pro: 0x6F8DF0, 0.85) : NSColor(white: 1, alpha: 0.55)).setStroke()
    rim.stroke()
    let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    for line in 0..<visibleRows {
      let index = line + offset
      guard rows.indices.contains(index) else { break }
      let item = rows[index], r = rect(line)
      let pill = NSBezierPath(roundedRect: r.insetBy(dx: 0, dy: 0.5), xRadius: 10, yRadius: 10)
      if item.on {
        if dark { ProGlass.gradient([(NSColor(pro: 0x9A72EE, 0.72), 0), (NSColor(pro: 0x48C8EE, 0.68), 1)], pill, 0) }
        else { ProGlass.gradient([(NSColor(white: 1, alpha: 0.44), 0), (NSColor(white: 1, alpha: 0.24), 1)], pill, 90) }
      }
      if hovered == index { NSColor(white: 1, alpha: 0.16).setFill(); pill.fill() }
      let tone = NSColor(white: 1, alpha: item.faded ? 0.45 : 1)
      if item.on || item.add { ProGlass.text(item.add ? "+" : "✓", NSRect(x: r.minX, y: r.minY, width: 26, height: r.height), font, tone, .center) }
      let cross = item.removable && hovered == index
      ProGlass.text(item.title, NSRect(x: r.minX + 27, y: r.minY, width: r.width - 35 - (cross ? 20 : 0), height: r.height), font, tone)
      if cross {
        ProGlass.text("✕", NSRect(x: r.maxX - 25, y: r.minY, width: 22, height: r.height), .systemFont(ofSize: 11, weight: .bold),
                      NSColor(white: 1, alpha: overCross ? 1 : 0.6), .center)
      }
    }
    // Small marks tell that the list goes on.
    if offset > 0 { ProGlass.text("⌃", NSRect(x: bounds.maxX - 24, y: 4, width: 14, height: 10), .systemFont(ofSize: 10), .white, .center) }
    if offset + visibleRows < rows.count {
      ProGlass.text("⌄", NSRect(x: bounds.maxX - 24, y: bounds.maxY - 16, width: 14, height: 10), .systemFont(ofSize: 10), .white, .center)
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }

  private func index(_ event: NSEvent) -> Int? {
    let p = convert(event.locationInWindow, from: nil)
    let line = Int(floor((p.y - 6) / Self.row))
    guard line >= 0, line < visibleRows, rows.indices.contains(line + offset) else { return nil }
    overCross = rows[line + offset].removable && p.x > bounds.maxX - 32
    return line + offset
  }

  override func mouseMoved(with event: NSEvent) { hovered = index(event); needsDisplay = true }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) { hovered = nil; needsDisplay = true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    guard let i = index(event) else { return }
    if overCross { owner?.removed(i) } else { owner?.chosen(i) }
  }
  override func scrollWheel(with event: NSEvent) {
    travel += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)
    while abs(travel) >= 20 {
      offset = max(0, min(rows.count - visibleRows, offset + (travel > 0 ? -1 : 1)))
      travel += travel > 0 ? -20 : 20
    }
    hovered = index(event)
    needsDisplay = true
  }
}
