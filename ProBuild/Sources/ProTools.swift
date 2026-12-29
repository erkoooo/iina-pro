//
//  ProTools.swift
//  IINA Pro
//
//  Everything in the menu "Tools" and the keys of IINA Pro. Whatever is switched off in the settings is gone from the menu, and its key does nothing.
//

import Cocoa

enum ProTool: String, CaseIterable {
  // Single keys
  case keepKey, cutKey, redKey, shotKey, startKey
  // Cut
  case crop, save, resetKeep, resetCut, loop, lastFrame, beat, saveClip, clips, lastLoop
  // Picture
  case follow, hologram, swipe
  // Find
  case gallery, duplicates, kin, prompts, link
  // Files
  case rename, sort, sortFolders
  // Windows
  case playAll, restartAll, arrange, lock
  // Look
  case bar

  enum Group: String, CaseIterable {
    case keys = "Keys", cut = "Cut", picture = "Effects", find = "Find", files = "Files", windows = "Windows", look = "Look"
    var tools: [ProTool] {
      switch self {
      case .keys: return [.keepKey, .cutKey, .redKey, .shotKey, .startKey]
      case .cut: return [.crop, .save, .resetKeep, .resetCut, .loop, .lastFrame, .beat, .saveClip, .clips, .lastLoop]
      case .picture: return [.follow, .hologram, .swipe]
      case .find: return [.gallery, .duplicates, .kin, .prompts, .link]
      case .files: return [.rename, .sort, .sortFolders]
      case .windows: return [.playAll, .restartAll, .arrange, .lock]
      case .look: return [.bar]
      }
    }
    /// The single keys have no entry in the menu.
    static var menu: [Group] { allCases.filter { $0 != .keys } }
  }

  var title: String {
    switch self {
    case .keepKey: return "Keep: Hold While a Good Scene Plays"
    case .cutKey: return "Delete: Hold While Something Plays That Has to Go"
    case .redKey: return "Red Tag"
    case .shotKey: return "Screenshot"
    case .startKey: return "Back to the Start"
    case .crop: return "Crop & Cut …"
    case .save: return "Save Marked Scenes"
    case .resetKeep: return "Reset Keep"
    case .resetCut: return "Reset Delete"
    case .loop: return "Seamless Loop"
    case .lastFrame: return "Save Last Frame"
    case .beat: return "On the Beat …"
    case .saveClip: return "Save A/B Clip …"
    case .clips: return "Manage A/B Clips …"
    case .lastLoop: return "Use the A/B Loop That Was Turned Off"
    case .follow: return "Follow"
    case .hologram: return "Hologram"
    case .swipe: return "Swipe Compare"
    case .gallery: return "Folder Gallery …"
    case .duplicates: return "Find Duplicates and Clips …"
    case .kin: return "More Like This"
    case .prompts: return "Compare Prompts …"
    case .link: return "yt-dlp: Play Copied Link"
    case .rename: return "Rename …"
    case .sort: return "Sort with the Keys 1 to 9"
    case .sortFolders: return "Quick Sort Folders …"
    case .playAll: return "Play or Pause All"
    case .restartAll: return "Start All at 00:00"
    case .arrange: return "Arrange Windows"
    case .lock: return "Lock / Unlock Position and Size"
    case .bar: return "Bar"
    }
  }

  struct Key {
    let letter: String, flags: NSEvent.ModifierFlags
    /// The key works on its own, the menu only tells about it.
    var told = false
    var text: String {
      (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + letter.uppercased()
    }
  }

  var key: Key? {
    switch self {
    case .keepKey: return Key(letter: "k", flags: [], told: true)
    case .cutKey: return Key(letter: "d", flags: [], told: true)
    case .redKey: return Key(letter: "r", flags: [], told: true)
    case .shotKey: return Key(letter: "s", flags: [], told: true)
    case .startKey: return Key(letter: "0", flags: [], told: true)
    case .crop: return Key(letter: "c", flags: [.command, .shift])
    case .save: return Key(letter: "e", flags: .command)
    case .resetKeep: return Key(letter: "k", flags: .command)
    case .resetCut: return Key(letter: "d", flags: .command)
    case .gallery: return Key(letter: "g", flags: .command)
    case .rename: return Key(letter: "r", flags: .command, told: true)
    case .lastFrame: return Key(letter: "s", flags: .shift, told: true)
    case .playAll: return ProOption.groups.enabled ? Key(letter: "a", flags: .command, told: true) : nil
    case .restartAll: return ProOption.groups.enabled ? Key(letter: "\u{E4}", flags: .command, told: true) : nil
    default: return nil
    }
  }

  var on: Bool {
    get { UserDefaults.standard.object(forKey: "IINAPro.tool." + rawValue) as? Bool ?? true }
    nonmutating set {
      guard newValue != on else { return }
      UserDefaults.standard.set(newValue, forKey: "IINAPro.tool." + rawValue)
      ProToolMenu.refresh()
      if [.redKey, .shotKey, .startKey, .lastFrame].contains(self) { PlayerCore.loadKeyBindings() }
    }
  }
}

/// The menu itself: one list with small headings, so that nearly everything can be chosen at once.
final class ProToolMenu: NSObject, NSMenuDelegate {
  static let shared = ProToolMenu()
  private static var rows = [ProTool: NSMenuItem](), heads = [ProTool.Group: NSMenuItem](), lines = [NSMenuItem]()

  /// `make` gives the entry of each tool with its action.
  static func install(_ root: NSMenu, _ choose: NSMenuItem, _ make: (ProTool) -> NSMenuItem) {
    root.delegate = shared
    for group in ProTool.Group.menu {
      let head: NSMenuItem
      if #available(macOS 14, *) { head = NSMenuItem.sectionHeader(title: group.rawValue) } else {
        head = NSMenuItem(title: group.rawValue, action: nil, keyEquivalent: "")
        head.isEnabled = false
      }
      root.addItem(head)
      heads[group] = head
      for tool in group.tools {
        let row = make(tool)
        row.title = tool.title
        if let key = tool.key, !key.told { (row.keyEquivalent, row.keyEquivalentModifierMask) = (key.letter, key.flags) }
        root.addItem(row)
        rows[tool] = row
      }
    }
    root.addItem(.separator())
    root.addItem(choose)
    refresh()
  }

  static func refresh() {
    for (tool, row) in rows { row.isHidden = !tool.on }
    for (group, head) in heads { head.isHidden = !group.tools.contains { $0.on } }
  }

  // Keys that work in another way are only written behind the entry while the menu is open, otherwise they would work twice.
  /// Entries with a list of their own are not asked by AppKit whether they have a tick.
  func menuNeedsUpdate(_ menu: NSMenu) {
    for row in Self.rows.values where row.submenu != nil { if let look = (row as? ProMenuItem)?.look { row.state = look().on ? .on : .off } }
  }
  func menuWillOpen(_ menu: NSMenu) {
    // AppKit writes a shortcut only behind the first entry that has it, and ⌘A also selects all text.
    if let edit = Self.selectAll(NSApp.mainMenu), !edit.keyEquivalent.isEmpty, ProTool.playAll.key != nil { edit.keyEquivalent = "" }
    for (tool, row) in Self.rows { if let key = tool.key, key.told { (row.keyEquivalent, row.keyEquivalentModifierMask) = (key.letter, key.flags) } }
  }
  func menuDidClose(_ menu: NSMenu) {
    for (tool, row) in Self.rows where tool.key?.told ?? true { row.keyEquivalent = "" }
    Self.selectAll(NSApp.mainMenu)?.keyEquivalent = "a"
  }
  private static func selectAll(_ menu: NSMenu?) -> NSMenuItem? {
    for item in menu?.items ?? [] {
      if item.action == #selector(NSResponder.selectAll(_:)) { return item }
      if let found = selectAll(item.submenu) { return found }
    }
    return nil
  }
}

/// Lists that are filled anew each time they open.
final class ProLiveMenu: NSObject, NSMenuDelegate {
  private static var kept = [ProLiveMenu]()
  private let fill: (NSMenu) -> Void
  private init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }

  static func row(_ title: String, _ look: (() -> (on: Bool, enabled: Bool))? = nil, _ fill: @escaping (NSMenu) -> Void) -> NSMenuItem {
    let one = ProLiveMenu(fill), row = ProMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
    kept.append(one)
    menu.autoenablesItems = false
    menu.delegate = one
    row.submenu = menu
    row.look = look
    return row
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    fill(menu)
  }
}

// MARK: - Full screen

/// Neither the Dock nor the menu bar comes up in full screen, not even with the mouse at the edge.
/// macOS may forget what the window asked for while it changes to full screen, so the app says it once more afterwards.
/// Hiding only the menu bar by itself together with a fixed Dock is not enough, both have to be fixed.
enum ProFullScreen {
  static let options: NSApplication.PresentationOptions = [.hideDock, .hideMenuBar]
  private static var set = false, watchers = [NSObjectProtocol]()

  static func watch() {
    guard watchers.isEmpty else { return }
    func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping (Notification) -> Void) {
      watchers.append(center.addObserver(forName: name, object: nil, queue: .main, using: work))
    }
    let center = NotificationCenter.default
    on(center, NSWindow.willExitFullScreenNotification) { _ in show() }
    for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.willCloseNotification,
                 NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification] {
      on(center, name) { _ in DispatchQueue.main.async { look() } }
    }
    on(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { _ in look() }
  }

  /// Only as long as a window in full screen is what is seen. On the desktop everything is as always.
  private static func look() {
    guard NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.fullScreen) && $0.isOnActiveSpace && ($0.windowController is MainWindowController || $0.delegate is ProImageWindow) }) else { show(); return }
    set = true
    if !NSApp.presentationOptions.isSuperset(of: options) {
      NSApp.presentationOptions = NSApp.presentationOptions.subtracting([.autoHideDock, .autoHideMenuBar]).union(options)
    }
    Logger.log("Full screen: asked \(NSApp.presentationOptions.rawValue), system \(NSApp.currentSystemPresentationOptions.rawValue)")
  }

  private static func show() {
    guard set else { return }
    set = false
    NSApp.presentationOptions = NSApp.presentationOptions.subtracting(options)
  }
}
