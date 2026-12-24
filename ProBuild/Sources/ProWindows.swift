//
//  ProWindows.swift
//  IINA Pro
//
//  Two films next to each other: windows that stick together, and a line that wipes from one film to the other.
//

import AVFoundation
import Cocoa

// MARK: - Magnet-Fenster

/// Bring a film close to another one and it sticks there, as high as its neighbour. After that each may be made larger or smaller on its own.
/// Pull it away and it is free again. The space bar counts for all that stick together.
final class ProMagnet: NSObject {
  static let shared = ProMagnet()
  private static let key = "ProMagnet"
  static var on: Bool {
    get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    set {
      UserDefaults.standard.set(newValue, forKey: key)
      if !newValue { shared.pairs = [] }
      ProToast.show(newValue ? "Magnet-Fenster" : "Magnet-Fenster aus", time: 1.2)
    }
  }

  private enum Side { case left, right, above, below }
  private struct Pair { weak var a: MainWindowController?, b: MainWindowController?; var side: Side }
  /// `a` stands at the given side of `b`.
  private var pairs = [Pair]()
  private var moving: MainWindowController?, timer: Timer?, glow: NSPanel?, quiet = false
  /// How close is close enough, and how far is away.
  private static let near: CGFloat = 26, away: CGFloat = 34

  func install() {
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.didMoveNotification, object: nil, queue: .main) { [weak self] note in self?.moved(note.object as? NSWindow) }
    center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { [weak self] note in self?.resized(note.object as? NSWindow) }
    center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
      guard let self = self, let host = self.host(note.object as? NSWindow) else { return }
      self.pairs.removeAll { $0.a === host || $0.b === host }
    }
  }

  private func host(_ window: NSWindow?) -> MainWindowController? {
    guard let window = window else { return nil }
    return PlayerCore.playerCores.first { $0.mainWindow.isWindowLoaded && $0.mainWindow.window === window }?.mainWindow
  }

  private func free(_ host: MainWindowController) -> Bool {
    guard let w = host.window, w.isVisible, !w.isMiniaturized, w.alphaValue > 0.5 else { return false }
    return !host.fsState.isFullscreen && !host.isInInteractiveMode && !host.proLocked && host.player.info.state.loaded
  }

  private func moved(_ window: NSWindow?) {
    guard Self.on, !quiet, NSEvent.pressedMouseButtons & 1 == 1, let host = host(window), free(host) else { return }
    moving = host
    show(best(host))
    guard timer == nil else { return }
    // The end of a drag is not reported while the system moves the window itself.
    let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      if NSEvent.pressedMouseButtons & 1 == 0 { self.settle() } else if let host = self.moving { self.show(self.best(host)) }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  /// The nearest neighbour, and the side of it where the window is.
  private func best(_ host: MainWindowController) -> (MainWindowController, Side)? {
    guard let f = host.window?.frame else { return nil }
    var found: (MainWindowController, Side)?, least = Self.near
    for player in PlayerCore.playerCores where player.mainWindow !== host && player.mainWindow.isWindowLoaded && free(player.mainWindow) {
      guard let o = player.mainWindow.window?.frame else { continue }
      let tall = min(f.maxY, o.maxY) - max(f.minY, o.minY), wide = min(f.maxX, o.maxX) - max(f.minX, o.minX)
      var ways = [(CGFloat, Side)]()
      if tall > min(f.height, o.height) * 0.3 { ways += [(abs(f.maxX - o.minX), .left), (abs(f.minX - o.maxX), .right)] }
      if wide > min(f.width, o.width) * 0.3 { ways += [(abs(f.minY - o.maxY), .above), (abs(f.maxY - o.minY), .below)] }
      for (gap, side) in ways where gap < least { least = gap; found = (player.mainWindow, side) }
    }
    return found
  }

  private func place(_ size: NSSize, _ o: NSRect, _ side: Side) -> NSRect {
    switch side {
    case .left: return NSRect(x: o.minX - size.width, y: o.minY, width: size.width, height: size.height)
    case .right: return NSRect(x: o.maxX, y: o.minY, width: size.width, height: size.height)
    case .above: return NSRect(x: o.minX, y: o.maxY, width: size.width, height: size.height)
    case .below: return NSRect(x: o.minX, y: o.minY - size.height, width: size.width, height: size.height)
    }
  }

  private func settle() {
    timer?.invalidate()
    timer = nil
    show(nil)
    guard let host = moving, let window = host.window else { return }
    moving = nil
    guard let (other, side) = best(host), let o = other.window?.frame else {
      // Pulled away.
      pairs.removeAll { pair in
        guard pair.a === host || pair.b === host, let a = pair.a?.window?.frame, let b = pair.b?.window?.frame else { return pair.a == nil || pair.b == nil }
        return gap(a, b) > Self.away
      }
      return
    }
    let f = window.frame, old = pairs.firstIndex { $0.a === host && $0.b === other || $0.a === other && $0.b === host }
    var size = f.size
    if old == nil {
      // The first time it takes the measure of its neighbour, later everybody keeps the own size.
      let k = side == .left || side == .right ? o.height / f.height : o.width / f.width
      size = NSSize(width: (f.width * k).rounded(), height: (f.height * k).rounded())
      if side == .left || side == .right { size.height = o.height } else { size.width = o.width }
    }
    if let i = old { pairs[i] = Pair(a: host, b: other, side: side) } else { pairs.append(Pair(a: host, b: other, side: side)) }
    var target = place(size, o, side)
    if old != nil { if side == .left || side == .right { target.origin.y = abs(f.minY - o.minY) < Self.near ? o.minY : f.minY } else { target.origin.x = abs(f.minX - o.minX) < Self.near ? o.minX : f.minX } }
    quietly {
      host.proReferenceSize = target.size
      window.setFrame(target, display: true, animate: true)
    }
  }

  private func quietly(_ work: () -> Void) {
    quiet = true
    work()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.quiet = false }
  }

  private func gap(_ a: NSRect, _ b: NSRect) -> CGFloat { max(max(a.minX, b.minX) - min(a.maxX, b.maxX), max(a.minY, b.minY) - min(a.maxY, b.maxY)) }

  /// One of them got another size, so its neighbour moves up.
  private func resized(_ window: NSWindow?) {
    guard Self.on, let host = host(window), let f = window?.frame else { return }
    for pair in pairs {
      let mine = pair.a === host, other = mine ? pair.b : pair.a
      guard mine || pair.b === host, let neighbour = other, neighbour !== host, free(neighbour), let w = neighbour.window else { continue }
      var n = w.frame
      switch (pair.side, mine) {
      case (.left, true), (.right, false): n.origin.x = f.maxX
      case (.right, true), (.left, false): n.origin.x = f.minX - n.width
      case (.above, true), (.below, false): n.origin.y = f.minY - n.height
      case (.below, true), (.above, false): n.origin.y = f.maxY
      }
      if !n.isClose(w.frame) { quietly { w.setFrame(n, display: true, animate: true) } }
    }
  }

  /// A line of light where the two will meet.
  private func show(_ found: (MainWindowController, Side)?) {
    guard let (other, side) = found, let o = other.window?.frame, let f = moving?.window?.frame else { glow?.orderOut(nil); glow = nil; return }
    let upright = side == .left || side == .right, x = side == .left ? o.minX : side == .right ? o.maxX : o.minX, y = side == .above ? o.maxY : side == .below ? o.minY : max(o.minY, f.minY)
    let r = upright ? NSRect(x: x - 5, y: max(o.minY, f.minY), width: 10, height: max(20, min(o.maxY, f.maxY) - max(o.minY, f.minY)))
      : NSRect(x: max(o.minX, f.minX), y: y - 5, width: max(20, min(o.maxX, f.maxX) - max(o.minX, f.minX)), height: 10)
    let panel: NSPanel
    if let old = glow { panel = old } else {
      panel = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.ignoresMouseEvents = true
      panel.isReleasedWhenClosed = false
      panel.level = .floating
      panel.isExcludedFromWindowsMenu = true
      panel.contentView = ProGlowLine(frame: NSRect(origin: .zero, size: r.size))
      glow = panel
    }
    panel.setFrame(r, display: true)
    panel.orderFrontRegardless()
  }

  // MARK: The space bar

  /// Everybody that sticks to this film, also around corners.
  private func group(_ host: MainWindowController) -> [MainWindowController] {
    var all = [host], i = 0
    while i < all.count {
      for pair in pairs {
        guard let a = pair.a, let b = pair.b else { continue }
        if a === all[i], !all.contains(where: { $0 === b }) { all.append(b) }
        if b === all[i], !all.contains(where: { $0 === a }) { all.append(a) }
      }
      i += 1
    }
    return Array(all.dropFirst())
  }

  private var telling = false

  /// A film was stopped or started by hand.
  func changed(_ player: PlayerCore, paused: Bool) {
    guard Self.on, !telling, !pairs.isEmpty, player.mainWindow.isWindowLoaded, player.mainWindow.window?.isKeyWindow == true, player.info.state.loaded,
          !player.info.justStartedFile, !player.mpv.getFlag(MPVProperty.eofReached) else { return }
    let friends = group(player.mainWindow).filter(free)
    guard !friends.isEmpty else { return }
    telling = true
    for friend in friends { if paused { friend.player.pause() } else { friend.player.resume() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.telling = false }
  }

  /// For the tests.
  var report: String { "\(pairs.filter { $0.a != nil && $0.b != nil }.count) Paare" }
}

private final class ProGlowLine: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let upright = bounds.height > bounds.width, line = upright ? NSRect(x: bounds.midX - 1.5, y: 0, width: 3, height: bounds.height) : NSRect(x: 0, y: bounds.midY - 1.5, width: bounds.width, height: 3)
    for i in 0..<3 {
      let r = line.insetBy(dx: upright ? CGFloat(-i) * 1.6 : 0, dy: upright ? 0 : CGFloat(-i) * 1.6)
      ProGlass.gradient([(NSColor(pro: 0x4FD5F3, i == 0 ? 1 : 0.28), 0), (NSColor(pro: 0xA98BFF, i == 0 ? 1 : 0.28), 1)], NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2), upright ? 90 : 0)
    }
  }
}

// MARK: - Vorher – Nachher

/// The same film twice: left of a glass line as it is, right of it with its effects. They are drawn on top of Apple's own picture, so on the left they are only left out.
final class ProBefore {
  private let player: PlayerCore, pane: ProPane, view: ProWipeView, mask = CALayer()
  private var timer: Timer?

  init(_ p: PlayerCore, _ pane: ProPane, _ content: NSView) {
    (player, self.pane) = (p, pane)
    view = ProWipeView(frame: content.bounds, nil)
    view.autoresizingMask = [.width, .height]
    content.addSubview(view, positioned: .above, relativeTo: p.mainWindow.videoView)
    mask.backgroundColor = CGColor(gray: 0, alpha: 1)
    view.placed = { [weak self] in self?.place() }
    pane.layer.mask = mask
    // The window may change its size, and the picture its place.
    let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.look() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    look()
    place()
  }

  func close() {
    timer?.invalidate()
    timer = nil
    pane.layer.mask = nil
    view.removeFromSuperview()
  }

  private var seen = CGRect.zero
  private func look() {
    let screen = player.mainWindow.videoView.screen
    view.picture = view.convert(screen.picture, from: screen)
    if pane.layer.bounds != seen { place() }
  }

  private func place() {
    let screen = player.mainWindow.videoView.screen, r = view.picture
    guard r.width > 0, let ground = screen.layer else { return }
    seen = pane.layer.bounds
    let right = view.convert(NSRect(x: r.minX + r.width * view.line, y: r.minY - 2, width: r.width * (1 - view.line) + 2, height: r.height + 4), to: screen)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    // The layer may be turned or mirrored, its own coordinates take care of that.
    mask.frame = pane.layer.convert(right, from: ground)
    CATransaction.commit()
  }
}

// MARK: - Wisch-Vergleich

/// The second film lies on top of the first one, left of a glass line. Both run in step.
final class ProWipe: NSObject {
  private static var open = [ProWipe]()
  static func of(_ p: PlayerCore) -> ProWipe? { open.first { $0.player === p } }

  /// What a film can be compared with: its own references, the films in the other windows, or any file.
  static func fill(_ menu: NSMenu, _ p: PlayerCore) {
    guard p.info.state.loaded, let url = p.info.currentURL, url.isFileURL else { return }
    let now = of(p)
    func add(_ name: String, _ work: @escaping () -> Void) {
      ProMagicMenu.add(menu, name.count > 46 ? String(name.prefix(28)) + " … " + String(name.suffix(14)) : name, on: now?.name == name, work)
    }
    if let store = ProPrompts.shared.store, let page = store.find(url) {
      for item in page.items(.used) where item.kind == .video {
        let name = "Referenz " + page.label(item)
        add(name) { do { begin(p, try store.export(item, label: name), name) } catch { ProMedia.notify(error.localizedDescription) } }
      }
    }
    for other in PlayerCore.playerCores where other !== p && other.mainWindow.isWindowLoaded && other.info.state.loaded && other.info.vid != 0 {
      if let file = other.info.currentURL, file.isFileURL, file != url { add(file.lastPathComponent) { begin(p, file, file.lastPathComponent) } }
    }
    if menu.numberOfItems > 0 { menu.addItem(.separator()) }
    ProMagicMenu.add(menu, "Datei wählen …") { choose(p, url) }
    ProMagicMenu.add(menu, "Aus", enabled: now != nil) { of(p)?.close(); p.magic.tell("Wisch-Vergleich aus") }
  }

  private static func choose(_ p: PlayerCore, _ url: URL) {
    let panel = NSOpenPanel()
    panel.message = "Mit welchem Video vergleichen?"
    panel.prompt = "Vergleichen"
    panel.directoryURL = url.deletingLastPathComponent()
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let file = panel.url, p.info.currentURL == url else { return }
    begin(p, file, file.lastPathComponent)
  }

  static func begin(_ p: PlayerCore, _ file: URL, _ name: String) {
    let asset = AVURLAsset(url: file)
    guard let track = asset.tracks(withMediaType: .video).first, track.isDecodable, let content = p.mainWindow.window?.contentView else {
      ProMedia.notify("„\(name)“ lässt sich nicht vergleichen. MP4 und MOV funktionieren.")
      return
    }
    of(p)?.close()
    let new = ProWipe(p, asset, track, content, name)
    open.append(new)
    p.magic.tell("Links: " + name)
  }

  /// The other film, as it is called in the menu.
  let name: String
  private let player: PlayerCore, other: AVPlayer, item: AVPlayerItem, view: ProWipeView, length: Double, url: URL?
  private var timer: Timer?, seeking = false, notes = [NSObjectProtocol]()

  private init(_ p: PlayerCore, _ asset: AVURLAsset, _ track: AVAssetTrack, _ content: NSView, _ name: String) {
    player = p
    self.name = name
    item = AVPlayerItem(asset: asset)
    other = AVPlayer(playerItem: item)
    other.isMuted = true
    other.automaticallyWaitsToMinimizeStalling = false
    other.actionAtItemEnd = .pause
    length = asset.duration.seconds
    url = p.info.currentURL
    view = ProWipeView(frame: content.bounds, other)
    super.init()
    view.autoresizingMask = [.width, .height]
    content.addSubview(view, positioned: .above, relativeTo: p.mainWindow.videoView)
    let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    let center = NotificationCenter.default
    notes = [center.addObserver(forName: .iinaFileLoaded, object: p, queue: .main) { [weak self] _ in if let self = self, self.player.info.currentURL != self.url { self.close() } }]
    if let window = p.mainWindow.window { notes.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in self?.close() }) }
    tick()
  }

  func close() {
    timer?.invalidate()
    timer = nil
    notes.forEach { NotificationCenter.default.removeObserver($0) }
    notes = []
    other.pause()
    other.replaceCurrentItem(with: nil)
    view.removeFromSuperview()
    Self.open.removeAll { $0 === self }
  }

  private func tick() {
    guard player.info.state.loaded else { return }
    let video = player.mainWindow.videoView
    view.picture = player.engine.active ? view.convert(video.screen.picture, from: video.screen) : fitted(video)
    let speed = Float(player.info.playSpeed), now = player.mpv.getDouble(MPVProperty.timePos), goal = max(0, min(now, length - 0.04)), there = item.currentTime().seconds, gap = there - goal
    guard item.status == .readyToPlay, there.isFinite else { return }
    let runs = player.info.state == .playing && now < length - 0.05
    if runs, abs(gap) < 0.15 {
      // Small differences are made up without anybody noticing.
      let rate = speed * Float(1 - max(-0.12, min(0.12, gap * 2.5)))
      if other.rate == 0 || abs(other.rate - rate) > 0.004 { other.rate = rate }
      return
    }
    if !runs, other.rate != 0 { other.pause() }
    guard abs(gap) > (runs ? 0.15 : 0.012), !seeking else { return }
    seeking = true
    let to = goal + (runs ? 0.05 * Double(speed) : 0)
    item.seek(to: CMTime(seconds: to, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.seeking = false
        if self.timer != nil, self.player.info.state == .playing { self.other.rate = speed }
      }
    }
  }

  private func fitted(_ video: NSView) -> CGRect {
    let (w, h) = player.videoSizeForDisplay, b = view.convert(video.bounds, from: video)
    guard w > 0, h > 0 else { return b }
    let s = min(b.width / CGFloat(w), b.height / CGFloat(h)), size = CGSize(width: CGFloat(w) * s, height: CGFloat(h) * s)
    return CGRect(x: b.midX - size.width / 2, y: b.midY - size.height / 2, width: size.width, height: size.height)
  }

  /// For the tests: how far the two are apart.
  var report: String { String(format: "Abstand %.3f s, Linie %.2f", item.currentTime().seconds - player.mpv.getDouble(MPVProperty.timePos), view.line) }
}

private final class ProWipeView: NSView {
  /// The other film. nil: only the line, whoever owns it takes care of both sides.
  private let film: AVPlayerLayer?, mask = CALayer(), knob = ProWipeKnob(frame: NSRect(x: 0, y: 0, width: 44, height: 100))
  /// The line or the picture has moved.
  var placed: (() -> Void)?
  /// Where the picture lies in this view.
  var picture = CGRect.zero { didSet { if picture != oldValue { place() } } }
  /// 0 is the left edge of the picture, 1 the right one.
  private(set) var line: CGFloat = 0.5
  private var area: NSTrackingArea?

  init(frame: NSRect, _ player: AVPlayer?) {
    film = player.map { AVPlayerLayer(player: $0) }
    super.init(frame: frame)
    wantsLayer = true
    if let film = film {
      film.videoGravity = .resizeAspect
      film.backgroundColor = CGColor(gray: 0, alpha: 1)
      mask.backgroundColor = CGColor(gray: 0, alpha: 1)
      film.mask = mask
      layer?.addSublayer(film)
    }
    addSubview(knob)
  }
  required init?(coder: NSCoder) { return nil }

  /// Only the line takes the mouse, everything else goes to the film.
  override func hitTest(_ point: NSPoint) -> NSView? {
    let p = superview.map { convert(point, from: $0) } ?? point
    return abs(p.x - (picture.minX + picture.width * line)) < 16 && picture.insetBy(dx: -20, dy: 0).contains(p) ? self : nil
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    place()
  }

  private func place() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    film?.frame = picture
    mask.frame = CGRect(x: 0, y: 0, width: picture.width * line, height: picture.height)
    CATransaction.commit()
    knob.frame = NSRect(x: picture.minX + picture.width * line - 22, y: picture.minY, width: 44, height: picture.height)
    window?.invalidateCursorRects(for: self)
    placed?()
  }

  override func resetCursorRects() { addCursorRect(NSRect(x: knob.frame.midX - 14, y: picture.minY, width: 28, height: picture.height), cursor: .resizeLeftRight) }

  override func mouseDown(with event: NSEvent) { mouseDragged(with: event) }
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {
    guard picture.width > 0 else { return }
    line = max(0, min(1, (convert(event.locationInWindow, from: nil).x - picture.minX) / picture.width))
    place()
  }
}

/// The glass line with a drop to pull at.
private final class ProWipeKnob: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsDisplay = true }

  override func draw(_ dirtyRect: NSRect) {
    let x = bounds.midX
    for (w, a) in [(CGFloat(7), CGFloat(0.10)), (4, 0.22)] { NSColor(white: 1, alpha: a).setFill(); NSRect(x: x - w / 2, y: 0, width: w, height: bounds.height).fill(using: .sourceOver) }
    ProGlass.gradient([(NSColor(pro: 0xFFFFFF, 0.95), 0), (NSColor(pro: 0xBFE9FF, 0.95), 0.5), (NSColor(pro: 0xFFFFFF, 0.95), 1)], NSBezierPath(rect: NSRect(x: x - 1, y: 0, width: 2, height: bounds.height)), 90)
    let c = NSPoint(x: x, y: bounds.midY), drop = NSBezierPath(ovalIn: NSRect(x: c.x - 18, y: c.y - 18, width: 36, height: 36))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.4)
    shadow.shadowBlurRadius = 7
    shadow.shadowOffset = NSSize(width: 0, height: -2)
    shadow.set()
    NSColor(pro: 0x8FB6E8, 0.55).setFill()
    drop.fill()
    NSGraphicsContext.restoreGraphicsState()
    ProGlass.gradient([(NSColor(pro: 0xFFFFFF, 0.75), 0), (NSColor(pro: 0x9CD8F7, 0.45), 0.55), (NSColor(pro: 0x7E8FE8, 0.6), 1)], drop, -90)
    drop.lineWidth = 1.2
    NSColor(white: 1, alpha: 0.9).setStroke()
    drop.stroke()
    let shine = NSBezierPath(ovalIn: NSRect(x: c.x - 10, y: c.y + 5, width: 20, height: 8))
    ProGlass.gradient([(NSColor(white: 1, alpha: 0.1), 0), (NSColor(white: 1, alpha: 0.9), 1)], shine, 90)
    NSColor(pro: 0x14204A, 0.85).setStroke()
    for side in [CGFloat(-1), 1] {
      let arrow = NSBezierPath()
      arrow.move(to: NSPoint(x: c.x + side * 5, y: c.y + 5))
      arrow.line(to: NSPoint(x: c.x + side * 10, y: c.y))
      arrow.line(to: NSPoint(x: c.x + side * 5, y: c.y - 5))
      (arrow.lineWidth, arrow.lineCapStyle, arrow.lineJoinStyle) = (2.2, .round, .round)
      arrow.stroke()
    }
  }
}
