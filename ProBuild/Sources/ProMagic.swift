//
//  ProMagic.swift
//  IINA Pro
//
//  The effects of a film: what is switched on, who draws it, and the menu for it.
//

import AVFoundation
import Cocoa
import Metal

/// What is switched on for one film. The next film starts without it, unless it was used there before.
struct ProWish: Codable, Equatable {
  var style: ProStyle?
  var smooth: Bool?
  var view: Bool?
  /// The way of the picture that follows somebody.
  var trail: ProTrail?

  var isSmooth: Bool { smooth == true }
  var isView: Bool { view == true }
  /// Whether a saved film would look different.
  var shapesFilm: Bool { style != nil || isSmooth || trail != nil }
  var plain: Bool { style == nil && !isSmooth && !isView && trail == nil }
}

final class ProMagic {
  /// The version for trying things out shows how fast everything is.
  static let test = false

  unowned let player: PlayerCore
  private(set) var wish = ProWish()
  private var pane: ProPane?, smooth: ProSmooth?, depth: ProDepthView?
  private var shader: URL?, drawn = "", settled = false, waiting = false, follow: Timer?, sleeper: NSObjectProtocol?, mover: NSObjectProtocol?
  /// Counts what the network was asked for. Only the newest answer matters.
  private var asked = 0
  private var halves: ProBefore?
  /// Other listeners that take pictures out of the player, like the hologram.
  private(set) var taps = [ProTap]()

  init(_ player: PlayerCore) { self.player = player }

  private var engine: ProEngine { player.engine }
  private var screen: ProScreen { player.mainWindow.videoView.screen }

  // MARK: - Wishes

  /// By hand, from the menu.
  func change(_ work: (inout ProWish) -> Void) {
    guard player.info.state.loaded else { NSSound.beep(); return }
    var next = wish
    work(&next)
    guard next != wish else { return }
    wish = next
    update()
  }

  /// Another file comes, and it starts with nothing.
  func reset() {
    settled = false
    wish = ProWish()
    engine.trail = nil
    if !engine.active { shaders(nil) }
  }

  /// What was set for this film before comes back.
  func load(_ saved: ProWish?) {
    let next = saved ?? ProWish()
    guard next != wish else { return }
    wish = next
    // Otherwise the first picture is still on its way, and then it is looked at anyway.
    if settled { update() }
  }

  func toggle(_ style: ProStyle) {
    change { $0.style = $0.style == style ? nil : style }
    tell(wish.style == style ? style.title : style.title + " aus")
  }

  func toggleSmooth() {
    if !wish.isSmooth, let why = cantSmooth { tell(why); return }
    change { $0.smooth = $0.isSmooth ? nil : true }
    tell(!wish.isSmooth ? "Butterweich aus" : needsSmooth ? "Butterweich: \(Int((rate * player.info.playSpeed).rounded())) → \(Int(beat.rounded())) Bilder" : "Butterweich: Das Video hat schon \(Int(rate.rounded())) Bilder, mehr zeigt dein Bildschirm nicht")
  }

  func toggleView() {
    if !wish.isView, !engine.active || engine.film?.hasPicture != true { tell("3D-Blick geht mit MP4 und MOV"); return }
    change { $0.view = $0.isView ? nil : true }
    tell(!wish.isView ? "3D-Blick aus" : player.info.state == .playing ? "3D-Blick: Halte das Video an und bewege die Maus" : "3D-Blick: Bewege die Maus")
  }

  func clear() {
    change { $0 = ProWish() }
    tell("Alle Effekte aus")
  }

  func tell(_ text: String) { player.sendOSD(.custom(text)) }

  /// The same film twice: without its effects left of a line, with them right of it.
  var isHalved: Bool { halves != nil }
  func toggleHalves() {
    if halves != nil { closeHalves(); tell("Vorher-Nachher aus"); return }
    guard let pane = pane, wish.style != nil || wish.isSmooth, let content = player.mainWindow.window?.contentView else {
      tell(engine.active ? "Schalte zuerst einen Effekt ein" : "Vorher-Nachher geht mit MP4 und MOV")
      return
    }
    halves = ProBefore(player, pane, content)
    tell("Links ohne, rechts mit")
  }
  private func closeHalves() {
    halves?.close()
    halves = nil
  }

  // MARK: - Smooth or not

  private var rate: Double { engine.film?.rate ?? 0 }

  private var beat: Double {
    let id = player.mainWindow.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    let hz = id.flatMap { CGDisplayCopyDisplayMode($0) }?.refreshRate ?? 0
    return hz > 20 ? hz : 60
  }

  private var cantSmooth: String? {
    if !engine.active || engine.film?.hasPicture != true { return "Butterweich geht mit MP4 und MOV" }
    return nil
  }

  /// A film that already has one picture for each picture of the display needs nothing in between.
  private var needsSmooth: Bool {
    guard let film = engine.film, let track = film.asset.tracks(withMediaType: .video).first, film.rate > 0 else { return false }
    let least = track.minFrameDuration.seconds, even = least.isFinite && least > 0 && abs(1 / least - film.rate) < 0.06
    return !even || film.rate * max(0.01, player.info.playSpeed) < beat * 0.985
  }

  // MARK: - Switching on and off

  /// Looks at the wishes and at who plays the film, and changes only what has to change.
  func update() {
    guard player.mainWindow.loaded else { return }
    DispatchQueue.main.async { [weak self] in self?.player.syncUI(.time) }
    trailChanged()
    let apple = engine.active && engine.film?.hasPicture == true
    shaders(apple ? nil : wish.style)
    guard apple, let film = engine.film, wish.style != nil || wish.isSmooth || wish.isView else { drop(); return }
    guard let gpu = ready() else { return }
    if pane == nil {
      let new = ProPane(gpu)
      pane = new
      taps.append(new.tap)
      new.ready = { [weak self, weak new] in if let new = new, new === self?.pane { new.layer.opacity = 1 } }
      engine.connect(new.tap)
      screen.pane = new
      watchWindow()
      new.start(display)
      engine.nudge()
    }
    let track = film.asset.tracks(withMediaType: .video).first
    if wish.isSmooth, needsSmooth, let track = track {
      if smooth == nil {
        let new = ProSmooth(film.asset, track, gpu)
        new.hurry = true
        new.lap = engine.round
        smooth = new
        new.start(at: engine.time)
      }
    } else { smooth?.close(); smooth = nil }
    if wish.isView, depth == nil { depth = ProDepthView(self) } else if !wish.isView { depth?.close(); depth = nil }
    arrange()
    if wish.isView { depth?.moved() }
    if wish.style == nil && !wish.isSmooth { closeHalves() }
    refine()
  }

  /// As soon as the film stands still there is time: then the network paints the picture for „Schärfer in 4K“.
  private func refine(_ tries: Int = 8) {
    asked += 1
    let mine = asked
    guard wish.style == .sharp, !engine.goes, pane != nil, ProFine.exists else { return }
    ProMain.later(0.25) { [weak self] in
      guard let self = self, self.asked == mine, let pane = self.pane else { return }
      guard let still = self.still else {
        // The first picture is still on its way.
        if tries > 0 { self.refine(tries - 1) }
        return
      }
      let size = pane.wanted(self.engine.film?.turn ?? 0)
      guard pane.scene.fine?.frame !== still, Double(size.0) > Double(still.sheet.width) * 1.05 else { return }
      DispatchQueue.global(qos: .userInitiated).async {
        let made = ProGPU.shared.flatMap { ProFine.shared($0)?.enlarge(still.sheet, size) }
        DispatchQueue.main.async {
          guard self.asked == mine, let made = made, let pane = self.pane, self.still === still else { return }
          var s = pane.scene
          s.fine = (still, made)
          pane.scene = s
        }
      }
    }
  }

  /// Translating the steps for the graphics chip takes a moment the first time. Until then everything stays as it is.
  private func ready() -> ProGPU? {
    if waiting { return nil }
    let steps = ["SHOW"] + (wish.style.map(ProShader.chain) ?? []) + (wish.isSmooth ? ProSmooth.steps : []) + (wish.isView ? ["VIEW"] : [])
    if ProGPU.ready(steps) { return ProGPU.shared }
    waiting = true
    ProGPU.warm(steps) { [weak self] good in
      guard let self = self else { return }
      self.waiting = false
      if !good { self.player.log("Graphics: \(ProGPU.trouble)"); self.tell("Dieser Mac kann die Effekte nicht zeichnen") }
      self.update()
    }
    return nil
  }

  private func arrange() {
    guard let pane = pane, let film = engine.film else { return }
    var s = pane.scene
    s.style = wish.style
    s.smooth = smooth
    s.turn = film.turn
    let side = film.turn % 180 != 0
    s.seen = side ? CGSize(width: film.size.height, height: film.size.width) : film.size
    s.playing = engine.goes
    if s.playing || !wish.isView { s.depth = nil }
    if s.playing || wish.style != .sharp { s.fine = nil }
    pane.scene = s
  }

  private func drop() {
    closeHalves()
    asked += 1
    depth?.close()
    depth = nil
    smooth?.close()
    smooth = nil
    if player.mainWindow.loaded { screen.pane = nil }
    if let old = pane {
      pane = nil
      old.stop()
      taps.removeAll { $0 === old.tap }
    }
    for token in [sleeper, mover] { if let token = token { NotificationCenter.default.removeObserver(token) } }
    (sleeper, mover) = (nil, nil)
  }

  private var display: CGDirectDisplayID? { player.mainWindow.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }

  private func watchWindow() {
    guard sleeper == nil, let window = player.mainWindow.window else { return }
    let center = NotificationCenter.default
    sleeper = center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
      self?.pane?.asleep = window?.occlusionState.contains(.visible) == false
    }
    mover = center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      self.pane?.start(self.display)
      self.update()
    }
  }

  // MARK: - News from the engine

  /// Another copy of the film waits or plays.
  func dressed(_ item: AVPlayerItem) { taps.forEach { $0.add(item) } }
  func turned(_ item: AVPlayerItem?) { taps.forEach { $0.use(item) } }

  /// The film was started, stopped, or it goes round differently.
  func ran() {
    if let smooth = smooth {
      if !same(smooth.lap, engine.round) {
        smooth.lap = engine.round
        smooth.start(at: engine.time)
      } else if engine.goes, pane?.scene.playing == false { smooth.resume(at: engine.time) }
    }
    if pane != nil { arrange(); refine() }
    depth?.moved()
  }

  private func same(_ a: (Double, Double)?, _ b: (Double, Double)?) -> Bool {
    guard let a = a, let b = b else { return a == nil && b == nil }
    return a == b
  }

  func jumped() {
    smooth?.start(at: engine.time)
    depth?.jumped()
    refine()
  }

  /// Apple has shown its first picture of a film, or mpv has taken over.
  func changed() {
    settled = true
    update()
  }

  /// The film is closed. Its last picture stays until the next one is there.
  func left() {
    settled = false
    depth?.close()
    depth = nil
    smooth?.close()
    smooth = nil
    closeHalves()
    asked += 1
    guard let old = pane else { return }
    old.stop()
    taps.removeAll { $0 === old.tap }
    pane = nil
  }

  func cleared() { drop() }

  // MARK: - mpv

  /// Films that mpv plays get the looks as well, mpv draws them itself.
  private func shaders(_ style: ProStyle?) {
    guard let style = style, player.info.vid != 0, let w = player.info.videoWidth, let h = player.info.videoHeight, w > 0, h > 0 else {
      if shader != nil {
        player.mpv.realSet("glsl-shaders", "")
        shader.map { try? FileManager.default.removeItem(at: $0) }
        shader = nil
      }
      drawn = ""
      return
    }
    let cut = player.proCutNow, stored = CGSize(width: cut?.w ?? w, height: cut?.h ?? h)
    let shape = player.mpv.getDouble("video-params/par"), seen = CGSize(width: stored.width * (shape > 0 ? shape : 1), height: stored.height)
    let area = player.mainWindow.videoView.convertToBacking(player.mainWindow.videoView.bounds).size, scale = min(area.width / max(1, seen.width), area.height / max(1, seen.height))
    let out = CGSize(width: (seen.width * max(1, scale)).rounded(), height: (seen.height * max(1, scale)).rounded()), key = "\(style) \(stored) \(seen)" + (style == .sharp ? " \(out)" : "")
    guard key != drawn || shader == nil else { return }
    drawn = key
    let text = ProShader.mpv(style, stored: stored, seen: seen, out: out)
    // A new name every time, mpv keeps what it has read once.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("iinapro-look-" + UUID().uuidString.prefix(8) + ".glsl")
    do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { player.log("Look: \(error)"); return }
    player.mpv.realSet("glsl-shaders", file.path)
    shader.map { try? FileManager.default.removeItem(at: $0) }
    shader = file
    player.mainWindow.forceDraw("look")
  }

  // MARK: - Following somebody

  private func trailChanged() {
    let on = wish.trail != nil && engine.active
    engine.trail = on ? wish.trail : nil
    guard on else { follow?.invalidate(); follow = nil; return }
    guard follow == nil else { return }
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
      guard let self = self, self.engine.active else { return }
      self.engine.setPlace()
    }
    RunLoop.main.add(timer, forMode: .common)
    follow = timer
  }

  // MARK: - For the 3D view

  var still: ProFrame? { engine.active && !engine.goes ? pane?.frame : nil }
  var hasPane: Bool { pane != nil }

  func show(depth: MTLTexture?, eye: SIMD2<Float>) {
    guard let pane = pane else { return }
    var s = pane.scene
    guard s.depth !== depth || s.eye != eye else { return }
    (s.depth, s.eye) = (depth, eye)
    pane.scene = s
  }

  /// For trying things out: how fast this Mac is, measured for five seconds.
  func measure() {
    let holo = ProHolo.of(player), a = pane?.tally ?? ProPane.Tally(), h = holo?.tally ?? (0, 0), began = ProcessInfo.processInfo.systemUptime
    guard pane != nil || holo != nil else { tell("Schalte zuerst einen Effekt ein"); return }
    tell("Messung läuft 5 Sekunden")
    ProMain.later(5) { [weak self] in
      guard let self = self else { return }
      let b = self.pane?.tally ?? ProPane.Tally(), i = holo?.tally ?? (0, 0), long = ProcessInfo.processInfo.systemUptime - began
      func text(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return "?" }
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &bytes, &size, nil, 0)
        return String(cString: bytes)
      }
      func ms(_ v: Double) -> String { String(format: "%.1f ms", v * 1000) }
      let film = self.engine.film, area = self.player.mainWindow.videoView.convertToBacking(self.player.mainWindow.videoView.bounds).size, all = max(1, b.all - a.all)
      var rows = ["\(text("hw.model")) · \(text("machdep.cpu.brand_string")) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                  "Bildschirm \(String(format: "%.2f", self.beat)) Hz, Fenster \(Int(area.width)) × \(Int(area.height)) Pixel",
                  "Video \(Int(film?.size.width ?? 0)) × \(Int(film?.size.height ?? 0)), \(String(format: "%.3f", film?.rate ?? 0)) Bilder, Tempo \(self.player.info.playSpeed)",
                  "Effekte: " + ([self.wish.isSmooth ? "Butterweich" : nil, self.wish.style?.title, self.wish.isView ? "3D-Blick" : nil, self.wish.trail == nil ? nil : "Folgen"].compactMap { $0 }.joined(separator: ", "))]
      if self.pane != nil {
        rows.append("Gezeigt \(String(format: "%.1f", Double(b.all - a.all) / long)) Bilder je Sekunde, davon gerechnet \(String(format: "%.1f", Double(b.made - a.made) / long)), verpasst \(b.late - a.late)")
        rows.append((self.pane?.clock ?? "") + String(format: ", Player bei %.3f", self.engine.time))
        rows.append("Grafikchip \(ms((b.chip - a.chip) / Double(all))) je Bild, längstes \(ms(b.longest))")
      }
      if let smooth = self.smooth { rows.append("Bewegung \(ms(smooth.effort)) je Bildpaar, Vorrat \(smooth.stock), \(smooth.trace)") }
      if holo != nil { rows.append("Hologramm \(String(format: "%.1f", Double(i.0 - h.0) / long)) Bilder je Sekunde, \(ms((i.1 - h.1) / Double(max(1, i.0 - h.0)))) je Bild") }
      let result = rows.joined(separator: "\n")
      self.player.log("Messwerte: " + rows.joined(separator: " | "))
      let alert = NSAlert()
      alert.messageText = "Messwerte"
      alert.informativeText = result
      alert.addButton(withTitle: "Kopieren")
      alert.addButton(withTitle: "Schließen").keyEquivalent = "\u{1b}"
      if alert.runModal() == .alertFirstButtonReturn {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
      }
    }
  }

  func listen(_ tap: ProTap) {
    taps.append(tap)
    engine.connect(tap)
    engine.nudge()
  }

  func forget(_ tap: ProTap) {
    taps.removeAll { $0 === tap }
    tap.close()
  }
}

// MARK: - Menu

/// The three groups at the top of the menu "IINA Pro". Everything can be switched on and off on its own.
final class ProMagicMenu: NSObject, NSMenuDelegate {
  static let shared = ProMagicMenu()

  enum Group: String, CaseIterable { case picture = "Bild", window = "Fenster", clips = "Clips" }

  static func install(_ root: NSMenu) {
    for group in Group.allCases {
      let row = NSMenuItem(title: group.rawValue, action: nil, keyEquivalent: ""), menu = NSMenu(title: group.rawValue)
      menu.delegate = shared
      menu.autoenablesItems = false
      row.submenu = menu
      root.addItem(row)
    }
    root.addItem(.separator())
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    guard let group = Group(rawValue: menu.title) else { return }
    menu.removeAllItems()
    Self.fill(menu, group, PlayerCore.active)
  }

  static func add(_ menu: NSMenu, _ title: String, on: Bool = false, enabled: Bool = true, _ work: @escaping () -> Void) {
    let row = ProMenuItem(title: title, action: #selector(ProMenuItem.fire), keyEquivalent: "")
    // The menu closes first, a question must not hang in it.
    row.work = { ProMain.later(0, work) }
    row.target = row
    row.state = on ? .on : .off
    row.isEnabled = enabled
    menu.addItem(row)
  }

  static func fill(_ menu: NSMenu, _ group: Group, _ p: PlayerCore) {
    let picture = ProImageWindow.active, film = picture == nil && p.info.state.loaded && p.info.vid != 0, wish = p.magic.wish
    switch group {
    case .picture:
      add(menu, "Butterweich", on: film && wish.isSmooth, enabled: film) { p.magic.toggleSmooth() }
      menu.addItem(.separator())
      for style in ProStyle.allCases { add(menu, style.title, on: film && wish.style == style, enabled: film) { p.magic.toggle(style) } }
      menu.addItem(.separator())
      if let picture = picture { add(menu, "3D-Blick", on: picture.hasView) { picture.toggleView() } } else {
        add(menu, "3D-Blick", on: film && wish.isView, enabled: film) { p.magic.toggleView() }
      }
      menu.addItem(.separator())
      add(menu, "Vorher – Nachher", on: p.magic.isHalved, enabled: film && (wish.style != nil || wish.isSmooth)) { p.magic.toggleHalves() }
      add(menu, "Als 4K speichern", enabled: film) { ProRender.save(p, four: true) }
      add(menu, "Alle Effekte aus", enabled: film && !wish.plain) { p.magic.clear() }
      // With the option key held down the numbers are there in every version.
      if ProMagic.test || NSEvent.modifierFlags.contains(.option) {
        menu.addItem(.separator())
        add(menu, "Messwerte …", enabled: film) { p.magic.measure() }
      }
    case .window:
      let holo = NSMenuItem(title: "Hologramm", action: nil, keyEquivalent: ""), kinds = NSMenu(title: "Hologramm")
      kinds.autoenablesItems = false
      let now = ProHolo.of(p)
      for kind in ProHolo.Kind.allCases { add(kinds, kind.title, on: now?.kind == kind, enabled: film) { ProHolo.show(p, kind) } }
      kinds.addItem(.separator())
      add(kinds, "Normales Fenster", enabled: now != nil) { now?.close() }
      holo.submenu = kinds
      holo.isEnabled = film
      holo.state = now != nil ? .on : .off
      menu.addItem(holo)
      add(menu, "Magnet-Fenster", on: ProMagnet.on) { ProMagnet.on.toggle() }
      let wipe = NSMenuItem(title: "Wisch-Vergleich", action: nil, keyEquivalent: ""), others = NSMenu(title: "Wisch-Vergleich")
      others.autoenablesItems = false
      ProWipe.fill(others, p)
      wipe.submenu = others
      wipe.isEnabled = film
      wipe.state = ProWipe.of(p) != nil ? .on : .off
      menu.addItem(wipe)
    case .clips:
      add(menu, "Nahtlose Schleife", enabled: film) { ProSeam.find(p) }
      add(menu, "Folgen", on: film && wish.trail != nil, enabled: film) { ProFollow.toggle(p) }
      add(menu, "Last Frame speichern   ⇧S", enabled: film) { ProLast.save(p) }
      add(menu, "Im Takt …", enabled: film || picture != nil) { ProTakt.open(p) }
      add(menu, "Mehr davon", enabled: film || picture != nil) { ProKin.open(p) }
    }
  }
}
