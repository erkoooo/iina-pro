//
//  ProSort.swift
//  IINA Pro
//
//  Quick Sort: the keys 1 to 9 send the clip to a folder and go on with the next one.
//

import Cocoa

enum ProSort {
  private static let folders = "IINAPro.sortFolders"
  /// Moving to another disk takes a while. One after the other, and the app only quits when all of them are there.
  static let queue = DispatchQueue(label: "local.iinapro.sort", qos: .userInitiated)

  static var on: Bool {
    // With a folder for one of the keys it works, until somebody turns it off.
    get { UserDefaults.standard.object(forKey: "IINAPro.sort") as? Bool ?? !(UserDefaults.standard.dictionary(forKey: folders) ?? [:]).isEmpty }
    set {
      UserDefaults.standard.set(newValue, forKey: "IINAPro.sort")
      ProSortList.refresh()
    }
  }
  static var copies: Bool {
    get { UserDefaults.standard.bool(forKey: "IINAPro.sortCopies") }
    set { UserDefaults.standard.set(newValue, forKey: "IINAPro.sortCopies") }
  }

  /// The folder of a key, also if it has got another name or place since then.
  static func folder(_ n: Int) -> URL? {
    guard let one = (UserDefaults.standard.dictionary(forKey: folders) ?? [:])["\(n)"] as? [String: Any], let path = one["path"] as? String else { return nil }
    let url = URL(fileURLWithPath: path, isDirectory: true)
    if isThere(url) { return url }
    var stale = false
    if let mark = one["mark"] as? Data, let now = try? URL(resolvingBookmarkData: mark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
       isThere(now), !now.path.contains("/.Trash") {
      set(n, now)
      return now
    }
    return url
  }

  static func set(_ n: Int, _ url: URL?) {
    var all = UserDefaults.standard.dictionary(forKey: folders) ?? [:]
    if let url = url {
      var one: [String: Any] = ["path": url.standardizedFileURL.path]
      if let mark = try? url.bookmarkData() { one["mark"] = mark }
      all["\(n)"] = one
    } else { all["\(n)"] = nil }
    UserDefaults.standard.set(all, forKey: folders)
  }

  static func isThere(_ url: URL) -> Bool {
    var dir: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
  }

  /// 1 to 9 if this key is meant for sorting.
  static func digit(_ event: NSEvent) -> Int? {
    guard on, event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
          let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n) else { return nil }
    return n
  }

  /// A name that is still free there. Nothing is ever replaced.
  static func free(_ name: String, in folder: URL) -> URL {
    let first = folder.appendingPathComponent(name), base = first.deletingPathExtension().lastPathComponent, ext = first.pathExtension
    var url = first, number = 2
    while (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil {
      url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
      number += 1
    }
    return url
  }
}

// MARK: - The nine folders

/// The switch, the choice between moving and copying and the nine folders. They are in their own window and in the settings.
final class ProSortList: NSObject {
  private static let all = NSHashTable<ProSortList>.weakObjects()
  static func refresh() { all.allObjects.forEach { $0.refresh() } }

  let view = NSStackView()
  private let toggle = NSSwitch(), kind = NSSegmentedControl(labels: ["Move", "Copy"], trackingMode: .selectOne, target: nil, action: nil)
  private var rows = [(folder: NSButton, clear: NSButton)]()

  /// `width` of a line with its number and its cross.
  init(_ width: CGFloat) {
    super.init()
    Self.all.add(self)
    func text(_ words: String, _ size: CGFloat, _ color: NSColor, bold: Bool = false) -> NSTextField {
      let l = NSTextField(wrappingLabelWithString: words)
      l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
      l.textColor = color
      l.isSelectable = false
      return l
    }
    func line(_ views: [NSView], _ space: CGFloat) -> NSStackView {
      let s = NSStackView(views: views)
      s.spacing = space
      s.alignment = .centerY
      return s
    }
    toggle.target = self
    toggle.action = #selector(turn)
    toggle.setAccessibilityLabel("Sort with the keys 1 to 9")
    kind.target = self
    kind.action = #selector(choose)
    let list = NSStackView()
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 6
    for n in 1...9 {
      let number = NSTextField(labelWithString: "\(n)")
      number.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
      number.alignment = .center
      number.widthAnchor.constraint(equalToConstant: 22).isActive = true
      let folder = NSButton(title: "", target: self, action: #selector(pick(_:)))
      folder.tag = n
      folder.bezelStyle = .regularSquare
      folder.imagePosition = .imageLeading
      folder.alignment = .left
      folder.lineBreakMode = .byTruncatingMiddle
      folder.widthAnchor.constraint(equalToConstant: width - 56).isActive = true
      folder.heightAnchor.constraint(equalToConstant: 30).isActive = true
      let clear = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Empty key \(n)") ?? NSImage(), target: self, action: #selector(empty(_:)))
      clear.tag = n
      clear.isBordered = false
      clear.widthAnchor.constraint(equalToConstant: 18).isActive = true
      clear.contentTintColor = .tertiaryLabelColor
      clear.toolTip = "Empty this key"
      rows.append((folder, clear))
      list.addArrangedSubview(line([number, folder, clear], 8))
    }
    let help = text("Press a number while a clip plays: it goes to that folder, the next clip starts and the edge lights up in the colour of your folders. ⌘Z brings the last one back.", 12, .secondaryLabelColor)
    help.widthAnchor.constraint(equalToConstant: width).isActive = true
    for part in [line([toggle, text("Sort with the keys 1 to 9", 13, .labelColor, bold: true)], 10), kind, list, help] { view.addArrangedSubview(part) }
    view.orientation = .vertical
    view.alignment = .leading
    view.spacing = 14
  }

  func refresh() {
    toggle.state = ProSort.on ? .on : .off
    kind.selectedSegment = ProSort.copies ? 1 : 0
    for (i, row) in rows.enumerated() {
      guard let url = ProSort.folder(i + 1) else {
        row.folder.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
        row.folder.attributedTitle = NSAttributedString(string: "  Empty, click to choose a folder", attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 13)])
        row.folder.toolTip = nil
        // It keeps its room, so the rows never move.
        row.clear.alphaValue = 0
        row.clear.isEnabled = false
        continue
      }
      let there = ProSort.isThere(url), icon = NSWorkspace.shared.icon(forFile: url.path)
      icon.size = NSSize(width: 18, height: 18)
      row.folder.image = there ? icon : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
      let title = NSMutableAttributedString(string: "  " + url.lastPathComponent, attributes: [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
      title.append(NSAttributedString(string: there ? "   " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath : "   not available",
                                      attributes: [.foregroundColor: NSColor.tertiaryLabelColor, .font: NSFont.systemFont(ofSize: 11)]))
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingMiddle
      title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
      row.folder.attributedTitle = title
      row.folder.toolTip = url.path
      row.clear.alphaValue = 1
      row.clear.isEnabled = true
    }
  }

  @objc private func turn() { ProSort.on = toggle.state == .on }
  @objc private func choose() { ProSort.copies = kind.selectedSegment == 1; Self.refresh() }
  @objc private func empty(_ button: NSButton) { ProSort.set(button.tag, nil); Self.refresh() }

  @objc private func pick(_ button: NSButton) {
    let n = button.tag, panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.message = "Folder for the key \(n)"
    panel.prompt = "Choose"
    if let old = ProSort.folder(n), ProSort.isThere(old) { panel.directoryURL = old }
    guard let window = view.window else { return }
    panel.beginSheetModal(for: window) { [weak self] answer in
      if answer == .OK, let url = panel.url {
        ProSort.set(n, url)
        ProSort.on = true
      }
      Self.refresh()
    }
  }
}

final class ProSortBox: NSObject, NSWindowDelegate {
  private static var current: ProSortBox?
  private let window: NSWindow, list = ProSortList(408)

  static func show() {
    if current == nil { current = ProSortBox() }
    guard let window = current?.window else { return }
    current?.list.refresh()
    if !window.isVisible {
      let area = NSApp.keyWindow?.frame ?? NSScreen.main?.visibleFrame ?? .zero, size = window.frame.size
      var place = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
      if let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame {
        place.x = max(screen.minX, min(screen.maxX - size.width, place.x))
        place.y = max(screen.minY, min(screen.maxY - size.height, place.y))
      }
      window.setFrameOrigin(place)
    }
    window.makeKeyAndOrderFront(nil)
  }

  private override init() {
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 480), styleMask: [.titled, .closable], backing: .buffered, defer: true)
    super.init()
    window.title = "Quick Sort"
    window.isReleasedWhenClosed = false
    window.delegate = self
    let all = list.view
    all.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 18, right: 22)
    // 22 on both sides of the rows, the stack alone forgets the right one.
    all.widthAnchor.constraint(equalToConstant: 452).isActive = true
    window.contentView = all
    window.setContentSize(NSSize(width: 452, height: all.fittingSize.height))
  }

  // A folder may have been renamed in the meantime.
  func windowDidBecomeKey(_ notification: Notification) { list.refresh() }
}
