//
//  ProTags.swift
//  IINA Pro
//
//  The tags of the Finder: choose them with their colours, or write a new one.
//

import Cocoa

/// A tag the way the Finder keeps it. The colour is a number: 0 none, 1 grey, 2 green, 3 purple, 4 blue, 5 yellow, 6 red, 7 orange.
struct ProTag: Equatable {
  var name: String
  var color: Int

  var paint: NSColor? {
    let all: [NSColor?] = [nil, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]
    return all.indices.contains(color) ? all[color] : nil
  }
  func isNamed(_ other: String) -> Bool { name.compare(other, options: [.caseInsensitive]) == .orderedSame }
}

enum ProTags {
  /// Red, orange, yellow, green, blue, purple, grey, as in the Finder.
  static let order = [6, 7, 5, 2, 4, 3, 1]
  private static let place = "com.apple.metadata:_kMDItemUserTags", own = "ProTags"
  /// Names that Spotlight knows from other files.
  private static var others = [String]()
  private static var search: NSMetadataQuery?, watcher: NSObjectProtocol?

  /// The names of the colours in the language of the Mac. The app itself is always in English, but the tags belong to the Finder.
  private static let usual: [String] = {
    let first = (CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String])?.first ?? "en"
    switch first.prefix(2) {
    case "de": return ["", "Grau", "Grün", "Violett", "Blau", "Gelb", "Rot", "Orange"]
    case "tr": return ["", "Gri", "Yeşil", "Mor", "Mavi", "Sarı", "Kırmızı", "Turuncu"]
    case "en": return ["", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]
    default:
      let names = NSWorkspace.shared.fileLabels
      return names.count == 8 ? names : ["", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]
    }
  }()

  /// The seven colours with the names that they have on this Mac.
  static var colours: [ProTag] {
    let names = usual
    return order.map { ProTag(name: names[$0], color: $0) }
  }

  // MARK: One file

  static func of(_ url: URL) -> [ProTag] {
    let size = url.withUnsafeFileSystemRepresentation { getxattr($0!, place, nil, 0, 0, 0) }
    if size > 0 {
      var data = Data(count: size)
      let got = data.withUnsafeMutableBytes { bytes in url.withUnsafeFileSystemRepresentation { getxattr($0!, place, bytes.baseAddress, size, 0, 0) } }
      if got > 0, let list = try? PropertyListSerialization.propertyList(from: data.prefix(got), options: [], format: nil) as? [String] {
        return list.map {
          let parts = $0.components(separatedBy: "\n")
          return ProTag(name: parts[0], color: parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        }
      }
    }
    let known = colours, fresh = URL(fileURLWithPath: url.path)
    return ((try? fresh.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []).map { name in known.first { $0.isNamed(name) } ?? ProTag(name: name, color: 0) }
  }

  static func set(_ tags: [ProTag], _ url: URL) throws {
    // The system knows what else belongs to it. But it takes only names, so the colours are written behind them.
    try (url as NSURL).setResourceValue(tags.map { $0.name }, forKey: .tagNamesKey)
    guard !tags.isEmpty else { return }
    let data = try PropertyListSerialization.data(fromPropertyList: tags.map { $0.color > 0 ? "\($0.name)\n\($0.color)" : $0.name }, format: .binary, options: 0)
    let code = data.withUnsafeBytes { bytes in url.withUnsafeFileSystemRepresentation { setxattr($0!, place, bytes.baseAddress, data.count, 0, 0) } }
    if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSURLErrorKey: url]) }
  }

  static func toggle(_ tag: ProTag, _ url: URL) throws {
    let old = of(url), kept = old.filter { !$0.isNamed(tag.name) }
    try set(kept.count < old.count ? kept : old + [tag], url)
  }

  // MARK: All of them

  /// First the colours, then the ones that the Finder lists, then all others that are in use.
  static func all(near files: [URL]) -> [ProTag] {
    var list = colours
    func add(_ tag: ProTag) {
      let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { return }
      if let i = list.firstIndex(where: { $0.isNamed(name) }) {
        if list[i].color == 0 { list[i].color = tag.color }
      } else { list.append(ProTag(name: name, color: tag.color)) }
    }
    finder().forEach(add)
    let here = files.prefix(500).flatMap { of($0) }, mine = (UserDefaults.standard.array(forKey: own) as? [[String: Any]] ?? []).compactMap { one -> ProTag? in
      guard let name = one["name"] as? String else { return nil }
      return ProTag(name: name, color: one["color"] as? Int ?? 0)
    }
    for tag in (here + mine + others.map { ProTag(name: $0, color: 0) }).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { add(tag) }
    return list
  }

  /// A tag that was made here is offered again, even if no file has it any more.
  static func remember(_ tag: ProTag) {
    var list = UserDefaults.standard.array(forKey: own) as? [[String: Any]] ?? []
    list.removeAll { ($0["name"] as? String).map { tag.isNamed($0) } ?? true }
    list.append(["name": tag.name, "color": tag.color])
    UserDefaults.standard.set(Array(list.suffix(60)), forKey: own)
  }

  /// The list in the settings of the Finder.
  private static func finder() -> [ProTag] {
    var list = [ProTag]()
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/SyncedPreferences/com.apple.finder.plist")
    func dig(_ value: Any, _ depth: Int) {
      if let rows = value as? [[String: Any]] {
        for row in rows { if let name = row["n"] as? String { list.append(ProTag(name: name, color: row["l"] as? Int ?? 0)) } }
      } else if let dict = value as? [String: Any], depth < 6 { dict.values.forEach { dig($0, depth + 1) } }
    }
    if let data = try? Data(contentsOf: file), let all = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) { dig(all, 0) }
    let marked = CFPreferencesCopyAppValue("FavoriteTagNames" as CFString, "com.apple.finder" as CFString) as? [String] ?? []
    return list + marked.map { ProTag(name: $0, color: 0) }
  }

  /// Asks Spotlight once which other tags there are.
  static func look(_ done: @escaping () -> Void) {
    guard search == nil else { return }
    let query = NSMetadataQuery()
    query.predicate = NSPredicate(fromMetadataQueryString: "kMDItemUserTags == '*'")
    query.searchScopes = [NSMetadataQueryLocalComputerScope]
    search = query
    watcher = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
      query.stop()
      var names = Set<String>()
      for i in 0..<min(20000, query.resultCount) {
        ((query.result(at: i) as? NSMetadataItem)?.value(forAttribute: "kMDItemUserTags") as? [String])?.forEach { names.insert($0.components(separatedBy: "\n")[0]) }
      }
      others = Array(names)
      done()
    }
    query.start()
  }
}

// MARK: - The list under the button

private final class ProTagPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func cancelOperation(_ sender: Any?) { ProTagBox.close() }
}

private final class ProTagPlate: NSView {
  /// Where the thin line is.
  var line: CGFloat = 0
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 15, yRadius: 15)
    ProGlass.gradient([(NSColor(pro: 0x232A55, 0.9), 0), (NSColor(pro: 0x171B38, 0.92), 0.3), (NSColor(pro: 0x151937, 0.94), 1)], shape, 90)
    NSColor(white: 1, alpha: 0.32).setStroke()
    shape.stroke()
    NSColor(white: 1, alpha: 0.2).setFill()
    NSRect(x: 16, y: line, width: bounds.width - 32, height: 1).fill()
  }
}

/// A round dot in the colour of a tag. Without a colour only its rim is there.
private func drawDot(_ r: NSRect, _ paint: NSColor?, rim: Bool = false) {
  let dot = NSBezierPath(ovalIn: r)
  if let paint = paint {
    paint.setFill()
    dot.fill()
    NSColor(white: 1, alpha: 0.35).setStroke()
    let light = NSBezierPath()
    light.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: r.width / 2 - 1, startAngle: 215, endAngle: 325)
    light.stroke()
  } else {
    NSColor(white: 1, alpha: 0.7).setStroke()
    NSBezierPath(ovalIn: r.insetBy(dx: 0.75, dy: 0.75)).stroke()
  }
  guard rim else { return }
  NSColor.white.setStroke()
  let ring = NSBezierPath(ovalIn: r.insetBy(dx: -2, dy: -2))
  ring.lineWidth = 1.5
  ring.stroke()
}

private final class ProTagRow: NSView {
  let tag_: ProTag
  var on = false { didSet { needsDisplay = true } }
  var press: () -> Void = {}
  private var over = false { didSet { needsDisplay = true } }

  init(_ tag: ProTag, _ frame: NSRect) {
    tag_ = tag
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityLabel(tag.name)
    toolTip = (tag.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width > frame.width - 66 ? tag.name : nil
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
  }
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseEntered(with event: NSEvent) { over = true }
  override func mouseExited(with event: NSEvent) { over = false }
  override func mouseDown(with event: NSEvent) { window?.makeKey() }
  override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func accessibilityPerformPress() -> Bool { press(); return true }
  override func accessibilityValue() -> Any? { on ? 1 : 0 }

  override func draw(_ dirtyRect: NSRect) {
    if on || over {
      NSColor(white: 1, alpha: on ? (over ? 0.26 : 0.19) : 0.1).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 0.5), xRadius: 8, yRadius: 8).fill()
    }
    drawDot(NSRect(x: 11, y: bounds.midY - 6, width: 12, height: 12), tag_.paint)
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    let font = NSFont.systemFont(ofSize: 13, weight: on ? .semibold : .regular)
    (tag_.name as NSString).draw(in: NSRect(x: 33, y: bounds.midY - 8, width: bounds.width - 33 - (on ? 30 : 10), height: 17), withAttributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style])
    if on { ("✓" as NSString).draw(at: NSPoint(x: bounds.width - 24, y: bounds.midY - 9), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.white]) }
  }
}

/// Seven dots, or one, to choose a colour.
private final class ProTagDots: NSView {
  let colors: [Int], size: CGFloat
  var chosen = 0 { didSet { needsDisplay = true } }
  var pick: (Int) -> Void = { _ in }

  init(_ colors: [Int], size: CGFloat, _ frame: NSRect) {
    (self.colors, self.size) = (colors, size)
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(colors.count == 1 ? "Choose Color" : "Colors")
  }
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    let x = convert(event.locationInWindow, from: nil).x, i = Int(x / (bounds.width / CGFloat(colors.count)))
    if colors.indices.contains(i) { pick(colors[i]) }
  }
  override func accessibilityPerformPress() -> Bool { if let first = colors.first { pick(first) }; return true }
  override func draw(_ dirtyRect: NSRect) {
    let step = bounds.width / CGFloat(colors.count)
    for (i, color) in colors.enumerated() {
      drawDot(NSRect(x: step * (CGFloat(i) + 0.5) - size / 2, y: bounds.midY - size / 2, width: size, height: size), ProTag(name: "", color: color).paint, rim: color == chosen || colors.count == 1)
    }
  }
}

private final class ProTagList: NSView { override var isFlipped: Bool { true } }

final class ProTagBox: NSObject, NSTextFieldDelegate {
  private static var current: ProTagBox?, closed = Date.distantPast, closedFor: URL?
  private static let width: CGFloat = 252, row: CGFloat = 29
  /// The colour of the last new tag, the next one begins with it.
  private static var color = 4

  /// The window with pictures, if it was in front. Once this list is open it no longer is.
  private let picture = ProImageWindow.active, player = PlayerCore.active
  private let url: URL, files: [URL], panel: ProTagPanel, plate = ProTagPlate()
  private let scroll = NSScrollView(), list = ProTagList(), title = NSTextField(labelWithString: "")
  private let holder = NSView(), field = NSTextField()
  private var dot: ProTagDots!, dots: ProTagDots!, enter: NSButton!
  private var rows = [ProTagRow](), choosing = false, notes = [NSObjectProtocol](), mice = [Any]()
  /// The middle of its upper edge.
  private let top: NSPoint

  /// Opens the list for a file, under its button or at the top of the window. A second click closes it.
  static func toggle(_ url: URL, files: [URL], under button: NSView?, in window: NSWindow?) {
    if current != nil { close(); return }
    // The click on the button has just closed it.
    if button != nil, closedFor == url, Date().timeIntervalSince(closed) < 0.4 { return }
    var top = NSPoint(x: NSScreen.main?.visibleFrame.midX ?? 400, y: NSScreen.main?.visibleFrame.maxY ?? 800)
    if let button = button, let host = button.window {
      let r = host.convertToScreen(button.convert(button.bounds, to: nil))
      top = NSPoint(x: r.midX, y: r.minY - 7)
    } else if let window = window { top = NSPoint(x: window.frame.midX, y: window.frame.maxY - 44) }
    let box = ProTagBox(url, files, top)
    current = box
    box.open(window ?? button?.window)
  }

  static func close() {
    guard let box = current else { return }
    current = nil
    (closed, closedFor) = (Date(), box.url)
    box.notes.forEach { NotificationCenter.default.removeObserver($0) }
    box.mice.forEach { NSEvent.removeMonitor($0) }
    let parent = box.panel.parent
    parent?.removeChildWindow(box.panel)
    box.panel.orderOut(nil)
    if NSApp.isActive, NSApp.keyWindow == nil { parent?.makeKey() }
  }

  private init(_ url: URL, _ files: [URL], _ top: NSPoint) {
    (self.url, self.files, self.top) = (url, files, top)
    panel = ProTagPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
    super.init()
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.title = "Tags"
    plate.autoresizingMask = [.width, .height]
    title.font = .systemFont(ofSize: 11, weight: .medium)
    title.textColor = NSColor(white: 1, alpha: 0.75)
    title.lineBreakMode = .byTruncatingMiddle
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = list
    holder.wantsLayer = true
    holder.layer?.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
    holder.layer?.borderColor = NSColor(white: 1, alpha: 0.36).cgColor
    holder.layer?.borderWidth = 1
    holder.layer?.cornerRadius = 10
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 13)
    field.textColor = .white
    field.placeholderAttributedString = NSAttributedString(string: "New Tag …", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 1, alpha: 0.6)])
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.delegate = self
    field.setAccessibilityLabel("New Tag")
    dot = ProTagDots([Self.color], size: 14, NSRect(x: 6, y: 0, width: 28, height: 36))
    dot.pick = { [weak self] _ in self?.choosing.toggle(); self?.arrange() }
    dots = ProTagDots(ProTags.order, size: 18, .zero)
    dots.pick = { [weak self] color in
      Self.color = color
      self?.choosing = false
      self?.renewDot()
      self?.arrange()
    }
    enter = NSButton(title: "↵", target: self, action: #selector(add))
    enter.isBordered = false
    enter.wantsLayer = true
    enter.layer?.backgroundColor = NSColor.white.cgColor
    enter.layer?.cornerRadius = 7
    enter.attributedTitle = NSAttributedString(string: "↵", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor(pro: 0x15172E)])
    enter.setAccessibilityLabel("Add Tag")
    let host = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 300))
    let glass = ProGlass.frost(host.bounds.size, 15)
    glass.autoresizingMask = [.width, .height]
    plate.frame = host.bounds
    host.addSubview(glass)
    host.addSubview(plate)
    panel.contentView = host
    [title, scroll, dots, holder].forEach { plate.addSubview($0) }
    [dot, field, enter].forEach { holder.addSubview($0) }
  }

  private func open(_ window: NSWindow?) {
    refresh()
    window?.addChildWindow(panel, ordered: .above)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
    notes.append(NotificationCenter.default.addObserver(forName: .iinaFileLoaded, object: nil, queue: .main) { [weak self] _ in self?.arrange() })
    if let window = window { notes.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in Self.close() }) }
    // A click anywhere else closes it. Losing the keyboard alone does not, a message of the system can take that away.
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let mouse = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
      if let self = self, event.window !== self.panel { Self.close() }
      return event
    }) { mice.append(mouse) }
    if let mouse = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { _ in Self.close() }) { mice.append(mouse) }
    ProTags.look { [weak self] in if self != nil, Self.current === self { self?.refresh() } }
  }

  private func renewDot() {
    let old = dot!
    dot = ProTagDots([Self.color], size: 14, old.frame)
    dot.pick = old.pick
    holder.replaceSubview(old, with: dot)
  }

  /// Reads everything again.
  private func refresh() {
    let on = ProTags.of(url), all = ProTags.all(near: [url] + files), width = Self.width - 16
    rows.forEach { $0.removeFromSuperview() }
    rows = all.enumerated().map { i, tag in
      let row = ProTagRow(tag, NSRect(x: 0, y: CGFloat(i) * Self.row, width: width, height: Self.row))
      row.on = on.contains { $0.isNamed(tag.name) }
      row.press = { [weak self] in self?.press(tag) }
      list.addSubview(row)
      return row
    }
    list.frame = NSRect(x: 0, y: 0, width: width, height: CGFloat(all.count) * Self.row)
    arrange()
  }

  private func arrange() {
    // When the player is on its way with the next film, it says which one this list belongs to.
    let shown = picture != nil ? picture?.current : player.info.currentURL, away = shown?.path != url.path
    title.stringValue = url.lastPathComponent
    title.isHidden = !away
    let screen = NSScreen.screens.first { $0.frame.contains(top) } ?? NSScreen.main, area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
    let head: CGFloat = away ? 26 : 8, foot: CGFloat = 8 + 1 + 8 + (choosing ? 32 : 0) + 36 + 8
    let room = max(Self.row * 5, min(area.height * 0.72, area.height - 40) - head - foot), high = min(list.frame.height, room), w = Self.width
    title.frame = NSRect(x: 16, y: 8, width: w - 32, height: 15)
    scroll.frame = NSRect(x: 8, y: head, width: w - 16, height: high)
    var y = head + high + 8
    plate.line = y
    y += 9
    dots.isHidden = !choosing
    dots.chosen = Self.color
    if choosing { dots.frame = NSRect(x: 10, y: y - 3, width: w - 20, height: 30); y += 32 }
    holder.frame = NSRect(x: 8, y: y, width: w - 16, height: 36)
    field.frame = NSRect(x: 38, y: 9, width: w - 16 - 38 - 40, height: 18)
    enter.frame = NSRect(x: w - 16 - 32, y: 4, width: 28, height: 28)
    let size = NSSize(width: w, height: y + 36 + 8)
    var origin = NSPoint(x: top.x - w / 2, y: top.y - size.height)
    origin.x = max(area.minX + 6, min(area.maxX - w - 6, origin.x))
    origin.y = max(area.minY + 6, min(area.maxY - size.height - 6, origin.y))
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    plate.needsDisplay = true
    panel.invalidateShadow()
  }

  private func press(_ tag: ProTag) {
    do { try ProTags.toggle(tag, url) } catch { fail(error); return }
    let on = ProTags.of(url)
    rows.forEach { row in row.on = on.contains { $0.isNamed(row.tag_.name) } }
  }

  @objc private func add() {
    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { Self.close(); return }
    // One that is there already keeps its colour.
    let known = rows.first { $0.tag_.isNamed(name) }?.tag_, tag = known ?? ProTag(name: name, color: Self.color)
    do {
      let old = ProTags.of(url)
      if !old.contains(where: { $0.isNamed(name) }) { try ProTags.set(old + [tag], url) }
    } catch { fail(error); return }
    if known == nil { ProTags.remember(tag) }
    field.stringValue = ""
    refresh()
    if let row = rows.first(where: { $0.tag_.isNamed(name) }) { row.scrollToVisible(row.bounds) }
  }

  private func fail(_ error: Error) {
    Self.close()
    ProMain.later { NSApp.presentError(error) }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(NSResponder.insertNewline(_:)): add(); return true
    case #selector(NSResponder.cancelOperation(_:)): Self.close(); return true
    default: return false
    }
  }
}
