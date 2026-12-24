//
//  ProCrop.swift
//  IINA Pro
//
//  Cutting the picture: a frame over the running video, and Crop & Cut with 4:3 for tube televisions.
//

import AVFoundation
import Cocoa

// MARK: - The crop of the running video

extension PlayerCore {
  /// The whole picture of the open file, how it is stored and how it is seen.
  var proPicture: ProSource? {
    guard info.state.loaded, let w = info.videoWidth, let h = info.videoHeight, w > 1, h > 1 else { return nil }
    let shape = engine.shape ?? mpv.getDouble("video-params/aspect")
    return ProSource(width: w, height: h, pixel: shape > 0 ? shape * Double(h) / Double(w) : 1, turn: mpv.getInt(MPVProperty.videoParamsRotate),
                      mirror: info.mirrorFilter != nil, flip: info.flipFilter != nil)
  }

  /// What is shown now, nil for the whole picture.
  var proCutNow: ProCut? {
    guard let picture = proPicture, let filter = mpv.getFilters(MPVProperty.vf).first(where: { $0.label == Constants.FilterName.crop }),
          let part = ProEngine.part(filter) else { return nil }
    let w = min(Int(part.width), picture.width), h = min(Int(part.height), picture.height)
    guard w > 0, h > 0 else { return nil }
    return ProCut(x: min(max(0, part.x.map { Int($0) } ?? (picture.width - w) / 2), picture.width - w),
                  y: min(max(0, part.y.map { Int($0) } ?? (picture.height - h) / 2), picture.height - h), w: w, h: h)
  }

  /// Shows only a part of the picture, nil shows all of it again. `name` is the entry of the menu that was chosen.
  func proCrop(_ cut: ProCut?, _ name: String? = nil) {
    let there = mpv.getFilters(MPVProperty.vf).contains { $0.label == Constants.FilterName.crop }
    guard let cut = cut, let picture = proPicture, !picture.isWhole(cut) else {
      if there { _ = removeVideoFilter("@" + Constants.FilterName.crop) }
      info.cropFilter = nil
      info.unsureCrop = "None"
      engine.noteCrop()
      return
    }
    let filter = MPVFilter.crop(w: cut.w, h: cut.h, x: cut.x, y: cut.y)
    filter.label = Constants.FilterName.crop
    // First in the row, because its pixels are those of the file. A filter with the same name is replaced where it is.
    guard addVideoFilter(filter.stringFormat, first: !there) else { return }
    info.cropFilter = filter
    info.unsureCrop = name ?? cut.text
    engine.noteCrop()
  }
}

// MARK: - The frame

/// A frame over a picture. It can be pulled at every edge and corner, and counts in parts of the picture from the upper left corner.
final class ProCropFrame: NSView {
  private enum Grip { case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, inside, new }

  /// Where the picture lies in this view, and its size in pixels.
  var picture = CGRect.zero { didSet { if picture != oldValue { needsDisplay = true } } }
  var pixels = CGSize(width: 1920, height: 1080) { didSet { if pixels != oldValue { needsDisplay = true } } }
  var part = ProSource.whole { didSet { if part != oldValue { needsDisplay = true } } }
  /// Opposite edges move together.
  var even = false
  /// Every change by the mouse. At the end with `true`.
  var changed: ((Bool) -> Void)?
  private var grip: Grip? { didSet { needsDisplay = true } }
  private var start = CGPoint.zero, old = CGRect.zero
  private var area: NSTrackingArea?
  private static let reach: CGFloat = 15

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private var box: CGRect {
    CGRect(x: picture.minX + part.minX * picture.width, y: picture.minY + part.minY * picture.height, width: part.width * picture.width, height: part.height * picture.height)
  }

  private func find(_ p: CGPoint) -> Grip {
    let b = box, out = Self.reach
    guard b.insetBy(dx: -out, dy: -out).contains(p) else { return .new }
    // The middle of a small frame stays free for moving it.
    let inX = min(out, b.width / 3), inY = min(out, b.height / 3)
    let left = p.x < b.minX + inX, right = p.x > b.maxX - inX, top = p.y < b.minY + inY, bottom = p.y > b.maxY - inY
    if top { return left ? .topLeft : right ? .topRight : .top }
    if bottom { return left ? .bottomLeft : right ? .bottomRight : .bottom }
    if left { return .left }
    if right { return .right }
    return part == ProSource.whole ? .new : .inside
  }

  // MARK: Mouse

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }

  override func mouseMoved(with event: NSEvent) {
    guard grip == nil else { return }
    cursor(find(convert(event.locationInWindow, from: nil))).set()
  }

  override func mouseExited(with event: NSEvent) { if grip == nil { NSCursor.arrow.set() } }

  private func cursor(_ grip: Grip) -> NSCursor {
    switch grip {
    case .left, .right: return .resizeLeftRight
    case .top, .bottom: return .resizeUpDown
    case .inside: return even ? .arrow : .openHand
    case .new: return even ? .arrow : .crosshair
    default: return .crosshair
    }
  }

  override func mouseDown(with event: NSEvent) {
    guard picture.width > 1, picture.height > 1 else { return }
    window?.makeFirstResponder(self)
    start = convert(event.locationInWindow, from: nil)
    old = part
    grip = find(start)
    if grip == .inside, !even { NSCursor.closedHand.set() }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let grip = grip else { return }
    let p = convert(event.locationInWindow, from: nil)
    guard let next = pulled(grip, p) else { return }
    part = next
    changed?(false)
  }

  override func mouseUp(with event: NSEvent) {
    guard grip != nil else { return }
    grip = nil
    mouseMoved(with: event)
    changed?(true)
  }

  override func rightMouseDown(with event: NSEvent) {}

  private func pulled(_ grip: Grip, _ p: CGPoint) -> CGRect? {
    let dx = (p.x - start.x) / picture.width, dy = (p.y - start.y) / picture.height
    let least = CGSize(width: min(1, max(16 / pixels.width, 12 / picture.width)), height: min(1, max(16 / pixels.height, 12 / picture.height)))
    // The last few points before the edge of the picture mean the edge itself.
    func snap(_ v: CGFloat, _ length: CGFloat, _ count: CGFloat) -> CGFloat {
      if v * length < 5 { return 0 }
      if (1 - v) * length < 5 { return 1 }
      return (v * count / 2).rounded() * 2 / count
    }
    func x(_ v: CGFloat) -> CGFloat { snap(v, picture.width, pixels.width) }
    func y(_ v: CGFloat) -> CGFloat { snap(v, picture.height, pixels.height) }
    var x0 = old.minX, x1 = old.maxX, y0 = old.minY, y1 = old.maxY
    switch grip {
    case .inside:
      guard !even else { return nil }
      let left = x(min(max(0, old.minX + dx), 1 - old.width)), top = y(min(max(0, old.minY + dy), 1 - old.height))
      return CGRect(x: min(left, 1 - old.width), y: min(top, 1 - old.height), width: old.width, height: old.height)
    case .new:
      guard !even, abs(p.x - start.x) > 6, abs(p.y - start.y) > 6 else { return nil }
      func place(_ q: CGPoint) -> CGPoint {
        CGPoint(x: x(min(1, max(0, (q.x - picture.minX) / picture.width))), y: y(min(1, max(0, (q.y - picture.minY) / picture.height))))
      }
      let a = place(start), b = place(p)
      (x0, x1, y0, y1) = (min(a.x, b.x), max(a.x, b.x), min(a.y, b.y), max(a.y, b.y))
      if x1 - x0 < least.width { x1 = min(1, x0 + least.width); x0 = x1 - least.width }
      if y1 - y0 < least.height { y1 = min(1, y0 + least.height); y0 = y1 - least.height }
      return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    default: break
    }
    if [.left, .topLeft, .bottomLeft].contains(grip) {
      x0 = min(x(max(0, old.minX + dx)), even ? (1 - least.width) / 2 : x1 - least.width)
      if even { x1 = 1 - x0 }
    } else if [.right, .topRight, .bottomRight].contains(grip) {
      x1 = max(x(min(1, old.maxX + dx)), even ? (1 + least.width) / 2 : x0 + least.width)
      if even { x0 = 1 - x1 }
    }
    if [.top, .topLeft, .topRight].contains(grip) {
      y0 = min(y(max(0, old.minY + dy)), even ? (1 - least.height) / 2 : y1 - least.height)
      if even { y1 = 1 - y0 }
    } else if [.bottom, .bottomLeft, .bottomRight].contains(grip) {
      y1 = max(y(min(1, old.maxY + dy)), even ? (1 + least.height) / 2 : y0 + least.height)
      if even { y0 = 1 - y1 }
    }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
  }

  // MARK: Drawing

  /// From the violet to the turquoise of the logo.
  private func colour(_ x: CGFloat) -> NSColor {
    let t = max(0, min(1, picture.width > 0 ? (x - picture.minX) / picture.width : 0))
    func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * t) / 255 }
    return NSColor(srgbRed: mix(0xA9, 0x4F), green: mix(0x8B, 0xD5), blue: mix(0xFF, 0xF3), alpha: 1)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard picture.width > 1, picture.height > 1 else { return }
    let b = box
    let dark = NSBezierPath(rect: picture)
    dark.append(NSBezierPath(rect: b))
    dark.windingRule = .evenOdd
    NSColor(white: 0, alpha: 0.62).setFill()
    dark.fill()
    if grip != nil, grip != .new, b.width > 60, b.height > 60 {
      NSColor(white: 1, alpha: 0.32).setFill()
      for i in 1...2 {
        NSRect(x: b.minX + b.width * CGFloat(i) / 3, y: b.minY, width: 1, height: b.height).fill()
        NSRect(x: b.minX, y: b.minY + b.height * CGFloat(i) / 3, width: b.width, height: 1).fill()
      }
    }
    // The line lies inside, so that it is also seen at the edge of the window.
    let line = NSBezierPath(rect: b.insetBy(dx: 1, dy: 1))
    line.lineWidth = 3
    NSColor(white: 0, alpha: 0.45).setStroke()
    line.stroke()
    line.lineWidth = 1.5
    NSColor(white: 1, alpha: 0.95).setStroke()
    line.stroke()
    let long = min(22, max(6, min(b.width, b.height) / 4)), thick: CGFloat = 5
    func mark(_ r: CGRect) {
      let path = NSBezierPath(roundedRect: r, xRadius: thick / 2, yRadius: thick / 2)
      colour(r.midX).setFill()
      path.fill()
      NSColor(white: 0, alpha: 0.35).setStroke()
      path.lineWidth = 0.75
      path.stroke()
    }
    for x in [b.minX, b.maxX - thick] { for y in [b.minY, b.maxY - long] { mark(CGRect(x: x, y: y, width: thick, height: long)) } }
    for x in [b.minX, b.maxX - long] { for y in [b.minY, b.maxY - thick] { mark(CGRect(x: x, y: y, width: long, height: thick)) } }
    if b.height > long * 4 { for x in [b.minX, b.maxX - thick] { mark(CGRect(x: x, y: b.midY - long * 0.7, width: thick, height: long * 1.4)) } }
    if b.width > long * 4 { for y in [b.minY, b.maxY - thick] { mark(CGRect(x: b.midX - long * 0.7, y: y, width: long * 1.4, height: thick)) } }
    guard b.width > 110, b.height > 56 else { return }
    let text = "\(Int((part.width * pixels.width).rounded())) × \(Int((part.height * pixels.height).rounded()))"
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 18
    let pill = CGRect(x: b.midX - width / 2, y: b.minY + 12, width: width, height: 22)
    NSColor(pro: 0x080C26, 0.72).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 11, yRadius: 11).fill()
    ProGlass.text(text, pill, font, .white, .center)
  }
}

/// A small field for whole numbers. The arrow keys count up and down.
final class ProNumber: NSTextField, NSTextFieldDelegate {
  var changed: ((Int) -> Void)?
  var value: Int {
    get { max(0, Int(stringValue.filter { $0.isNumber }) ?? 0) }
    set { if currentEditor() == nil || value != newValue { stringValue = String(newValue) } }
  }

  convenience init(_ hint: String) {
    self.init(string: "0")
    toolTip = hint
    font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    alignment = .center
    isBezeled = false
    isBordered = false
    focusRingType = .none
    textColor = .white
    backgroundColor = NSColor(white: 1, alpha: 0.14)
    drawsBackground = true
    wantsLayer = true
    layer?.cornerRadius = 6
    delegate = self
    translatesAutoresizingMaskIntoConstraints = false
    widthAnchor.constraint(equalToConstant: 52).isActive = true
    heightAnchor.constraint(equalToConstant: 22).isActive = true
  }

  func controlTextDidEndEditing(_ note: Notification) { let v = value; stringValue = String(v); changed?(v) }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    let step = NSEvent.modifierFlags.contains(.shift) ? 10 : 2
    switch command {
    case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveUpAndModifySelection(_:)): set(value + step)
    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)): set(max(0, value - step))
    case #selector(NSResponder.insertNewline(_:)):
      changed?(value)
      window?.makeFirstResponder(nil)
    default: return false
    }
    return true
  }

  private func set(_ v: Int) {
    stringValue = String(v)
    changed?(v)
  }
}

/// Left, right, top and bottom in pixels.
final class ProEdgeFields {
  let left = ProNumber("Links weg"), right = ProNumber("Rechts weg"), top = ProNumber("Oben weg"), bottom = ProNumber("Unten weg")
  /// The new edges and which of them was typed.
  var changed: ((ProEdges) -> Void)?
  /// Typing one side changes the opposite side too.
  var even = false
  var edges: ProEdges {
    get { ProEdges(left: left.value, right: right.value, top: top.value, bottom: bottom.value) }
    set { (left.value, right.value, top.value, bottom.value) = (newValue.left, newValue.right, newValue.top, newValue.bottom) }
  }

  init() {
    for (field, other) in [(left, right), (right, left), (top, bottom), (bottom, top)] {
      field.changed = { [weak self, weak other] v in
        guard let self = self else { return }
        if self.even { other?.stringValue = String(v) }
        self.changed?(self.edges)
      }
    }
  }

  var views: [NSView] {
    [("Links", left), ("Rechts", right), ("Oben", top), ("Unten", bottom)].map { ProLook.row([ProLook.label($0.0, 12, dim: true), $0.1], spacing: 5) }
  }
}

// MARK: - Cutting in the player

private final class ProCropPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

/// The plate below the window, dark like our other tools.
private final class ProPlate: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18, yRadius: 18)
    ProGlass.gradient([(NSColor(pro: 0x141A3C), 0), (NSColor(pro: 0x080C26), 0.6), (NSColor(pro: 0x0B1748), 1)], shape, 90)
    NSColor(pro: 0x6F8DF0, 0.7).setStroke()
    shape.stroke()
  }
}

/// The frame over the running video. It works on what is seen and only at the end turns that into pixels of the file.
final class ProCropper: NSObject {
  private weak var host: MainWindowController?
  private let player: PlayerCore, window: NSWindow
  private var picture: ProSource
  private let frame = ProCropFrame(), fields = ProEdgeFields()
  private var panel: ProCropPanel?
  private var keys: Any?, notes = [NSObjectProtocol]()
  private var old: ProCut?, oldName = "None", url: URL?
  /// The window before anything happened, and before it was made larger for this work.
  private var first = NSRect.zero, home = NSRect.zero
  private var playing = false, fixed = false, movable = false, inFull = false, opened = false, over = false
  private var view = [(String, Double)]()
  /// Runs once, when the picture belongs to the player again.
  var done: (() -> Void)?

  private static let size = NSSize(width: 640, height: 82), room: CGFloat = 120
  private static let shapes: [(String, Double)] = [("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("1:1", 1), ("9:16", 9.0 / 16), ("21:9", 21.0 / 9)]

  init?(_ host: MainWindowController) {
    guard let window = host.window, let picture = host.player.proPicture else { return nil }
    self.host = host
    self.window = window
    self.picture = picture
    player = host.player
    super.init()
  }

  func begin() {
    old = player.proCutNow
    oldName = player.info.unsureCrop
    url = player.info.currentURL
    playing = player.info.state == .playing
    first = window.frame
    player.pause()
    for name in ["video-zoom", "video-pan-x", "video-pan-y", "panscan"] {
      let value = player.mpv.getDouble(name)
      if value != 0 { view.append((name, value)); player.mpv.setDouble(name, 0) }
    }
    guard old != nil else { open(); return }
    // The frame needs the whole picture. The window follows a moment later.
    player.proCrop(nil)
    wait(0)
  }

  private func wait(_ round: Int) {
    ProMain.later(0.05) { [weak self] in
      guard let self = self, !self.over else { return }
      guard self.player.info.state.loaded, self.player.info.currentURL == self.url else { self.leave(); return }
      let size = self.player.videoSizeForDisplay, whole = self.picture.seen
      if round > 30 || (abs(CGFloat(size.0) - whole.width) < 3 && abs(CGFloat(size.1) - whole.height) < 3 && round > 1) { self.open() } else { self.wait(round + 1) }
    }
  }

  private var full: Bool { host?.fsState.isFullscreen ?? false }

  private func open() {
    guard !over, !opened, let content = window.contentView else { return }
    opened = true
    home = window.frame
    if !full {
      // The frame has to be pulled at the edge of the picture, not the window.
      fixed = window.styleMask.contains(.resizable)
      movable = window.isMovable
      window.styleMask.remove(.resizable)
      window.isMovable = false
      titleBar?.isHidden = true
      grow()
    } else {
      // The plate with the numbers gets its own room below the picture.
      inFull = true
      host?.proReserve(Self.room)
    }
    frame.pixels = picture.seen
    frame.frame = content.bounds
    frame.autoresizingMask = [.width, .height]
    content.addSubview(frame, positioned: .above, relativeTo: nil)
    frame.part = old.map(picture.part) ?? ProSource.whole
    frame.changed = { [weak self] _ in self?.numbers() }
    fields.changed = { [weak self] edges in
      guard let self = self else { return }
      self.frame.part = edges.part(self.picture.seen)
      self.numbers()
    }
    place()
    build()
    numbers()
    let center = NotificationCenter.default
    for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
      notes.append(center.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in self?.place() })
    }
    notes.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in self?.leave() })
    notes.append(center.addObserver(forName: .iinaFileLoaded, object: player, queue: .main) { [weak self] _ in self?.leave() })
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.key(event) ?? event }
  }

  private var titleBar: NSView? { window.standardWindowButton(.closeButton)?.superview?.superview }

  /// In a very small window nobody can hit an edge, and below the window there has to be room for the numbers.
  private func grow() {
    guard let area = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
    let f = window.frame, below = Self.size.height + 14, room = NSSize(width: area.width, height: area.height - below)
    let want = max(1, min(640 / max(1, min(f.width, f.height * 16 / 9)), 3)), scale = min(want, room.width / f.width, room.height / f.height)
    let size = NSSize(width: f.width * scale, height: f.height * scale)
    var next = NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height)
    next.origin.x = max(area.minX, min(next.minX, area.maxX - size.width))
    next.origin.y = max(area.minY + below, min(next.minY, area.maxY - size.height))
    if !next.isClose(f) { window.setFrame(next, display: true, animate: true) }
  }

  private func place() {
    guard let host = host, opened else { return }
    var all = frame.convert(host.videoView.bounds, from: host.videoView)
    let seen = picture.seen
    if inFull { all.size.height -= Self.room }
    let scale = min(all.width / seen.width, all.height / seen.height), size = CGSize(width: seen.width * scale, height: seen.height * scale)
    // Less than two points only come from rounding the window.
    frame.picture = abs(size.width - all.width) < 2 && abs(size.height - all.height) < 2 ? all :
      CGRect(x: all.midX - size.width / 2, y: all.midY - size.height / 2, width: size.width, height: size.height)
    guard let panel = panel else { return }
    let f = window.frame, area = (window.screen ?? NSScreen.main)?.visibleFrame ?? f, s = Self.size
    let x = max(area.minX + 4, min(f.midX - s.width / 2, area.maxX - s.width - 4))
    let below = f.minY - s.height - 8
    panel.setFrameOrigin(NSPoint(x: x, y: inFull ? f.minY + (Self.room - s.height) / 2 : max(area.minY + 4, below)))
  }

  private func build() {
    let p = ProCropPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.isReleasedWhenClosed = false
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = true
    p.isMovableByWindowBackground = true
    p.isExcludedFromWindowsMenu = true
    p.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
    p.appearance = NSAppearance(named: .darkAqua)
    p.level = window.level
    let plate = ProPlate(frame: NSRect(origin: .zero, size: Self.size)), stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    plate.addSubview(stack)
    NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -12),
                                 stack.centerYAnchor.constraint(equalTo: plate.centerYAnchor)])
    ProLook.add(stack, ProLook.row(fields.views + [ProLook.space()], spacing: 14))
    var row: [NSView] = Self.shapes.enumerated().map { index, shape in
      let b = ProButton(shape.0, self, #selector(pick(_:)))
      b.tag = index
      return b
    }
    row.append(ProButton("Alles", self, #selector(reset)))
    ProLook.add(stack, ProLook.row(row + [ProLook.space(), ProButton("Abbrechen", self, #selector(cancel)), ProButton("Fertig", strong: true, self, #selector(finish))], spacing: 6))
    p.contentView = plate
    panel = p
    place()
    window.addChildWindow(p, ordered: .above)
    guard inFull else { return }
    // The Dock can come up at the same place. In the older kind of full screen other apps can lie in front, then the plate goes with its own app.
    p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    p.hidesOnDeactivate = !window.styleMask.contains(.fullScreen)
  }

  private func numbers() { fields.edges = ProEdges(frame.part, picture.seen) }

  @objc private func pick(_ button: NSButton) {
    frame.part = picture.middle(Self.shapes[button.tag].1)
    numbers()
  }

  @objc private func reset() {
    frame.part = ProSource.whole
    numbers()
  }

  private func key(_ event: NSEvent) -> NSEvent? {
    guard event.window === window || event.window === panel, !event.modifierFlags.contains(.command) else { return event }
    let typing = panel?.firstResponder is NSText && event.window === panel
    switch event.keyCode {
    case 53: cancel(); return nil
    case 36, 76: if typing { return event }; finish(); return nil
    // Space and the arrows show another moment of the film. Everything else could open the next file.
    case 49, 123, 124:
      if typing || event.window === window { return event }
      window.makeKey()
      window.keyDown(with: event)
      return nil
    default: return typing ? event : nil
    }
  }

  @objc private func finish() {
    panel?.makeFirstResponder(nil)
    let cut = picture.cut(frame.part)
    close(picture.isWhole(cut) ? nil : cut, nil)
  }

  @objc func cancel() { close(old, oldName) }

  private func close(_ cut: ProCut?, _ name: String?) {
    guard !over else { return }
    leave()
    guard let host = host, player.info.state.loaded, player.info.currentURL == url else { return }
    if let cut = cut {
      let same = cut == old, target = same ? first : home, window = self.window, seen = picture.seen, part = picture.part(cut)
      if !full { (host.proHome, host.proExact) = (target, same) }
      player.proCrop(cut, name)
      if !same { player.sendOSD(.crop("\(Int((part.width * seen.width).rounded())) × \(Int((part.height * seen.height).rounded()))")) }
      // If nothing came back from the player, the window still has to go home.
      ProMain.later(0.9) { [weak host] in
        guard let host = host, host.proHome != nil else { return }
        host.proHome = nil
        window.setFrame(target, display: true, animate: true)
      }
    } else if opened, !full, !window.frame.isClose(home) { window.setFrame(home, display: true, animate: true) }
    if playing { player.resume() }
  }

  /// Takes everything away again, also when another file or the end of the window comes first.
  private func leave() {
    guard !over else { return }
    over = true
    if let k = keys { NSEvent.removeMonitor(k) }
    keys = nil
    notes.forEach { NotificationCenter.default.removeObserver($0) }
    notes = []
    frame.removeFromSuperview()
    if let p = panel { window.removeChildWindow(p); p.orderOut(nil) }
    panel = nil
    if inFull { host?.proReserve(0) } else if opened {
      titleBar?.isHidden = false
      if fixed { window.styleMask.insert(.resizable) }
      if movable { window.isMovable = true }
    }
    if player.info.state.active { for (name, value) in view { player.mpv.setDouble(name, value) } }
    NSCursor.arrow.set()
    window.makeFirstResponder(window)
    let after = done
    done = nil
    after?()
  }
}

// MARK: - Films that macOS can't open by itself

extension ProCopy {
  private final class Listener {
    let ask: (Double) -> Bool
    init(_ ask: @escaping (Double) -> Bool) { self.ask = ask }
  }

  static func install() {
    maker = { source, target, sound, progress in
      let listener = Listener(progress)
      let code = withExtendedLifetime(listener) {
        pro_remux(source.path, target?.path, Int32(sound), { context, value in
          context.map { Unmanaged<Listener>.fromOpaque($0).takeUnretainedValue().ask(value) } == false ? 1 : 0
        }, Unmanaged.passUnretained(listener).toOpaque())
      }
      switch code {
      case 0: return .good
      case 1: return .picture
      case 2: return .stopped
      default: return .failed("Fehler \(code)")
      }
    }
  }
}

/// Repacking with a progress window.
private final class ProOpening: ProTask {
  private(set) var copy: ProCopy?
  private let source: URL, sound: Int, lock = NSLock()
  private var stopped = false

  init(_ source: URL, sound: Int) {
    self.source = source
    self.sound = sound
  }

  private var goes: Bool {
    lock.lock()
    defer { lock.unlock() }
    return !stopped
  }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let result = Result { try ProCopy(source, sound: sound) { value in
        DispatchQueue.main.async { progress(value) }
        return self.goes
      } }
      DispatchQueue.main.async {
        self.copy = try? result.get()
        done(result.map { $0.url })
      }
    }
  }

  func cancel() {
    lock.lock()
    stopped = true
    lock.unlock()
  }
}

// MARK: - A film in several layers

/// Plays a film into any number of layers. All of them show the same picture, upright and with square pixels.
final class ProLive {
  let player: AVPlayer
  let length: Double
  /// Size of the upright picture.
  let size: CGSize
  var layers = [CALayer]() { didSet { layers.forEach { $0.contents = kept.last.flatMap(Self.surface) } } }
  /// Only this part is played again and again.
  var range: (Double, Double)?
  private let output: AVPlayerItemVideoOutput
  private var timer: Timer?, watch: NSKeyValueObservation?
  private var kept = [CVPixelBuffer]()
  private var target: Double?, seeking = false

  init(_ asset: AVURLAsset, _ track: AVAssetTrack, _ sound: CMPersistentTrackID?) {
    size = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
    length = asset.duration.seconds
    output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                             kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
    let item = AVPlayerItem(asset: asset)
    let stored = track.formatDescriptions.first.map { CMVideoFormatDescriptionGetDimensions($0 as! CMFormatDescription) }
    let square = stored.map { CGFloat($0.width) == track.naturalSize.width && CGFloat($0.height) == track.naturalSize.height } ?? true
    if track.preferredTransform != .identity || !square || track.hasMediaCharacteristic(.containsHDRVideo) {
      let upright = AVMutableVideoComposition(propertiesOf: asset)
      upright.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
      upright.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
      upright.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
      item.videoComposition = upright
    }
    item.add(output)
    player = AVPlayer(playerItem: item)
    player.actionAtItemEnd = .pause
    watch = item.observe(\.status) { item, _ in
      for tone in item.tracks where tone.assetTrack?.mediaType == .audio { tone.isEnabled = tone.assetTrack?.trackID == sound }
    }
    let next = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(next, forMode: .common)
    timer = next
  }

  deinit { timer?.invalidate() }

  func stop() {
    timer?.invalidate()
    timer = nil
    watch = nil
    player.pause()
    player.replaceCurrentItem(with: nil)
  }

  private static func surface(_ buffer: CVPixelBuffer) -> Any? { CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() }

  private func tick() {
    if playing, let (a, b) = range, b > a, time >= b - 0.01 { seek(a) }
    let now = output.itemTime(forHostTime: CACurrentMediaTime())
    guard output.hasNewPixelBuffer(forItemTime: now), let buffer = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) else { return }
    // The last pictures are held, otherwise the system would paint into one that is still seen.
    kept = Array((kept + [buffer]).suffix(3))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layers.forEach { $0.contents = Self.surface(buffer) }
    CATransaction.commit()
  }

  var playing: Bool { player.rate != 0 }
  var time: Double { target ?? max(0, min(length, player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0)) }

  func toggle() {
    if playing { player.pause(); return }
    let (a, b) = range ?? (0, length)
    if time < a - 0.01 || time >= b - 0.05 { seek(a) }
    player.play()
  }

  /// One jump after another, always to the newest place.
  func seek(_ t: Double) {
    target = max(0, min(length - 0.01, t))
    guard !seeking else { return }
    seeking = true
    let goal = target ?? 0
    player.seek(to: ProMovie.time(goal), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.seeking = false
        if let t = self.target, abs(t - goal) > 0.0005 { self.seek(t) } else { self.target = nil }
      }
    }
  }

  func step(_ frames: Int) {
    player.pause()
    let rate = player.currentItem?.asset.tracks(withMediaType: .video).first?.nominalFrameRate ?? 25
    seek(time + Double(frames) / Double(rate > 1 ? rate : 25))
  }
}

/// The whole picture of the film with the frame on it.
private final class ProStage: NSView {
  let film = CALayer(), frameView = ProCropFrame()
  var size = CGSize(width: 16, height: 9) { didSet { needsLayout = true } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = CGColor(gray: 0, alpha: 0.55)
    layer?.cornerRadius = 10
    layer?.masksToBounds = true
    film.contentsGravity = .resize
    layer?.addSublayer(film)
    frameView.autoresizingMask = [.width, .height]
    addSubview(frameView)
    setContentHuggingPriority(.init(1), for: .horizontal)
    setContentHuggingPriority(.init(1), for: .vertical)
  }
  required init?(coder: NSCoder) { return nil }

  override func layout() {
    super.layout()
    let scale = min(bounds.width / max(1, size.width), bounds.height / max(1, size.height)), w = size.width * scale, h = size.height * scale
    let place = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    film.frame = place
    CATransaction.commit()
    frameView.frame = bounds
    frameView.picture = CGRect(x: place.minX, y: bounds.height - place.maxY, width: w, height: h)
  }
}

/// The film as it arrives on the tube: always 4:3, with the edge that many televisions hide.
private final class ProTubeView: NSView {
  let film = CALayer()
  private let safe = CAShapeLayer()
  var part = ProSource.whole { didSet { show() } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor(pro: 0x3B3B3F).cgColor
    layer?.cornerRadius = 24
    film.contentsGravity = .resize
    film.backgroundColor = CGColor(gray: 0, alpha: 1)
    film.cornerRadius = 14
    film.masksToBounds = true
    layer?.addSublayer(film)
    safe.fillColor = nil
    safe.strokeColor = CGColor(gray: 1, alpha: 0.85)
    safe.lineWidth = 1
    safe.lineDashPattern = [5, 4]
    layer?.addSublayer(safe)
    translatesAutoresizingMaskIntoConstraints = false
    heightAnchor.constraint(equalTo: widthAnchor, multiplier: 0.75, constant: 12).isActive = true
  }
  required init?(coder: NSCoder) { return nil }

  override func layout() {
    super.layout()
    let w = bounds.width - 24, h = w * 3 / 4, place = CGRect(x: 12, y: bounds.height - 12 - h, width: w, height: h)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    film.frame = place
    safe.path = CGPath(rect: place.insetBy(dx: w * 0.04, dy: h * 0.04), transform: nil)
    CATransaction.commit()
    show()
  }

  private func show() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    // Layers count from the lower left corner.
    film.contentsRect = CGRect(x: part.minX, y: 1 - part.maxY, width: part.width, height: part.height)
    CATransaction.commit()
  }
}

// MARK: - Crop & Cut

/// A part of the picture and of the time as a new movie, or 4:3 for tube televisions.
final class ProCutter: NSObject, NSWindowDelegate {
  private static var open = [ProCutter]()
  private static let modeKey = "ProCutMode", formatKey = "ProTubeFormat"
  /// The one sound that was heard in the player. Films may have several languages.
  private let url: URL, asset: AVURLAsset, track: AVAssetTrack, sound: AVAssetTrack?, copy: ProCopy?, live: ProLive, size: CGSize
  private var window: ProToolWindow!
  private let stage = ProStage(frame: .zero), tube = ProTubeView(frame: .zero), bar = ProBarView(images: false), fields = ProEdgeFields()
  private let mode = NSSegmentedControl(labels: ["Frei zuschneiden", "4:3 für Röhre"], trackingMode: .selectOne, target: nil, action: nil)
  private let format = NSSegmentedControl(labels: ProTube.allCases.map { $0.title }, trackingMode: .selectOne, target: nil, action: nil)
  private let keep = NSSegmentedControl(labels: ["Auswahl behalten", "Auswahl entfernen"], trackingMode: .selectOne, target: nil, action: nil)
  private let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
  private let side = ProLook.label("", 13, bold: true), stretch = ProLook.label("", 13, bold: true), rest = ProLook.label("", 13), values = ProLook.label("", 12)
  private let status = ProLook.label("", 12, dim: true)
  private let same = NSButton(checkboxWithTitle: "beide Seiten gleich", target: nil, action: nil)
  private var right: NSView!, tubeRow: NSView!, valueRow: NSView!
  private var a = 0.0, b = 0.0, timer: Timer?, keys: Any?

  /// Films from other containers are repacked first. The picture is not encoded for that.
  static func show(_ url: URL, player: PlayerCore) {
    player.pause()
    let a = player.abLoopA, b = player.abLoopB, now = player.mpv.getDouble(MPVProperty.timePos)
    if begin(url, url, nil, player.engine.soundTrack, a, b, now) { return }
    let film = ProOpening(url, sound: player.mpv.real("current-tracks/audio/ff-index").flatMap { Int($0) } ?? -1)
    ProProgress.run("Video wird vorbereitet", film, quiet: true) { file in
      guard let file = file else { return }
      if !begin(url, file, film.copy, nil, a, b, now) { ProMedia.notify("„\(url.lastPathComponent)“ lässt sich mit macOS nicht zuschneiden.") }
    }
  }

  private static func begin(_ url: URL, _ file: URL, _ copy: ProCopy?, _ sound: CMPersistentTrackID?, _ a: Double, _ b: Double, _ now: Double) -> Bool {
    let asset = AVURLAsset(url: file)
    guard let track = asset.tracks(withMediaType: .video).first, track.isDecodable, asset.duration.seconds.isFinite, asset.duration.seconds > 0, asset.isExportable else { return false }
    let tones = asset.tracks(withMediaType: .audio)
    let cutter = ProCutter(url, asset, track, tones.first { $0.trackID == sound } ?? tones.first { $0.isEnabled } ?? tones.first, copy)
    open.append(cutter)
    cutter.show(a, b, now)
    return true
  }

  private init(_ url: URL, _ asset: AVURLAsset, _ track: AVAssetTrack, _ sound: AVAssetTrack?, _ copy: ProCopy?) {
    self.url = url
    self.asset = asset
    self.track = track
    self.sound = sound
    self.copy = copy
    live = ProLive(asset, track, sound?.trackID)
    size = live.size
    super.init()
  }

  private var isTube: Bool { mode.selectedSegment == 1 }
  private var kind: ProTube { ProTube(rawValue: format.selectedSegment) ?? .pal }
  private var edges: ProEdges { ProEdges(stage.frameView.part, size) }

  private func show(_ start: Double, _ end: Double, _ now: Double) {
    let d = UserDefaults.standard
    window = ProLook.window(NSSize(width: 1020, height: 700), "Crop & Cut · " + url.lastPathComponent, delegate: self, min: NSSize(width: 860, height: 560))
    window.isMovableByWindowBackground = false
    let stack = ProLook.fill(window)
    mode.selectedSegment = d.integer(forKey: Self.modeKey) == 1 ? 1 : 0
    format.selectedSegment = d.integer(forKey: Self.formatKey) == 1 ? 1 : 0
    keep.selectedSegment = 0
    for control in [mode, format, keep, slider, same] as [NSControl] { control.target = self }
    mode.action = #selector(modeChanged)
    format.action = #selector(formatChanged)
    keep.action = #selector(refresh)
    slider.action = #selector(slid)
    slider.isContinuous = true
    same.action = #selector(evenChanged)
    same.state = .on
    ProLook.add(stack, ProLook.row([mode, ProLook.space(), ProLook.label("Leertaste: abspielen · Pfeile: ein Bild weiter", 12, dim: true)]), gap: 10)

    let note = ProLook.label("Außerhalb der Linie ist oft nichts zu sehen", 11, dim: true)
    note.alignment = .center
    let info = NSStackView(views: [ProLook.label("So kommt es auf dem Fernseher an", 12, dim: true), tube, note, pair("Gestreckt", stretch), pair("Es bleiben", rest)])
    info.orientation = .vertical
    info.alignment = .leading
    info.spacing = 8
    for v in info.arrangedSubviews { v.widthAnchor.constraint(equalTo: info.widthAnchor).isActive = true }
    info.widthAnchor.constraint(equalToConstant: 306).isActive = true
    info.setHuggingPriority(.required, for: .vertical)
    right = info
    let middle = ProLook.row([stage, info], spacing: 16)
    middle.alignment = .top
    stage.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true
    middle.setContentHuggingPriority(.init(1), for: .vertical)
    ProLook.add(stack, middle, gap: 10)

    bar.translatesAutoresizingMaskIntoConstraints = false
    bar.heightAnchor.constraint(equalToConstant: ProBarView.height).isActive = true
    ProLook.add(stack, bar, gap: 12)
    let marks = [ProButton("A hier", self, #selector(setA)), ProButton("B hier", self, #selector(setB)), ProButton("A/B weg", self, #selector(clearMarks))]
    ProLook.add(stack, ProLook.row(marks + [keep, ProLook.space(), status], spacing: 8), gap: 12)
    ProLook.add(stack, ProLook.row(fields.views + [same, ProLook.space(), ProButton("Zurücksetzen", self, #selector(reset))], spacing: 12), gap: 12)
    let quick = [ProButton("Kompromiss", self, #selector(compromise)), ProButton("Echtes 4:3", self, #selector(exact))]
    side.widthAnchor.constraint(equalToConstant: 58).isActive = true
    tubeRow = ProLook.row([ProLook.label("Rand weg", 13, dim: true), slider, side] + quick + [format], spacing: 10)
    ProLook.add(stack, tubeRow, gap: 12)
    valueRow = ProLook.row([ProLook.label("Werte für HandBrake", 12, dim: true), values, ProButton("Kopieren", self, #selector(copyValues)), ProLook.space()], spacing: 10)
    ProLook.add(stack, valueRow, gap: 14)
    ProLook.add(stack, ProLook.row([ProLook.space(), ProButton("Schließen", self, #selector(closeWindow)), ProButton("Speichern", strong: true, self, #selector(save))]))

    stage.size = size
    stage.frameView.pixels = size
    stage.frameView.changed = { [weak self] _ in self?.refresh() }
    fields.changed = { [weak self] edges in
      guard let self = self else { return }
      self.stage.frameView.part = edges.part(self.size)
      self.refresh()
    }
    live.layers = [stage.film, tube.film]
    let marked = start.isFinite && end.isFinite && start >= 0 && end > 0 && start != end && max(start, end) <= live.length + 0.05
    if marked { (a, b) = (max(0.001, min(start, end)), min(live.length, max(start, end))) }
    wire()
    modeChanged()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(stage.frameView)
    live.seek(marked ? a : now.isFinite && now > 0 ? now : 0)
  }

  private func pair(_ name: String, _ value: NSTextField) -> NSView { ProLook.row([ProLook.label(name, 13, dim: true), ProLook.space(), value]) }

  /// The bar works here as it does below a video. Its outer buttons go one picture back and forth.
  private func wire() {
    bar.act = { [weak self] part in
      guard let self = self else { return }
      switch part {
      case .previous: self.live.step(-1)
      case .next: self.live.step(1)
      case .play: self.live.toggle()
      case .speaker: self.live.player.isMuted.toggle()
      default: break
      }
    }
    bar.volume = { [weak self] v in self?.live.player.volume = Float(v); if v > 0 { self?.live.player.isMuted = false } }
    bar.seek = { [weak self] t, _ in self?.live.seek(t) }
    bar.loop = { [weak self] a, b in
      self?.a = a
      self?.b = b
      self?.refresh()
    }
    let next = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(next, forMode: .common)
    timer = next
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self, event.window === self.window, !(self.window.firstResponder is NSText), !event.modifierFlags.contains(.command) else { return event }
      switch event.keyCode {
      case 49: self.live.toggle()
      case 123: self.live.step(-1)
      case 124: self.live.step(1)
      default: return event
      }
      return nil
    }
  }

  private func tick() {
    var s = bar.state
    s.playing = live.playing
    s.volume = Double(live.player.volume)
    s.muted = live.player.isMuted
    s.silent = sound == nil
    s.length = live.length
    s.position = live.time
    if bar.dragged != .pointA, bar.dragged != .pointB { (s.a, s.b) = (a, b) }
    bar.state = s
  }

  func windowWillClose(_ notification: Notification) {
    timer?.invalidate()
    if let k = keys { NSEvent.removeMonitor(k) }
    keys = nil
    live.stop()
    Self.open.removeAll { $0 === self }
  }

  // MARK: Choices

  @objc private func modeChanged() {
    UserDefaults.standard.set(mode.selectedSegment, forKey: Self.modeKey)
    for v in [right, tubeRow, valueRow] { v?.isHidden = !isTube }
    same.isHidden = !isTube
    evenChanged()
    reset()
    window.contentView?.needsLayout = true
  }

  @objc private func formatChanged() {
    UserDefaults.standard.set(format.selectedSegment, forKey: Self.formatKey)
    refresh()
  }

  @objc private func evenChanged() {
    let on = isTube && same.state == .on
    stage.frameView.even = on
    fields.even = on
  }

  /// The slider moves the two sides that are too much for a television. What was cut at the other two stays.
  private var wide: Bool { ProTube.wide(size) }
  private var remains: CGSize {
    let e = edges
    return wide ? CGSize(width: size.width, height: size.height - CGFloat(e.top + e.bottom)) : CGSize(width: size.width - CGFloat(e.left + e.right), height: size.height)
  }

  private func use(_ side: Int) {
    var e = edges
    if wide { (e.left, e.right) = (side, side) } else { (e.top, e.bottom) = (side, side) }
    stage.frameView.part = e.part(size)
    refresh()
  }

  @objc private func slid() { use(Int((slider.doubleValue / 2).rounded()) * 2) }
  @objc private func compromise() { use(ProTube.compromise(remains, wide)) }
  @objc private func exact() { use(ProTube.side(remains, stretch: 0, wide)) }
  @objc private func closeWindow() { window.performClose(nil) }
  @objc private func setA() { a = max(0.001, live.time); if b <= a { b = live.length }; refresh() }
  @objc private func setB() { b = max(0.1, live.time); if a <= 0 || a >= b { a = 0.001 }; refresh() }
  @objc private func clearMarks() { (a, b) = (0, 0); keep.selectedSegment = 0; refresh() }

  @objc private func reset() {
    stage.frameView.part = ProSource.whole
    if isTube { compromise() } else { refresh() }
  }

  /// The upright picture and what is left of it.
  private var region: ProCut { ProSource(width: Int(size.width.rounded()), height: Int(size.height.rounded())).cut(stage.frameView.part) }

  private var spans: [ProSpan] {
    let on = a > 0 && b > a
    return [Int32(0), 1].map { pro_span(live.length, on ? a : 0, on ? b : live.length, on && keep.selectedSegment == 1, $0) }
  }

  @objc private func refresh() {
    let e = edges, r = region
    fields.edges = e
    tube.part = stage.frameView.part
    let on = a > 0 && b > a, time = spans.reduce(0.0) { $0 + max(0, $1.end - $1.start) }
    live.range = on && keep.selectedSegment == 0 ? (a, b) : nil
    keep.isEnabled = on
    let clock = time < 60 ? String(format: "%.1f s", time).replacingOccurrences(of: ".", with: ",") : ProGlass.time(time)
    status.stringValue = "Neues Video: " + (isTube ? "\(ProTube.width) × \(kind.lines)" : "\(r.w) × \(r.h)") + ", " + clock
    guard isTube else { return }
    let value = ProTube.stretch(size, e), one = wide ? (e.left + e.right) / 2 : (e.top + e.bottom) / 2
    stretch.stringValue = String(format: "%.1f %%, ", abs(value) * 100).replacingOccurrences(of: ".", with: ",") + ProTube.judge(value) + (value < -0.004 ? " (breiter)" : "")
    stretch.textColor = abs(value) <= 0.062 ? NSColor(pro: 0x7FD18B) : abs(value) <= 0.1 ? NSColor(pro: 0xFFD479) : NSColor(pro: 0xFF8F8F)
    rest.stringValue = "\(r.w) × \(r.h)"
    slider.maxValue = Double(max(2, one, ProTube.side(remains, stretch: 0, wide)))
    slider.integerValue = one
    side.stringValue = "\(one) px"
    values.stringValue = handbrake
  }

  private var handbrake: String {
    let stored = CMVideoFormatDescriptionGetDimensions(track.formatDescriptions[0] as! CMFormatDescription)
    let t = track.preferredTransform, turn = Int((atan2(Double(t.b), Double(t.a)) * 180 / .pi).rounded())
    let shape = Double(track.naturalSize.width / max(1, track.naturalSize.height)) / (Double(stored.width) / Double(max(1, stored.height)))
    let picture = ProSource(width: Int(stored.width), height: Int(stored.height), pixel: shape, turn: turn), c = picture.cut(stage.frameView.part)
    return "links \(c.x), rechts \(picture.width - c.x - c.w), oben \(c.y), unten \(picture.height - c.y - c.h) · \(ProTube.width) × \(kind.lines), Pixel \(kind.pixel.0):\(kind.pixel.1)"
  }

  @objc private func copyValues() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(handbrake, forType: .string)
    ProToast.show("Werte kopiert", over: window, check: true)
  }

  // MARK: The new movie

  @objc private func save() {
    window.makeFirstResponder(stage.frameView)
    live.player.pause()
    do {
      let cut = try ProMedia.intervals(track, sound, spans), name = url.deletingPathExtension().lastPathComponent, folder = try ProProgress.desktop()
      let job: ProTask, title: String
      if isTube {
        job = try ProTubeJob(cut, video: track, edges: edges, format: kind, stem: name + " – 4x3 " + (kind == .pal ? "PAL" : "NTSC"), folder: folder)
        title = "4:3 für Röhre"
      } else {
        job = try ProJob(cut, edit: free(cut), stem: name + " – Schnitt", folder: folder)
        title = "Crop & Cut"
      }
      // The repacked film has to stay until the new one is finished, even if this window is closed before.
      ProProgress.run(title, job) { [copy] _ in withExtendedLifetime(copy) {} }
    } catch { ProMedia.notify(error.localizedDescription) }
  }

  private func free(_ cut: AVMutableComposition) throws -> AVMutableVideoComposition {
    guard let picture = cut.tracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
    let original = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized, region = self.region
    let edit = AVMutableVideoComposition()
    edit.renderSize = CGSize(width: region.w, height: region.h)
    edit.frameDuration = track.minFrameDuration.seconds > 0 && track.minFrameDuration.seconds.isFinite ? track.minFrameDuration : CMTime(value: 1, timescale: 30)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: picture)
    layer.setTransform(track.preferredTransform.concatenating(CGAffineTransform(translationX: -original.minX - CGFloat(region.x), y: -original.minY - CGFloat(region.y))), at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: cut.duration)
    instruction.layerInstructions = [layer]
    edit.instructions = [instruction]
    return edit
  }
}
