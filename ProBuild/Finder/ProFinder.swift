//
//  Finder extension: right click on a video or sound file → prompt box in IINA Pro.
//

import Cocoa
import FinderSync

@objc(ProFinder)
final class ProFinder: FIFinderSync {
  private static let types: Set<String> = [
    "mkv", "mp4", "avi", "m4v", "mov", "3gp", "ts", "mts", "m2ts", "wmv", "flv", "f4v", "webm", "qt", "dv", "mpg",
    "mpeg", "mxf", "vob", "gif", "ogv", "ogm",
    "mp3", "aac", "mka", "flac", "ogg", "oga", "m4a", "ac3", "opus", "wav", "aiff", "aif"
  ]

  override init() {
    super.init()
    refresh()
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      center.addObserver(self, selector: #selector(refresh), name: name, object: nil)
    }
  }

  @objc private func refresh() {
    let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
    FIFinderSyncController.default().directoryURLs = Set([URL(fileURLWithPath: "/")] + volumes)
  }

  private var target: URL? {
    guard let items = FIFinderSyncController.default().selectedItemURLs(), items.count == 1,
          let url = items.first, Self.types.contains(url.pathExtension.lowercased()) else { return nil }
    return url
  }

  override func menu(for menuKind: FIMenuKind) -> NSMenu {
    let menu = NSMenu(title: "")
    guard menuKind == .contextualMenuForItems, let url = target else { return menu }
    let known = getxattr(url.path, "local.iinapro.prompt", nil, 0, 0, 0) > 0
    let item = menu.addItem(withTitle: known ? "Prompt öffnen mit IINA Pro" : "Prompt hinzufügen mit IINA Pro",
                            action: #selector(openPrompt(_:)), keyEquivalent: "")
    let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let icon = NSWorkspace.shared.icon(forFile: app.path)
    icon.size = NSSize(width: 16, height: 16)
    item.image = icon
    return menu
  }

  @objc func openPrompt(_ sender: AnyObject?) {
    guard let url = target else { return }
    var link = URLComponents()
    link.scheme = "iinapro"
    link.host = "prompt"
    link.queryItems = [URLQueryItem(name: "path", value: url.path)]
    if let link = link.url { NSWorkspace.shared.open(link) }
  }
}
