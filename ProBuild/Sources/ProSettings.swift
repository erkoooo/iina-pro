//
//  ProSettings.swift
//  IINA Pro
//
//  The own settings page, and everything of IINA that IINA Pro leaves out.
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

  static func preferences() {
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
  static var pictures: [UTType] {
    var types = [UTType]()
    for ext in ProKind.images.sorted() {
      if let type = UTType(filenameExtension: ext), type.conforms(to: .image), !type.isDynamic, !types.contains(type) { types.append(type) }
    }
    return types
  }

  static var active: Bool {
    let own = Bundle.main.bundleURL.standardizedFileURL
    return [UTType.jpeg, .png, .webP].allSatisfy { NSWorkspace.shared.urlForApplication(toOpen: $0)?.standardizedFileURL == own }
  }

  /// One type after the other, because macOS may ask.
  static func take(_ done: @escaping (Int) -> Void) {
    var rest = pictures, failed = 0
    func next() {
      guard let type = rest.popLast() else { done(failed); return }
      NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
        DispatchQueue.main.async {
          if error != nil { failed += 1 }
          next()
        }
      }
    }
    next()
  }
}

// MARK: - Page in the settings

private final class ProSkinCard: NSView {
  let skin: ProSkin
  private var over = false
  private var area: NSTrackingArea?

  init(_ skin: ProSkin) {
    self.skin = skin
    super.init(frame: NSRect(x: 0, y: 0, width: 150, height: 122))
    translatesAutoresizingMaskIntoConstraints = false
    widthAnchor.constraint(equalToConstant: 150).isActive = true
    heightAnchor.constraint(equalToConstant: 122).isActive = true
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(skin.title)
  }
  required init?(coder: NSCoder) { return nil }
  override var isFlipped: Bool { true }
  override func accessibilityPerformPress() -> Bool { ProSkin.current = skin; return true }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }
  override func mouseEntered(with event: NSEvent) { over = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { over = false; needsDisplay = true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { ProSkin.current = skin } }

  override func draw(_ dirtyRect: NSRect) {
    let box = NSRect(x: 2, y: 2, width: bounds.width - 4, height: 92), shape = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
    NSColor(pro: 0x0B0E1C).setFill()
    shape.fill()
    let film = NSRect(x: 14, y: 12, width: bounds.width - 28, height: 56), picture = NSBezierPath(roundedRect: film, xRadius: 4, yRadius: 4)
    ProGlass.gradient([(NSColor(pro: 0x5C6FA8), 0), (NSColor(pro: 0xC98F7B), 0.65), (NSColor(pro: 0x3D3350), 1)], picture, 90)
    func line(_ r: NSRect, _ colors: [NSColor]) {
      NSColor(white: 1, alpha: 0.25).setFill()
      NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
      NSGradient(colors: colors)?.draw(in: NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: r.width * 0.45, height: r.height), xRadius: 1, yRadius: 1), angle: 0)
    }
    if skin == .original {
      let bar = NSRect(x: film.midX - 38, y: film.maxY - 24, width: 76, height: 18)
      NSColor(white: 0.12, alpha: 0.85).setFill()
      NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
      ProGlass.draw(.play, NSPoint(x: bar.midX, y: bar.minY + 6), 9, .white)
      line(NSRect(x: bar.minX + 6, y: bar.maxY - 5, width: bar.width - 12, height: 2), [.white, .white])
    } else {
      let bar = NSRect(x: film.minX, y: film.maxY + 5, width: film.width, height: 12)
      ProGlass.capsule(bar, dark: skin == .dark, blurred: false)
      ProGlass.draw(.play, NSPoint(x: bar.minX + 11, y: bar.midY), 8, .white)
      line(NSRect(x: bar.minX + 22, y: bar.midY - 1, width: bar.width - 34, height: 2),
           skin == .dark ? [NSColor(pro: 0xA98BFF), NSColor(pro: 0x4FD5F3)] : [.white, .white])
    }
    let on = ProSkin.current == skin
    if on || over {
      let ring = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
      ring.lineWidth = on ? 3 : 1.5
      (on ? NSColor(pro: 0x6E9BFF) : NSColor.secondaryLabelColor).setStroke()
      ring.stroke()
    }
    ProGlass.text((on ? "✓ " : "") + skin.title, NSRect(x: 0, y: 97, width: bounds.width, height: 20), .systemFont(ofSize: 12, weight: on ? .semibold : .regular),
                  .labelColor, .center)
  }
}

final class ProSettingsController: NSViewController, PreferenceWindowEmbeddable {
  var preferenceTabTitle: String { "IINA Pro" }
  var preferenceTabImage: NSImage { NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: nil) ?? NSImage() }
  private let state = NSTextField(wrappingLabelWithString: "")
  private let button = NSButton(title: "Alle Bilder mit IINA Pro öffnen", target: nil, action: nil)
  private let space = NSTextField(wrappingLabelWithString: "")
  private var cards = [ProSkinCard]()
  private var observer: NSObjectProtocol?

  init() { super.init(nibName: nil, bundle: nil) }
  required init?(coder: NSCoder) { return nil }

  override func loadView() {
    func head(_ text: String) -> NSTextField {
      let l = NSTextField(labelWithString: text)
      l.font = .boldSystemFont(ofSize: 13)
      return l
    }
    func small(_ text: String) -> NSTextField {
      let l = NSTextField(wrappingLabelWithString: text)
      l.font = .systemFont(ofSize: 12)
      l.textColor = .secondaryLabelColor
      return l
    }
    cards = ProSkin.allCases.map { ProSkinCard($0) }
    let row = NSStackView(views: cards)
    row.spacing = 12
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(takePictures)
    for l in [state, space] { l.font = .systemFont(ofSize: 12); l.textColor = .secondaryLabelColor }
    let stack = NSStackView(views: [
      head("Leiste"), row, small("Wechseln geht auch mit einem Rechtsklick auf die Leiste."), NSBox.horizontalLine(),
      head("Bilder"), button, state, NSBox.horizontalLine(),
      head("Gespeicherte Prompts"), space
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 20, right: 4)
    for line in stack.arrangedSubviews where line is NSBox { line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -8).isActive = true }
    stack.translatesAutoresizingMaskIntoConstraints = false
    view = stack
    observer = NotificationCenter.default.addObserver(forName: .proSkinChanged, object: nil, queue: .main) { [weak self] _ in self?.cards.forEach { $0.needsDisplay = true } }
  }

  override func viewWillAppear() {
    super.viewWillAppear()
    refresh()
  }

  private func refresh() {
    state.stringValue = ProDefaults.active ? "Doppelklick auf ein Bild öffnet IINA Pro."
      : "JPG, PNG, WebP, HEIC, GIF und alle anderen Bildformate öffnen sich danach per Doppelklick mit IINA Pro. macOS fragt dabei vielleicht nach."
    if let store = ProPrompts.shared.store {
      space.stringValue = "\(store.all.count) Prompts, " + ByteCountFormatter.string(fromByteCount: store.bytes, countStyle: .file)
        + ". Sie liegen verschlüsselt im Datenordner von IINA Pro auf diesem Mac."
    }
  }

  @objc private func takePictures() {
    button.isEnabled = false
    ProDefaults.take { [weak self] failed in
      self?.button.isEnabled = true
      self?.refresh()
      ProToast.show(ProDefaults.active ? "Bilder öffnen sich jetzt mit IINA Pro" : "macOS hat es nicht erlaubt (\(failed) Formate)", over: self?.view.window,
                    good: ProDefaults.active, check: ProDefaults.active)
    }
  }
}
