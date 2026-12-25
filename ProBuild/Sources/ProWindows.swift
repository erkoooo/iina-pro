//
//  ProWindows.swift
//  IINA Pro
//
//  A line that wipes from one film to the other, or from the film as it was to the film as it is now.
//

import AVFoundation
import Cocoa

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
