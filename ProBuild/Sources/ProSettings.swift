//
//  ProSettings.swift
//  IINA Pro
//
//  The own pages in the settings, and everything of IINA that IINA Pro leaves out.
//

import Cocoa
import UniformTypeIdentifiers

enum ProTrim {
  static var subtitles: Bool { false }
  static var musicMode: Bool { false }
  static let buttons: [Preference.ToolBarButton] = [.musicMode, .subTrack, .plugins]

  /// Key bindings for functions that do not exist any more.
  static func gone(_ action: String) -> Bool {
    let words = action.lowercased().split(separator: " ")
    guard let first = words.first, first != "screenshot" else { return false }
    return action.contains("toggle-music-mode") || action.contains("online-subs") || action.contains("downloaded-sub")
      || words.contains { $0 == "sub" || $0 == "sid" || $0.hasPrefix("sub-") || $0.hasPrefix("secondary-s") }
  }

  /// Keys that nobody needs here. Only with the job that IINA gave them, somebody may have put something else on them.
  static func dropped(_ key: String, _ action: String) -> Bool {
    let words = action.lowercased().split(separator: " ").map(String.init), one = words.first ?? "", two = words.count > 1 ? words[1] : ""
    if two == "audio-delay" { return ["add", "set"].contains(one) && "()_".contains(where: { key.hasSuffix(String($0)) }) }
    switch key {
    case "q", "Q": return one.hasPrefix("quit")
    case "p", "P": return one == "cycle" && two == "pause"
    case "E": return one == "cycle" && two == "edition"
    default: break
    }
    if one == "cycle", two == "video", key.contains("Meta") { return true }
    if one == "seek", ["600", "-600", "+600"].contains(two) { return key.contains("PG") }
    return one == "multiply" && two == "speed" && key.contains("Alt+") && key.contains("Meta+")
  }

  static func preferences() {
    let d = UserDefaults.standard
    // The wheel changes the size of the window from now on. Who wants something else can choose it in the settings again.
    if !d.bool(forKey: "ProWheelIsSize") {
      d.set(true, forKey: "ProWheelIsSize")
      d.set(Preference.ScrollAction.windowSize.rawValue, forKey: Preference.Key.verticalScrollAction.rawValue)
    }
    let off: [Preference.Key] = [.recordPlaybackHistory, .recordRecentFiles, .trackAllFilesInRecentOpenMenu, .enableThumbnailPreview,
                                 .autoSwitchToMusicMode, .playlistShowMetadataInMusicMode, .autoSearchOnlineSub, .receiveBetaUpdate, .iinaEnablePluginSystem]
    off.forEach { UserDefaults.standard.set(false, forKey: $0.rawValue) }
    UserDefaults.standard.set(Preference.IINAAutoLoadAction.disabled.rawValue, forKey: Preference.Key.subAutoLoadIINA.rawValue)
  }

  /// Lists and pictures that IINA kept readable on the disk.
  static func clean() {
    NSDocumentController.shared.clearRecentDocuments(nil)
    UserDefaults.standard.removeObject(forKey: Preference.Key.recentDocuments.rawValue)
    let history = Utility.playbackHistoryURL, thumbs = Utility.thumbnailCacheURL
    DispatchQueue.global(qos: .utility).async {
      let fm = FileManager.default
      try? fm.removeItem(at: history)
      // What older versions had learned about intros.
      if let id = Bundle.main.bundleIdentifier {
        try? fm.removeItem(at: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(id).appendingPathComponent("openings"))
      }
      for file in (try? fm.contentsOfDirectory(at: thumbs, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: file) }
    }
  }

  static func menus() {
    guard let main = NSApp.mainMenu else { return }
    for item in main.items.first?.submenu?.items ?? [] where item.title.contains("IINA") && !item.title.contains("IINA Pro") {
      item.title = item.title.replacingOccurrences(of: "IINA", with: "IINA Pro")
    }
    func walk(_ menu: NSMenu) {
      for item in menu.items {
        let action = item.action.map { NSStringFromSelector($0) } ?? ""
        let recent = item.submenu?.items.contains { $0.action.map { NSStringFromSelector($0) } == "clearRecentDocuments:" } ?? false
        if recent || ["showHistoryWindow:", "checkForUpdates:", "showHighlights:"].contains(action) { hide(item) }
        if ["showVideoFilterWindow:", "showAudioFilterWindow:", "showLogWindow:"].contains(action) { item.keyEquivalent = "" }
        if let sub = item.submenu { walk(sub) }
      }
    }
    walk(main)
    if let sub = AppDelegate.shared.menuController?.subMenu { main.items.filter { $0.submenu === sub }.forEach { hide($0) } }
  }

  private static func hide(_ item: NSMenuItem) {
    item.isHidden = true
    item.keyEquivalent = ""
  }

  /// Hides the controls of a settings page that are bound to the given values.
  static func hide(_ view: NSView, _ paths: [String]) {
    for sub in view.subviews {
      let path = sub.infoForBinding(.value)?[.observedKeyPath] as? String
      if let path = path, paths.contains(path) { sub.isHidden = true } else { hide(sub, paths) }
    }
  }
}

// MARK: - Opening pictures by double click

enum ProDefaults {
  /// Since macOS 26.4 the system asks before every single format is changed.
  static var asks: Bool {
    if #available(macOS 26.4, *) { return true }
    return false
  }

  /// The formats that matter every day.
  static var common: [UTType] { types(["jpg", "png", "webp", "heic", "gif"]) }
  static var rare: [UTType] {
    let first = common
    return types(ProKind.images.sorted()).filter { !first.contains($0) }
  }

  private static func types(_ names: [String]) -> [UTType] {
    var result = [UTType]()
    for ext in names {
      if let type = UTType(filenameExtension: ext), type.conforms(to: .image), !type.isDynamic, !result.contains(type) { result.append(type) }
    }
    return result
  }

  static func own(_ type: UTType) -> Bool {
    NSWorkspace.shared.urlForApplication(toOpen: type)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
  }
  static var active: Bool { common.allSatisfy(own) }

  /// One format after the other. `done` tells how many macOS refused; where it asks, a "no" ends the whole thing.
  static func take(_ types: [UTType], step: @escaping (Int, UTType) -> Void, done: @escaping (Int) -> Void) {
    var refused = 0
    func next(_ i: Int) {
      guard types.indices.contains(i), refused == 0 || !asks else { done(refused); return }
      step(i, types[i])
      NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: types[i]) { error in
        DispatchQueue.main.async {
          if error != nil { refused += 1 }
          next(i + 1)
        }
      }
    }
    next(0)
  }
}

// MARK: - Page in the settings

/// Everything in these pages is built from the same few pieces: a heading, a box with lines, and on each line a switch, a button or a slider.
class ProPrefPage: NSViewController, PreferenceWindowEmbeddable {
  enum Kind: Int, CaseIterable { case playback, bar, memory, folders, tools, images }
  static let kinds: [ProPrefPage] = [ProPlaybackPage(), ProBarPage(), ProMemoryPage(), ProFoldersPage(), ProToolsPage(), ProImagesPage()]

  var name: String { "" }
  var sign: String { "gear" }
  var preferenceTabTitle: String { name }
  var preferenceTabImage: NSImage {
    let image = NSImage(systemSymbolName: sign, accessibilityDescription: nil) ?? NSImage()
    return image.withSymbolConfiguration(.init(pointSize: 18, weight: .bold)) ?? image
  }

  private let stack = NSStackView()
  private var updates = [() -> Void]()

  init() { super.init(nibName: nil, bundle: nil) }
  required init?(coder: NSCoder) { return nil }

  override func loadView() {
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
    stack.translatesAutoresizingMaskIntoConstraints = false
    view = stack
    build()
  }
  func build() {}

  override func viewWillAppear() {
    super.viewWillAppear()
    refresh()
  }
  func refresh() { updates.forEach { $0() } }

  // MARK: Pieces

  static func label(_ text: String, _ size: CGFloat = 13, _ color: NSColor = .labelColor, bold: Bool = false) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: text)
    l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    l.textColor = color
    l.isSelectable = false
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return l
  }

  /// A heading and below it a box with these lines.
  func box(_ title: String, _ rows: [NSView], note: String? = nil) {
    let head = Self.label(title, 13, .labelColor, bold: true)
    if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(20, after: last) }
    stack.addArrangedSubview(head)
    let frame = NSBox(), lines = NSStackView()
    frame.boxType = .custom
    frame.cornerRadius = 10
    frame.borderWidth = 0.5
    frame.borderColor = .separatorColor
    frame.fillColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.045) : NSColor(white: 0, alpha: 0.022) }
    frame.contentViewMargins = .zero
    frame.titlePosition = .noTitle
    lines.orientation = .vertical
    lines.alignment = .leading
    lines.spacing = 0
    for (i, row) in rows.enumerated() {
      if i > 0 {
        let line = NSBox()
        line.boxType = .custom
        line.borderWidth = 0
        line.fillColor = .separatorColor
        lines.addArrangedSubview(line)
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        line.leadingAnchor.constraint(equalTo: lines.leadingAnchor, constant: 14).isActive = true
        line.trailingAnchor.constraint(equalTo: lines.trailingAnchor).isActive = true
      }
      lines.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: lines.widthAnchor).isActive = true
    }
    lines.translatesAutoresizingMaskIntoConstraints = false
    frame.contentView?.addSubview(lines)
    if let inner = frame.contentView {
      NSLayoutConstraint.activate([lines.leadingAnchor.constraint(equalTo: inner.leadingAnchor), lines.trailingAnchor.constraint(equalTo: inner.trailingAnchor),
                                   lines.topAnchor.constraint(equalTo: inner.topAnchor), lines.bottomAnchor.constraint(equalTo: inner.bottomAnchor)])
    }
    stack.addArrangedSubview(frame)
    frame.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    if let note = note {
      let small = Self.label(note, 11, .secondaryLabelColor)
      stack.addArrangedSubview(small)
      small.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -8).isActive = true
    }
  }

  /// A line: the words on the left, whatever belongs to them on the right.
  func row(_ title: String, _ note: String? = nil, _ controls: [NSView] = []) -> NSView {
    let words = NSStackView(views: [Self.label(title)])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    if let note = note { words.addArrangedSubview(Self.label(note, 11, .secondaryLabelColor)) }
    let line = NSStackView(views: [words] + controls)
    line.orientation = .horizontal
    line.alignment = .centerY
    line.distribution = .fill
    line.spacing = 10
    line.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    words.setHuggingPriority(.defaultLow, for: .horizontal)
    controls.forEach { $0.setContentHuggingPriority(.required, for: .horizontal); $0.setContentCompressionResistancePriority(.required, for: .horizontal) }
    line.heightAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
    return line
  }

  func toggle(_ title: String, _ note: String? = nil, key: String? = nil, _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> NSView {
    let button = ProSwitch(set)
    button.setAccessibilityLabel(title)
    updates.append { [weak button] in button?.state = get() ? .on : .off }
    var parts = [NSView]()
    if let key = key {
      let l = Self.label(key, 12, .secondaryLabelColor)
      l.alignment = .right
      parts.append(l)
    }
    return row(title, note, parts + [button])
  }

  func option(_ option: ProOption, _ title: String? = nil, _ note: String? = nil) -> NSView {
    toggle(title ?? option.title, note, { option.enabled }) { ProSessions.shared.set(option, $0) }
  }

  func button(_ title: String, _ work: @escaping () -> Void) -> ProPress { ProPress(title, work) }

  /// Runs each time the page comes up.
  func always(_ work: @escaping () -> Void) { updates.append(work) }
}

final class ProSwitch: NSSwitch {
  private let work: (Bool) -> Void
  init(_ work: @escaping (Bool) -> Void) {
    self.work = work
    super.init(frame: .zero)
    controlSize = .small
    target = self
    action = #selector(turn)
  }
  required init?(coder: NSCoder) { return nil }
  @objc private func turn() { work(state == .on) }
}

final class ProPress: NSButton {
  private let work: () -> Void
  init(_ title: String, _ work: @escaping () -> Void) {
    self.work = work
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .rounded
    target = self
    action = #selector(press)
  }
  required init?(coder: NSCoder) { return nil }
  @objc private func press() { work() }
}

final class ProSlide: NSSlider {
  private let work: (Double) -> Void
  init(_ work: @escaping (Double) -> Void) {
    self.work = work
    super.init(frame: .zero)
    minValue = 0
    maxValue = 100
    isContinuous = true
    target = self
    action = #selector(slide)
    widthAnchor.constraint(equalToConstant: 150).isActive = true
  }
  required init?(coder: NSCoder) { return nil }
  @objc private func slide() { work(doubleValue) }
}

// MARK: Playback

final class ProPlaybackPage: ProPrefPage {
  override var name: String { "Playback" }
  override var sign: String { "play.fill" }
  override func build() {
    let version = ProPrefPage.label("", 12, .secondaryLabelColor), letter = ProPrefPage.label("", 12, .secondaryLabelColor)
    func write() {
      version.stringValue = ProLinks.version ?? ""
      letter.stringValue = (UserDefaults.standard.string(forKey: "ProLoopKey") ?? "l").uppercased()
    }
    always { write() }
    box("Videos", [option(.wrap), row("Key for the A/B Loop", nil, [letter, button("Change …") { ProSessions.shared.changeLoopKey(); write() }])])
    box("Windows", [option(.adapt), option(.gap), option(.groups, nil, "⌘A plays or pauses all videos, ⌘\u{C4} starts all of them at 00:00")])
    box("Links", [row("yt-dlp", "Plays videos from copied addresses", [version, button("Update Now") { ProSessions.shared.renewLinks() }])])
  }
}

// MARK: Bar

private final class ProSkinCard: NSView {
  let skin: ProSkin
  init(_ skin: ProSkin) {
    self.skin = skin
    super.init(frame: NSRect(x: 0, y: 0, width: 128, height: 76))
    translatesAutoresizingMaskIntoConstraints = false
    widthAnchor.constraint(equalToConstant: 128).isActive = true
    heightAnchor.constraint(equalToConstant: 76).isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(skin.title)
  }
  required init?(coder: NSCoder) { return nil }
  override var isFlipped: Bool { true }
  override func accessibilityPerformPress() -> Bool { ProSkin.current = skin; return true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { ProSkin.current = skin } }

  override func draw(_ dirtyRect: NSRect) {
    let box = bounds.insetBy(dx: 2, dy: 2), shape = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
    NSColor(pro: 0x0B0E1C).setFill()
    shape.fill()
    let below = skin == .light || skin == .dark, film = NSRect(x: 9, y: 8, width: bounds.width - 18, height: below ? 43 : 60)
    ProGlass.gradient([(NSColor(pro: 0x5C6FA8), 0), (NSColor(pro: 0xC98F7B), 0.65), (NSColor(pro: 0x3D3350), 1)], NSBezierPath(roundedRect: film, xRadius: 4, yRadius: 4), 90)
    func line(_ r: NSRect, _ colors: [NSColor], _ part: CGFloat = 0.45) {
      NSColor(white: 1, alpha: 0.25).setFill()
      NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
      NSGradient(colors: colors)?.draw(in: NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: r.width * part, height: r.height), xRadius: r.height / 2, yRadius: r.height / 2), angle: 0)
    }
    // The bar as strong as it is set.
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.saveGState()
    c.setAlpha(skin.opacity)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    switch skin {
    case .original:
      let bar = NSRect(x: film.midX - 36, y: film.maxY - 24, width: 72, height: 18)
      NSColor(white: 0.13, alpha: 0.92).setFill()
      NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
      ProGlass.draw(.play, NSPoint(x: bar.midX, y: bar.minY + 6), 9, .white)
      line(NSRect(x: bar.minX + 6, y: bar.maxY - 5, width: bar.width - 12, height: 2), [.white, .white])
    case .quick:
      let bar = NSRect(x: film.midX - 44, y: film.maxY - 28, width: 88, height: 22)
      NSColor(pro: 0x1E2026, 0.86).setFill()
      NSBezierPath(roundedRect: bar, xRadius: 6, yRadius: 6).fill()
      ProGlass.draw(.play, NSPoint(x: bar.midX, y: bar.minY + 7), 9, NSColor(white: 0.85, alpha: 1))
      for (x, back) in [(bar.midX - 11, true), (bar.midX + 11, false)] { ProGlass.draw(.next, NSPoint(x: x, y: bar.minY + 7), 6.5, NSColor(white: 0.85, alpha: 1), mirror: back) }
      line(NSRect(x: bar.minX + 7, y: bar.minY + 6, width: 17, height: 2), [.lightGray, .lightGray], 0.7)
      let r = NSRect(x: bar.minX + 9, y: bar.maxY - 7, width: bar.width - 18, height: 2)
      line(r, [.lightGray, .lightGray])
      NSColor.white.setFill()
      NSBezierPath(roundedRect: NSRect(x: r.minX + r.width * 0.45 - 3, y: r.midY - 2.5, width: 6, height: 5), xRadius: 2.4, yRadius: 2.4).fill()
    default:
      let bar = NSRect(x: film.minX, y: film.maxY + 5, width: film.width, height: 12)
      ProGlass.capsule(bar, dark: skin == .dark)
      ProGlass.draw(.play, NSPoint(x: bar.minX + 10, y: bar.midY), 8, .white)
      line(NSRect(x: bar.minX + 20, y: bar.midY - 1, width: bar.width - 30, height: 2), skin == .dark ? [NSColor(pro: 0xA98BFF), NSColor(pro: 0x4FD5F3)] : [.white, .white])
    }
    c.endTransparencyLayer()
    c.restoreGState()
    if ProSkin.current == skin {
      let ring = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: 7.5, yRadius: 7.5)
      ring.lineWidth = 2.5
      NSColor.controlAccentColor.setStroke()
      ring.stroke()
    }
  }
}

final class ProBarPage: ProPrefPage {
  override var name: String { "Bar" }
  override var sign: String { "slider.horizontal.below.rectangle" }
  private var cards = [ProSkinCard](), dots = [ProSkin: NSButton](), slides = [ProSkin: ProSlide](), numbers = [ProSkin: NSTextField]()
  private var watchers = [NSObjectProtocol]()

  override func build() {
    var rows = [NSView]()
    for skin in ProSkin.allCases {
      let dot = NSButton(radioButtonWithTitle: skin.title, target: self, action: #selector(choose(_:)))
      dot.tag = skin.rawValue
      let card = ProSkinCard(skin), number = ProPrefPage.label("", 12, .secondaryLabelColor)
      number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
      number.alignment = .right
      number.widthAnchor.constraint(equalToConstant: 42).isActive = true
      let slide = ProSlide { skin.opacity = CGFloat($0 / 100) }
      slide.setAccessibilityLabel("Opacity of \(skin.title)")
      let line = NSStackView(views: [slide, number]), opacity = NSStackView(views: [ProPrefPage.label("Opacity", 11, .secondaryLabelColor), line])
      line.spacing = 6
      opacity.orientation = .vertical
      opacity.alignment = .leading
      opacity.spacing = 3
      let rest = NSView(), row = NSStackView(views: [dot, card, rest, opacity])
      row.spacing = 14
      row.alignment = .centerY
      row.distribution = .fill
      row.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)
      dot.widthAnchor.constraint(equalToConstant: 152).isActive = true
      rest.setContentHuggingPriority(.init(1), for: .horizontal)
      opacity.setHuggingPriority(.required, for: .horizontal)
      cards.append(card)
      (dots[skin], slides[skin], numbers[skin]) = (dot, slide, number)
      rows.append(row)
    }
    box("Bar", rows, note: "IINA Original and Original QuickTime lie on the picture, the other two below it. You can also change the bar with a right-click on it. 100 % is as it is made, 0 % can’t be seen.")
    box("Upper Edge", [
      toggle("Buttons Finder, Tags, Move, Copy and Trash", "They come as soon as the mouse is on their place", { !ProOption.disableBar.enabled }) { ProSessions.shared.set(.disableBar, !$0) },
      option(.position)
    ])
    for name in [Notification.Name.proSkinChanged, .proOpacityChanged] {
      watchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.show() })
    }
    always { [weak self] in self?.show() }
  }

  private func show() {
    for (skin, dot) in dots { dot.state = skin == ProSkin.current ? .on : .off }
    for (skin, slide) in slides {
      let value = Double(skin.opacity * 100).rounded()
      if abs(slide.doubleValue - value) >= 1 { slide.doubleValue = value }
      numbers[skin]?.stringValue = "\(Int(value)) %"
    }
    cards.forEach { $0.needsDisplay = true }
  }
  @objc private func choose(_ dot: NSButton) { ProSkin.current = ProSkin(rawValue: dot.tag) ?? .light }
}

// MARK: Memory

final class ProMemoryPage: ProPrefPage {
  override var name: String { "Memory" }
  override var sign: String { "clock.arrow.circlepath" }
  override func build() {
    box("Every Video", [option(.remember), option(.rememberView), option(.rememberSound), option(.rememberTracks), option(.resumeTime)],
        note: "The first switch counts for all the others.")
    box("Sessions", [option(.autoRestore), option(.rememberList)])
    box("Delete", [
      row("Saved File Data", "Also deletes the A/B clips. Named sessions are kept", [button("Delete …") { ProSessions.shared.clearMemory() }]),
      row("Automatic Session", "Also turns off that it opens again", [button("Delete …") { [weak self] in ProSessions.shared.clearLast(); self?.refresh() }])
    ])
  }
}

// MARK: Folders

final class ProFoldersPage: ProPrefPage {
  override var name: String { "Folders" }
  override var sign: String { "folder.fill" }
  override func build() {
    box("Opening", [option(.recursive), option(.monitor)])
    box("Afterwards", [option(.advanceMove), option(.advanceCopy), option(.advanceTrash)])
    let sort = ProSortList(420)
    let row = NSStackView(views: [sort.view])
    row.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
    box("Quick Sort", [row])
    always { sort.refresh() }
  }
}

// MARK: Tools

final class ProToolsPage: ProPrefPage {
  override var name: String { "Tools" }
  override var sign: String { "wrench.and.screwdriver.fill" }
  override func build() {
    for group in ProTool.Group.allCases {
      box(group.rawValue, group.tools.map { tool in toggle(tool.title, key: tool.key?.text, { tool.on }) { tool.on = $0 } },
          note: group == .keys ? "A key that is switched off does nothing." : group == ProTool.Group.menu.last ? "What is switched off is gone from the menu “Tools”, and so is its shortcut." : nil)
    }
  }
}

// MARK: Images

final class ProImagesPage: ProPrefPage {
  override var name: String { "Images" }
  override var sign: String { "photo.fill" }
  private let state = ProPrefPage.label("", 11, .secondaryLabelColor), space = ProPrefPage.label("", 11, .secondaryLabelColor)
  private lazy var opener = button("Open All Images with IINA Pro") { [weak self] in self?.takePictures() }

  override func build() {
    func words(_ views: [NSView]) -> NSView {
      let s = NSStackView(views: views)
      s.orientation = .vertical
      s.alignment = .leading
      s.spacing = 8
      s.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
      return s
    }
    box("Double-Click", [words([opener, state])])
    box("Saved Prompts", [words([space])])
  }

  override func refresh() {
    super.refresh()
    let asks = ProDefaults.asks ? " macOS asks once for every format. Click the button with “IINA Pro” each time." : ""
    state.stringValue = ProDefaults.active ? "Double-clicking an image opens IINA Pro."
      : "JPG, PNG, WebP, HEIC and GIF then open with IINA Pro by double-click, the rare formats too if you like." + asks
    if let store = ProPrompts.shared.store {
      space.stringValue = "\(store.all.count) prompts, " + ByteCountFormatter.string(fromByteCount: store.bytes, countStyle: .file)
        + ". They are stored encrypted in the data folder of IINA Pro on this Mac."
    }
  }

  private func takePictures() {
    // Where macOS stays silent everything goes at once.
    let first = (ProDefaults.asks ? ProDefaults.common : ProDefaults.common + ProDefaults.rare).filter { !ProDefaults.own($0) }
    take(first) { [weak self] in self?.offerRare() }
  }

  private var round = 0

  private func take(_ types: [UTType], then: @escaping () -> Void) {
    guard !types.isEmpty else { then(); return }
    opener.isEnabled = false
    round += 1
    let mine = round
    ProDefaults.take(types, step: { [weak self] i, type in
      guard ProDefaults.asks, self?.round == mine else { return }
      // If the question of macOS never comes, the button must not stay grey.
      DispatchQueue.main.asyncAfter(deadline: .now() + 25) { if self?.round == mine { self?.opener.isEnabled = true } }
      let name = type.preferredFilenameExtension?.uppercased() ?? type.identifier
      self?.state.stringValue = "\(name), \(i + 1) of \(types.count): in the question from macOS, click the button with “IINA Pro”."
    }) { [weak self] refused in
      guard let self = self, self.round == mine else { return }
      self.round += 1
      self.opener.isEnabled = true
      self.refresh()
      // A few rare formats belong to macOS itself, they do not spoil the rest.
      if refused == 0 || !ProDefaults.asks && ProDefaults.active { then() } else {
        ProToast.show(ProDefaults.asks ? "Cancelled. You can go on at any time." : "macOS did not allow it", over: self.view.window, good: false)
      }
    }
  }

  private func offerRare() {
    guard ProDefaults.active else {
      ProToast.show("Not all formats were changed", over: view.window, good: false)
      return
    }
    let rest = ProDefaults.rare.filter { !ProDefaults.own($0) }
    guard ProDefaults.asks, !rest.isEmpty else {
      ProToast.show("Images now open with IINA Pro", over: view.window, check: true)
      return
    }
    ProMain.later { [weak self] in
      let alert = NSAlert()
      alert.messageText = "JPG, PNG, WebP, HEIC and GIF now open with IINA Pro."
      alert.informativeText = "There are \(rest.count) more rare formats, for example TIFF, BMP or PSD. macOS asks each time there too."
      alert.addButton(withTitle: "Done").keyEquivalent = "\u{1b}"
      alert.addButton(withTitle: "The Rare Ones Too")
      guard alert.runModal() == .alertSecondButtonReturn else { return }
      self?.take(rest) { ProToast.show("All image formats open with IINA Pro", over: self?.view.window, check: true) }
    }
  }
}
