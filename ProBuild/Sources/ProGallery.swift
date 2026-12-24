//
//  ProGallery.swift
//  IINA Pro
//
//  Folder gallery for videos, pictures and sounds with search, prompt marks and joining of clips.
//

import AVFoundation
import AVKit
import Cocoa

private final class ProGalleryWindow: ProToolWindow {
  override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// Counts from the top, so the first row stays in place when the area below gets smaller.
private final class ProGalleryGrid: NSView {
  override var isFlipped: Bool { true }
}

/// One file of the folder. Its tile only exists while it can be seen, a folder may hold thousands.
private final class ProEntry {
  let url: URL
  var page: ProPage?
  init(_ url: URL) { self.url = url }
}

final class ProGallery: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
  private static var active: ProGallery?
  private let window = ProGalleryWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
                                        styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  private let scroll = NSScrollView()
  private let grid = ProGalleryGrid()
  private let search = NSSearchField()
  private let toggle = NSButton(title: "Auswählen", target: nil, action: nil)
  private let kinds = NSSegmentedControl(labels: ["Videos", "Bilder", "Töne"], trackingMode: .selectOne, target: nil, action: nil)
  private let marked = NSPopUpButton()
  private let nothing = ProLook.label("", 14, dim: true)
  private var folder = URL(fileURLWithPath: "/")
  private var kind = ProKind.video
  private var serial = 0
  private let strip = ProStrip(hint: "Oben der Reihe nach anklicken", acceptsFiles: false)
  private let info = NSTextField(labelWithString: "")
  private let previewButton = NSButton(title: "Vorschau", target: nil, action: nil)
  private let joinButton = NSButton(title: "Verbinden", target: nil, action: nil)
  private let beatButton = NSButton(title: "Im Takt …", target: nil, action: nil)
  /// The clip that the others are compared with, how different they are, and how far that search is.
  private var like: URL?, far = [ObjectIdentifier: Double]()
  private let state = ProLook.label("", 12, dim: true)
  private let prints = OperationQueue()
  private let footer = NSStackView()
  private weak var player: PlayerCore?
  private var entries = [ProEntry]()
  private var shown = [ProEntry]()
  private var picked = [ProEntry]()
  private var tiles = [ObjectIdentifier: ProTile]()
  private var columns = 1
  private var step: CGFloat = 345
  private var high: CGFloat = 230
  private let queue = OperationQueue()
  private var observers = [NSObjectProtocol]()
  private var viewer: NSWindow?

  /// `picking`: clips are chosen at once. `like`: the ones that look like this come first.
  static func open(_ folder: URL, player: PlayerCore, kind: ProKind = .video, picking: Bool = false, like: URL? = nil) {
    active?.window.close()
    let g = ProGallery()
    active = g
    g.player = player
    g.folder = folder
    g.kind = kind
    g.like = like
    g.toggle.state = picking ? .on : .off
    g.prints.maxConcurrentOperationCount = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
    g.prints.qualityOfService = .userInitiated
    g.queue.maxConcurrentOperationCount = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    g.build(folder)
    g.load()
  }

  private func load() {
    serial += 1
    let mine = serial, folder = self.folder, kind = self.kind
    queue.cancelAllOperations()
    prints.cancelAllOperations()
    dropTiles()
    entries = []
    shown = []
    far = [:]
    state.stringValue = ""
    // Clips and pictures may be mixed, so the choice stays.
    if !joining { picked = [] }
    nothing.stringValue = ""
    toggle.isHidden = kind == .audio
    if kind == .audio, joining { toggle.state = .off; picked = [] }
    footer.isHidden = !joining
    queue.addOperation { [weak self] in
      do {
        let urls = try ProFolder.ordered(ProMedia.urls(folder, kind), in: folder, check: {})
        DispatchQueue.main.async {
          guard let self = self, Self.active === self, mine == self.serial else { return }
          self.fill(urls)
        }
      } catch { DispatchQueue.main.async { NSApp.presentError(error) } }
    }
  }

  @objc private func changeKind() {
    kind = [.video, .image, .audio][max(0, kinds.selectedSegment)]
    if let one = like, ProKind.of(one) != kind { like = nil; window.title = "Galerie · " + folder.lastPathComponent }
    load()
  }
  @objc private func changeMark() { filter(); scrollToTop() }

  private var joining: Bool { toggle.state == .on }

  private func build(_ folder: URL) {
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.title = like.map { "Mehr davon · wie " + $0.lastPathComponent } ?? "Galerie · " + folder.lastPathComponent
    window.minSize = NSSize(width: 520, height: 420)
    search.placeholderString = "Dateiname oder Prompt suchen"
    search.delegate = self
    search.sendsSearchStringImmediately = true
    toggle.setButtonType(.pushOnPushOff)
    toggle.bezelStyle = .rounded
    toggle.target = self
    toggle.action = #selector(switchMode)
    kinds.selectedSegment = kind == .image ? 1 : kind == .audio ? 2 : 0
    kinds.target = self
    kinds.action = #selector(changeKind)
    marked.addItems(withTitles: ["Alle", "Mit Prompt", "Ohne Prompt"])
    marked.target = self
    marked.action = #selector(changeMark)
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = NSColor(pro: 0x080C26)
    window.titlebarAppearsTransparent = true
    let header = NSStackView(views: [kinds, search, state, marked, toggle])
    header.spacing = 12
    header.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    for (button, action) in [(previewButton, #selector(preview)), (joinButton, #selector(join)), (beatButton, #selector(beat))] {
      button.bezelStyle = .rounded
      button.target = self
      button.action = action
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    info.textColor = .secondaryLabelColor
    let buttons = NSStackView(views: [info, previewButton, joinButton, beatButton])
    buttons.orientation = .vertical
    buttons.alignment = .trailing
    footer.setViews([strip, buttons], in: .leading)
    footer.spacing = 12
    footer.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
    footer.isHidden = true
    strip.setContentHuggingPriority(.init(1), for: .horizontal)
    strip.reordered = { [weak self] from, to in
      guard let self = self, self.picked.indices.contains(from), self.picked.indices.contains(to) else { return }
      let tile = self.picked.remove(at: from)
      self.picked.insert(tile, at: to)
      self.showPicked()
    }
    strip.removed = { [weak self] index in
      guard let self = self, self.picked.indices.contains(index) else { return }
      self.picked.remove(at: index)
      self.showPicked()
    }
    scroll.hasVerticalScroller = true
    scroll.documentView = grid
    let stack = NSStackView(views: [header, scroll, footer])
    stack.orientation = .vertical
    stack.spacing = 0
    stack.detachesHiddenViews = true
    stack.translatesAutoresizingMaskIntoConstraints = false
    let host = ProBackdrop(frame: NSRect(x: 0, y: 0, width: 1120, height: 740))
    scroll.drawsBackground = false
    host.addSubview(stack)
    nothing.translatesAutoresizingMaskIntoConstraints = false
    host.addSubview(nothing)
    nothing.centerXAnchor.constraint(equalTo: host.centerXAnchor).isActive = true
    nothing.centerYAnchor.constraint(equalTo: host.centerYAnchor).isActive = true
    var rules = [
      stack.leadingAnchor.constraint(equalTo: host.leadingAnchor), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      stack.topAnchor.constraint(equalTo: host.topAnchor), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor)
    ]
    rules += [header, scroll, footer].map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
    NSLayoutConstraint.activate(rules)
    scroll.setContentHuggingPriority(.init(1), for: .vertical)
    window.contentView = host
    scroll.contentView.postsBoundsChangedNotifications = true
    scroll.contentView.postsFrameChangedNotifications = true
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.visible() },
      center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.layout() },
      center.addObserver(forName: .proPromptChanged, object: nil, queue: .main) { [weak self] _ in self?.readPrompts(); self?.filter() }
    ]
    if let area = NSScreen.main?.visibleFrame { window.setFrame(window.frame.constrain(in: area), display: false) }
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(nil)
  }

  private func fill(_ urls: [URL]) {
    entries = urls.map { ProEntry($0) }
    readPrompts()
    filter()
    scrollToTop()
    showPicked()
    compare()
  }

  // MARK: Mehr davon

  /// The order gets better while the search goes on.
  private func compare() {
    guard let like = like, !entries.isEmpty else { return }
    let mine = serial, all = entries, count = all.count
    var done = 0, sorted = Date.distantPast
    state.stringValue = "Ähnliche werden gesucht …"
    prints.addOperation { [weak self] in
      guard let own = ProPrint.of(like) else {
        DispatchQueue.main.async { if mine == self?.serial { self?.state.stringValue = "Dieses lässt sich nicht vergleichen" } }
        return
      }
      for entry in all {
        self?.prints.addOperation { [weak self] in
          let gap = entry.url == like ? 0 : autoreleasepool { ProPrint.of(entry.url)?.far(own) }
          DispatchQueue.main.async {
            guard let self = self, mine == self.serial, Self.active === self else { return }
            self.far[ObjectIdentifier(entry)] = gap ?? 1000
            done += 1
            self.state.stringValue = done < count ? "Ähnliche \(done) von \(count)" : ""
            guard done == count || Date().timeIntervalSince(sorted) > 1.2 else { return }
            sorted = Date()
            self.filter()
          }
        }
      }
    }
  }

  private func readPrompts() {
    let store = ProPrompts.shared.store
    entries.forEach { $0.page = store?.find($0.url) }
  }

  private func open(_ url: URL, _ newWindow: Bool) {
    window.close()
    if ProKind.of(url) == .image { ProImageWindow.open([url]); return }
    let core: PlayerCore
    if !newWindow, let current = player, current.info.state.loaded { core = current } else { core = PlayerCore.newPlayerCore }
    core.openURL(url)
  }

  private func tile(_ entry: ProEntry) -> ProTile {
    if let old = tiles[ObjectIdentifier(entry)] { return old }
    let tile = ProTile(entry.url)
    tile.choose = { [weak self, weak entry] newWindow in
      guard let self = self, let entry = entry else { return }
      if self.joining { self.pick(entry) } else { self.open(entry.url, newWindow) }
    }
    tiles[ObjectIdentifier(entry)] = tile
    grid.addSubview(tile)
    return tile
  }

  private func dropTiles(_ keep: Set<ObjectIdentifier> = []) {
    for (id, tile) in tiles where !keep.contains(id) {
      tile.releaseImage()
      tile.removeFromSuperview()
      tiles[id] = nil
    }
  }

  // MARK: Search

  func controlTextDidChange(_ notification: Notification) {
    filter()
    scrollToTop()
  }

  private func filter() {
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), wanted = marked.indexOfSelectedItem
    shown = entries.filter { entry in
      if wanted == 1, entry.page == nil { return false }
      if wanted == 2, entry.page != nil { return false }
      return query.isEmpty || entry.url.lastPathComponent.localizedStandardContains(query) || entry.page?.matches(query) == true
    }
    if like != nil {
      // Whatever has not been looked at yet keeps its place behind the others.
      shown = shown.enumerated().map { (far[ObjectIdentifier($0.element)] ?? 999, $0.offset, $0.element) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
    }
    nothing.stringValue = !shown.isEmpty ? "" : !entries.isEmpty ? "Nichts gefunden"
      : "In diesem Ordner sind keine " + (kind == .video ? "Videos." : kind == .image ? "Bilder." : "Töne.")
    layout()
  }

  private func visible() {
    let area = scroll.documentVisibleRect.insetBy(dx: 0, dy: -240)
    let first = Int(max(0, area.minY) / high) * columns
    let last = min(shown.count, (Int(max(0, area.maxY) / high) + 1) * columns)
    let part = first < last ? first..<last : 0..<0
    dropTiles(Set(shown[part].map { ObjectIdentifier($0) }))
    for i in part {
      let entry = shown[i], tile = self.tile(entry)
      let place = NSRect(x: CGFloat(i % columns) * step + 10, y: CGFloat(i / columns) * high + 12, width: step - 20, height: high - 12)
      if tile.frame != place { tile.frame = place }
      if tile.hasPrompt != (entry.page != nil) { tile.hasPrompt = entry.page != nil }
      let number = joining ? (picked.firstIndex { $0 === entry }.map { $0 + 1 } ?? 0) : nil
      if tile.number != number { tile.number = number }
      tile.request(queue)
    }
  }

  func windowDidResignKey(_ notification: Notification) { tiles.values.forEach { $0.stop() } }

  func windowWillClose(_ notification: Notification) {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    queue.cancelAllOperations()
    prints.cancelAllOperations()
    serial += 1
    dropTiles()
    viewer?.close()
    if Self.active === self { Self.active = nil }
  }

  private func scrollToTop() { grid.scroll(.zero) }

  private func layout() {
    let width = scroll.contentSize.width
    guard width > 40 else { return }
    let row = max(0, scroll.documentVisibleRect.minY) / high, before = high
    columns = max(1, min(3, Int(width / 345)))
    step = width / CGFloat(columns)
    high = (step - 20) * 9 / 16 + 50
    let rows = (shown.count + columns - 1) / columns
    let height = max(scroll.contentSize.height, CGFloat(rows) * high + 15)
    let size = NSSize(width: width, height: height)
    if grid.frame.size != size { grid.setFrameSize(size) }
    // The same row stays on top when the pictures get larger or smaller.
    if abs(before - high) > 0.5 { grid.scroll(NSPoint(x: 0, y: row * high)) }
    visible()
  }

  // MARK: Joining clips

  @objc private func switchMode() {
    if !joining { picked.removeAll() }
    footer.isHidden = !joining
    showPicked()
  }

  private func pick(_ entry: ProEntry) {
    if let index = picked.firstIndex(where: { $0 === entry }) { picked.remove(at: index) } else { picked.append(entry) }
    showPicked()
  }

  private func showPicked() {
    visible()
    strip.items = picked.enumerated().map { index, entry in
      ProStrip.Item(title: "\(index + 1) · " + entry.url.lastPathComponent, image: ProTile.image(entry.url), tip: entry.url.path)
    }
    let films = picked.allSatisfy { ProKind.of($0.url) == .video }
    info.stringValue = picked.count < 2 ? "Mindestens zwei" : films ? "\(picked.count) Clips" : "\(picked.count) ausgewählt"
    // Pictures have no length of their own, only the beat gives them one.
    previewButton.isEnabled = picked.count > 1 && films
    joinButton.isEnabled = picked.count > 1 && films
    beatButton.isEnabled = picked.count > 1
  }

  private func build(_ work: @escaping (AVMutableComposition, AVMutableVideoComposition) -> Void) {
    let urls = picked.map { $0.url }
    guard urls.count > 1 else { return }
    previewButton.isEnabled = false
    joinButton.isEnabled = false
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try ProMovie.join(urls) }
      DispatchQueue.main.async {
        guard Self.active === self else { return }
        self.showPicked()
        switch result {
        case .success(let value): work(value.0, value.1)
        case .failure(let error): ProMedia.notify(error.localizedDescription)
        }
      }
    }
  }

  @objc private func preview() {
    build { [weak self] movie, edit in
      guard let self = self else { return }
      self.viewer?.close()
      let size = edit.renderSize
      let scale = min(1, 900 / size.width, 640 / size.height)
      let item = AVPlayerItem(asset: movie)
      item.videoComposition = edit
      let view = AVPlayerView()
      view.player = AVPlayer(playerItem: item)
      let window = ProViewer(contentRect: NSRect(x: 0, y: 0, width: max(360, size.width * scale), height: max(240, size.height * scale)),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.title = "Vorschau"
      window.contentView = view
      window.center()
      window.makeKeyAndOrderFront(nil)
      self.viewer = window
      view.player?.play()
    }
  }

  @objc private func beat() {
    let urls = picked.map { $0.url }
    ProMain.later { ProTakt.begin(urls) }
  }

  @objc private func join() {
    let urls = picked.map { $0.url }
    guard urls.count > 1 else { return }
    do {
      let stem = urls[0].deletingPathExtension().lastPathComponent + " – verbunden"
      ProProgress.run("Clips verbinden", ProMerge(urls, stem: stem, folder: try ProProgress.desktop()))
    } catch { ProMedia.notify(error.localizedDescription) }
  }
}

// MARK: - The playlist as one movie

extension ProMerge {
  private static func videos(_ player: PlayerCore) -> [URL] {
    player.info.$playlist.withLock { list in list.filter { !$0.isNetworkResource }.map { URL(fileURLWithPath: $0.filename) } }.filter { ProKind.of($0) == .video }
  }

  static func possible(_ player: PlayerCore) -> Bool { videos(player).count > 1 }

  /// All videos in the order of the list, as one movie on the desktop. It only asks if macOS can't read one of the files.
  static func list(_ player: PlayerCore) {
    let all = videos(player), name = ProMerge.name()
    guard all.count > 1 else { NSSound.beep(); return }
    // A single video brings its whole folder into the list. Nobody wants hundreds of them in one movie by accident.
    guard all.count <= 20 || ProSessions.shared.confirm("Alle \(all.count) Videos der Liste zu einem Video zusammenfügen?") else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      let good = all.filter { (try? ProMovie.Clip($0)) != nil || ProCopy.possible($0) }, bad = all.filter { !good.contains($0) }
      DispatchQueue.main.async {
        do {
          guard bad.isEmpty || ask(bad, good.count) else { return }
          ProProgress.run("Zusammenfügen", ProMerge(good, stem: name, folder: try ProProgress.desktop()))
        } catch { ProMedia.notify(error.localizedDescription) }
      }
    }
  }

  private static func ask(_ bad: [URL], _ good: Int) -> Bool {
    let alert = NSAlert(), names = bad.prefix(6).map { "• " + $0.lastPathComponent } + (bad.count > 6 ? ["… und \(bad.count - 6) weitere"] : [])
    alert.messageText = bad.count == 1 ? "Eine Datei lässt sich nicht zusammenfügen" : "\(bad.count) Dateien lassen sich nicht zusammenfügen"
    alert.informativeText = names.joined(separator: "\n") + "\n\nDas Bild darin kann macOS nicht lesen."
    guard good > 1 else { alert.runModal(); return false }
    alert.addButton(withTitle: "Ohne sie zusammenfügen")
    alert.addButton(withTitle: "Abbrechen")
    return alert.runModal() == .alertFirstButtonReturn
  }
}

private final class ProViewer: ProToolWindow {
  override func close() {
    (contentView as? AVPlayerView)?.player?.pause()
    super.close()
  }
}

final class ProTile: NSView {
  /// Survives scrolling and reopening the gallery. NSCache frees memory by itself.
  private static let cache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.totalCostLimit = 300 * 1024 * 1024
    return cache
  }()
  var choose: ((Bool) -> Void)?
  let url: URL
  var hasPrompt = false { didSet { mark.isHidden = !hasPrompt } }
  /// nil: normal view, 0: can be picked, 1…: position.
  var number: Int? {
    didSet {
      badge.isHidden = number == nil
      badge.stringValue = number.map { $0 > 0 ? String($0) : "" } ?? ""
      badge.layer?.backgroundColor = ((number ?? 0) > 0 ? NSColor.controlAccentColor : NSColor.black.withAlphaComponent(0.45)).cgColor
    }
  }
  /// The small picture, once it was on screen.
  static func image(_ url: URL) -> NSImage? { cache.object(forKey: key(url)) }
  private static func key(_ file: URL) -> NSString {
    let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
    return "\(file.path)|\(date)" as NSString
  }
  private let key: NSString
  private let poster = NSImageView()
  private let caption = NSTextField(labelWithString: "")
  private let mark = NSImageView()
  private let badge = NSTextField(labelWithString: "")
  private var token: NSTrackingArea?
  private var requestID = 0
  private var waiting = false
  private var hoverID = 0
  private var videoLayer: AVPlayerLayer?
  private var looper: AVPlayerLooper?
  private static weak var hovered: ProTile?

  init(_ file: URL) {
    url = file
    key = Self.key(file)
    super.init(frame: .zero)
    wantsLayer = true
    caption.stringValue = file.lastPathComponent
    caption.lineBreakMode = .byTruncatingMiddle
    poster.imageScaling = .scaleProportionallyUpOrDown
    mark.image = NSImage(systemSymbolName: "text.bubble.fill", accessibilityDescription: "Prompt vorhanden")
    mark.contentTintColor = .controlAccentColor
    mark.toolTip = "Prompt vorhanden"
    registerForDraggedTypes([.fileURL])
    mark.isHidden = true
    badge.wantsLayer = true
    badge.layer?.cornerRadius = 14
    badge.layer?.borderWidth = 2
    badge.layer?.borderColor = NSColor.white.cgColor
    badge.layer?.zPosition = 10
    badge.alignment = .center
    badge.textColor = .white
    badge.font = .boldSystemFont(ofSize: 18)
    badge.isHidden = true
    [poster, caption, mark, badge].forEach { addSubview($0) }
    toolTip = file.path
  }

  required init?(coder: NSCoder) { return nil }

  override func layout() {
    super.layout()
    mark.frame = NSRect(x: 0, y: 3, width: 18, height: 18)
    caption.frame = NSRect(x: 22, y: 0, width: max(0, bounds.width - 22), height: 23)
    poster.frame = NSRect(x: 0, y: 27, width: bounds.width, height: max(0, bounds.height - 27))
    badge.frame = NSRect(x: 8, y: max(0, bounds.height - 36), width: 28, height: 28)
    videoLayer?.frame = poster.frame
  }

  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  override func mouseUp(with event: NSEvent) { choose?(event.modifierFlags.contains(.command)) }

  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    ProPrompts.shared.fill(menu, url)
    menu.addItem(.separator())
    menu.addItem(withTitle: "Im Finder zeigen", action: #selector(reveal), keyEquivalent: "").target = self
    return menu
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard ProDrop.pages(sender) != nil else { return [] }
    ProDropHint.show(self, "Prompt zuweisen")
    return .copy
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { ProDropHint.hide(self) }
  override func draggingEnded(_ sender: NSDraggingInfo) { ProDropHint.hide(self) }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    ProDropHint.hide(self)
    guard let pages = ProDrop.pages(sender) else { return false }
    let file = url, host = window
    ProMain.later { ProPrompts.shared.assign(pages, to: [file], over: host) }
    return true
  }

  @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([url]) }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = token { removeTrackingArea(old) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    token = area
    addTrackingArea(area)
  }

  func request(_ queue: OperationQueue) {
    guard !waiting, poster.image == nil else { return }
    if let image = Self.cache.object(forKey: key) { poster.image = image; return }
    waiting = true
    let serial = requestID, file = url, key = self.key
    queue.addOperation { [weak self] in
      // Scrolled away before its turn came.
      guard DispatchQueue.main.sync(execute: { self?.requestID == serial }) else { return }
      let image: CGImage?
      switch ProKind.of(file) {
      case .image?: image = ProThumb.small(file, 800) ?? ProPicture.drawn(file, 800)
      case .audio?: image = nil
      default:
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 800, height: 450)
        image = try? gen.copyCGImage(at: .zero, actualTime: nil)
      }
      DispatchQueue.main.async {
        let picture = image.map { NSImage(cgImage: $0, size: .zero) }
        if let picture = picture, let cg = image { Self.cache.setObject(picture, forKey: key, cost: cg.bytesPerRow * cg.height) }
        guard let self = self, self.requestID == serial else { return }
        self.waiting = false
        self.poster.image = picture ?? NSWorkspace.shared.icon(forFile: file.path)
      }
    }
  }

  func releaseImage() {
    requestID += 1
    poster.image = nil
    waiting = false
    stop()
  }

  func stop() {
    hoverID += 1
    videoLayer?.player?.pause()
    videoLayer?.removeFromSuperlayer()
    videoLayer = nil
    looper = nil
  }

  override func mouseExited(with event: NSEvent) { stop() }

  override func mouseEntered(with event: NSEvent) {
    guard ProKind.of(url) == .video else { return }
    Self.hovered?.stop()
    Self.hovered = self
    hoverID += 1
    let serial = hoverID, file = url
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      guard let tile = self, tile.hoverID == serial else { return }
      DispatchQueue.global(qos: .userInitiated).async {
        let asset = AVURLAsset(url: file)
        let seconds = asset.duration.seconds
        guard seconds.isFinite, seconds > 0, let track = asset.tracks(withMediaType: .video).first,
              let clip = try? ProMedia.intervals(track, nil, [Int32(0), 1, 2].map { pro_teaser(seconds, $0) }) else { return }
        DispatchQueue.main.async {
          guard tile.hoverID == serial, tile.window?.isKeyWindow == true else { return }
          let player = AVQueuePlayer()
          player.isMuted = true
          tile.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: clip))
          let preview = AVPlayerLayer(player: player)
          preview.frame = tile.poster.frame
          preview.backgroundColor = NSColor.black.cgColor
          tile.layer?.addSublayer(preview)
          tile.videoLayer = preview
          player.play()
        }
      }
    }
  }
}
