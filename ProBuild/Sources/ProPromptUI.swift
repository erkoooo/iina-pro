//
//  ProPromptUI.swift
//  IINA Pro
//
//  Prompts and references from saved pages: assigning, looking at them, comparing, and the export progress.
//

import AVKit
import AudioToolbox
import Cocoa
import WebKit

/// Text editing shortcuts must win over the player's menu shortcuts in these windows.
class ProToolWindow: NSWindow {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    guard event.type == .keyDown, flags == .command || flags == [.command, .shift] else {
      return super.performKeyEquivalent(with: event)
    }
    let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
    if flags == .command, key == "w" { performClose(nil); return true }
    if let editor = firstResponder as? NSText {
      if key == "z" {
        if flags == .command { editor.undoManager?.undo() } else { editor.undoManager?.redo() }
        return true
      }
      if flags == .command {
        switch key {
        case "a": editor.selectAll(nil); return true
        case "c": editor.copy(nil); return true
        case "x": editor.cut(nil); return true
        case "v":
          if let view = editor as? NSTextView { view.pasteAsPlainText(nil) } else { editor.paste(nil) }
          return true
        default: break
        }
        if event.keyCode == 0x33 { editor.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:))); return true }
      }
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// Windows that only show something also close with Escape.
final class ProViewWindow: ProToolWindow {
  override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

// MARK: - Row of small pictures

final class ProStrip: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate, NSGestureRecognizerDelegate {
  struct Item {
    let title: String
    let image: NSImage?
    let tip: String
  }
  private static let cell = NSUserInterfaceItemIdentifier("ProStripCell")
  var items = [Item]() {
    didSet {
      collection.reloadData()
      hint.isHidden = !items.isEmpty
    }
  }
  var dropped: (([URL], Int) -> Void)?
  var reordered: ((Int, Int) -> Void)?
  var removed: ((Int) -> Void)?
  var opened: ((Int) -> Void)?
  var menuFor: ((Int) -> NSMenu?)?
  /// Real file for dragging into other apps.
  var fileFor: ((Int) -> URL?)?
  private let scroll = NSScrollView()
  private let collection = NSCollectionView()
  private let hint = NSTextField(labelWithString: "")
  private var dragged: Int?

  init(hint text: String, acceptsFiles: Bool) {
    super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 104))
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    let layout = NSCollectionViewFlowLayout()
    layout.scrollDirection = .horizontal
    layout.itemSize = NSSize(width: 100, height: 84)
    layout.minimumInteritemSpacing = 6
    layout.minimumLineSpacing = 6
    layout.sectionInset = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
    collection.collectionViewLayout = layout
    collection.register(ProStripCell.self, forItemWithIdentifier: Self.cell)
    collection.dataSource = self
    collection.delegate = self
    collection.isSelectable = true
    collection.backgroundColors = [.clear]
    collection.registerForDraggedTypes(acceptsFiles ? [.fileURL, .png, .tiff, .string] : [.string])
    collection.setDraggingSourceOperationMask(.copy, forLocal: false)
    collection.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
    let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:)))
    click.delaysPrimaryMouseButtonEvents = false
    click.delegate = self
    collection.addGestureRecognizer(click)
    scroll.documentView = collection
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    hint.stringValue = text
    hint.textColor = .secondaryLabelColor
    hint.alignment = .center
    for view in [scroll, hint] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      hint.centerXAnchor.constraint(equalTo: centerXAnchor), hint.centerYAnchor.constraint(equalTo: centerYAnchor),
      heightAnchor.constraint(equalToConstant: 104)
    ])
  }

  required init?(coder: NSCoder) { return nil }

  override func updateLayer() { layer?.borderColor = NSColor.separatorColor.cgColor }
  override var wantsUpdateLayer: Bool { true }

  func gestureRecognizer(_ recognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
    let point = collection.convert(event.locationInWindow, from: nil)
    guard let path = collection.indexPathForItem(at: point),
          let cell = collection.item(at: path) as? ProStripCell else { return true }
    return !cell.closeContains(event)
  }

  @objc private func clicked(_ sender: NSClickGestureRecognizer) {
    if let path = collection.indexPathForItem(at: sender.location(in: collection)) { opened?(path.item) }
  }

  func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

  func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
    let cell = view.makeItem(withIdentifier: Self.cell, for: path)
    if let cell = cell as? ProStripCell, items.indices.contains(path.item) {
      cell.show(items[path.item], closable: removed != nil)
      cell.entries = { [weak self] in self?.menuFor?(path.item) }
      cell.remove = { [weak self] in self?.removed?(path.item) }
    }
    return cell
  }

  func collectionView(_ view: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? {
    if let url = fileFor?(path.item) { return url as NSURL }
    return items.indices.contains(path.item) ? items[path.item].title as NSString : nil
  }

  func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint,
                      forItemsAt paths: Set<IndexPath>) { dragged = paths.first?.item }

  func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, endedAt point: NSPoint,
                      dragOperation operation: NSDragOperation) { dragged = nil }

  func collectionView(_ view: NSCollectionView, validateDrop info: NSDraggingInfo,
                      proposedIndexPath path: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                      dropOperation operation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
    operation.pointee = .before
    if dragged != nil { return reordered == nil ? [] : .move }
    guard dropped != nil else { return [] }
    let types = info.draggingPasteboard.types ?? []
    return types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff) ? .copy : []
  }

  func collectionView(_ view: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath,
                      dropOperation: NSCollectionView.DropOperation) -> Bool {
    if let from = dragged {
      let to = min(items.count - 1, indexPath.item > from ? indexPath.item - 1 : indexPath.item)
      if to != from, to >= 0 { reordered?(from, to) }
      return true
    }
    let board = info.draggingPasteboard
    var urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    if urls.isEmpty, let data = board.data(forType: .png) ?? board.data(forType: .tiff),
       let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
      // A picture dragged out of a web page has no file yet.
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
      let file = dir.appendingPathComponent("Bild.png")
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      if (try? png.write(to: file)) != nil { urls = [file] }
    }
    guard !urls.isEmpty else { return false }
    dropped?(urls, min(indexPath.item, items.count))
    return true
  }
}

private final class ProStripPicture: NSView {
  var menuFor: (() -> NSMenu?)?
  override func menu(for event: NSEvent) -> NSMenu? { menuFor?() }
}

final class ProStripCell: NSCollectionViewItem {
  var remove: (() -> Void)?
  var entries: (() -> NSMenu?)? { didSet { (view as? ProStripPicture)?.menuFor = entries } }
  private let picture = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private let close = NSButton()

  override func loadView() {
    view = ProStripPicture(frame: NSRect(x: 0, y: 0, width: 100, height: 84))
    view.wantsLayer = true
    picture.imageScaling = .scaleProportionallyUpOrDown
    picture.frame = NSRect(x: 2, y: 20, width: 96, height: 62)
    picture.unregisterDraggedTypes()
    label.frame = NSRect(x: 0, y: 1, width: 100, height: 17)
    label.alignment = .center
    label.font = .systemFont(ofSize: 11)
    label.lineBreakMode = .byTruncatingMiddle
    close.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Entfernen")
    close.isBordered = false
    close.frame = NSRect(x: 80, y: 64, width: 20, height: 20)
    close.toolTip = "Entfernen"
    close.target = self
    close.action = #selector(removeItem)
    view.addSubview(picture)
    view.addSubview(label)
    view.addSubview(close)
  }

  func show(_ item: ProStrip.Item, closable: Bool) {
    _ = view
    close.isHidden = !closable
    picture.image = item.image
    label.stringValue = item.title
    view.toolTip = item.tip
  }

  func closeContains(_ event: NSEvent) -> Bool { !close.isHidden && close.bounds.contains(close.convert(event.locationInWindow, from: nil)) }
  @objc private func removeItem() { remove?() }
}

// MARK: - Look of the own windows

/// Dark glass like the logo.
class ProBackdrop: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    NSGradient(colors: [NSColor(pro: 0x141A3C), NSColor(pro: 0x080C26), NSColor(pro: 0x0B1748)], atLocations: [0, 0.6, 1], colorSpace: .sRGB)?.draw(in: bounds, angle: 90)
    NSGradient(colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 1, alpha: 0)])?.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: 64), angle: 90)
    NSGradient(colors: [NSColor(pro: 0x2F7BFF, 0), NSColor(pro: 0x2F7BFF, 0.28)])?.draw(in: NSRect(x: 0, y: bounds.maxY - 90, width: bounds.width, height: 90), angle: 90)
  }
}

final class ProButton: NSButton {
  var strong = false { didSet { needsDisplay = true } }
  private var over = false
  private var area: NSTrackingArea?

  convenience init(_ title: String, strong: Bool = false, _ target: AnyObject?, _ action: Selector?) {
    self.init(frame: .zero)
    self.title = title
    self.strong = strong
    self.target = target
    self.action = action
    isBordered = false
    font = .systemFont(ofSize: 13, weight: .semibold)
    setButtonType(.momentaryChange)
    translatesAutoresizingMaskIntoConstraints = false
    setContentCompressionResistancePriority(.required, for: .horizontal)
    setContentHuggingPriority(.required, for: .horizontal)
  }
  /// In a sidebar the colours would become pale.
  override var allowsVibrancy: Bool { false }
  override var intrinsicContentSize: NSSize {
    NSSize(width: ceil((title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)]).width) + 28, height: 28)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }
  override func mouseEntered(with event: NSEvent) { over = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { over = false; needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let r = bounds.insetBy(dx: 0.5, dy: 0.5), pill = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
    let down = isHighlighted, dim: CGFloat = isEnabled ? 1 : 0.4
    if strong { ProGlass.gradient([(NSColor(pro: 0x9A72EE, (over ? 1 : 0.88) * dim), 0), (NSColor(pro: 0x48C8EE, (over ? 1 : 0.88) * dim), 1)], pill, 0) }
    else { NSColor(white: 1, alpha: (over ? 0.24 : 0.15) * dim).setFill(); pill.fill() }
    if down { NSColor(white: 0, alpha: 0.25).setFill(); pill.fill() }
    NSColor(white: 1, alpha: 0.35 * dim).setStroke()
    pill.stroke()
    ProGlass.text(title, bounds, font ?? .systemFont(ofSize: 13), NSColor(white: 1, alpha: dim), .center)
  }
}

enum ProLook {
  static func window(_ size: NSSize, _ title: String, delegate: NSWindowDelegate, min: NSSize) -> ProToolWindow {
    let w = ProViewWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.titlebarAppearsTransparent = true
    w.appearance = NSAppearance(named: .darkAqua)
    w.backgroundColor = NSColor(pro: 0x080C26)
    w.title = title
    w.minSize = min
    w.delegate = delegate
    w.isMovableByWindowBackground = true
    w.contentView = ProBackdrop(frame: NSRect(origin: .zero, size: size))
    if let area = NSScreen.main?.visibleFrame, area.height < size.height + 30 { w.setContentSize(NSSize(width: size.width, height: area.height - 30)) }
    w.center()
    return w
  }

  static func label(_ text: String, _ size: CGFloat = 13, bold: Bool = false, dim: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    l.textColor = NSColor(white: 1, alpha: dim ? 0.62 : 1)
    l.lineBreakMode = .byTruncatingMiddle
    // Above the hugging of a stack, below what would make a window grow.
    l.setContentCompressionResistancePriority(.init(260), for: .horizontal)
    return l
  }

  static func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.spacing = spacing
    return s
  }

  static func space() -> NSView {
    let v = NSView()
    v.setContentHuggingPriority(.init(1), for: .horizontal)
    v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return v
  }

  /// A column that fills the window below its title.
  static func fill(_ window: NSWindow) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    guard let host = window.contentView else { return stack }
    host.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),
      stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 40), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -16)
    ])
    return stack
  }

  static func add(_ stack: NSStackView, _ view: NSView, gap: CGFloat = 8) {
    stack.addArrangedSubview(view)
    view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    stack.setCustomSpacing(gap, after: view)
  }

  static func reader() -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = false
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 10
    scroll.layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
    if let view = scroll.documentView as? NSTextView {
      view.isEditable = false
      view.isRichText = false
      view.usesFindBar = true
      view.drawsBackground = false
      view.textContainerInset = NSSize(width: 8, height: 10)
    }
    return scroll
  }
}

/// Remembers in which order the files of an open panel were clicked.
final class ProPickOrder: NSObject, NSOpenSavePanelDelegate {
  private let panel: NSOpenPanel
  private var clicked = [URL]()

  init(_ panel: NSOpenPanel) {
    self.panel = panel
    super.init()
    panel.delegate = self
  }

  func panelSelectionDidChange(_ sender: Any?) {
    let now = panel.urls
    clicked.removeAll { !now.contains($0) }
    clicked += now.filter { !clicked.contains($0) }
  }

  /// The choice, first click first.
  var result: [URL] {
    let all = panel.urls
    return clicked.filter { all.contains($0) } + all.filter { !clicked.contains($0) }
  }
}

extension NSAlert {
  /// macOS only gives Escape to a button named "Cancel" in the language of the app.
  func proCancel() { addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}" }
}

/// Runs later from the run loop. Questions opened from a block of the main queue would hold up everything else that waits there.
enum ProMain {
  /// Work for the main thread, at once if this is it.
  static func now(_ work: @escaping () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }

  static func later(_ seconds: Double = 0, _ work: @escaping () -> Void) {
    let timer = Timer(timeInterval: max(0.001, seconds), repeats: false) { _ in work() }
    RunLoop.main.add(timer, forMode: .default)
  }
}

// MARK: - Short messages

final class ProToast {
  private static var current: NSPanel?
  private static var serial = 0

  /// A glass pill that disappears by itself. `time` 0 keeps it until the next one.
  static func show(_ text: String, over window: NSWindow? = nil, icon: ProGlass.Icon? = nil, good: Bool = true, check: Bool = false, time: Double = 1.9) {
    hide()
    let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    let width = min(620, ceil((text as NSString).size(withAttributes: [.font: font]).width) + (check || icon != nil ? 82 : 48)), height: CGFloat = 46
    let area = window.flatMap { $0.isVisible ? $0.frame : nil } ?? NSScreen.main?.visibleFrame ?? .zero
    let panel = NSPanel(contentRect: NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.ignoresMouseEvents = true
    panel.level = .floating
    panel.isExcludedFromWindowsMenu = true
    panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .ignoresCycle]
    let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    host.addSubview(ProGlass.frost(host.bounds.size, height / 2))
    let body = ProToastBody(frame: host.bounds)
    body.text = text
    body.font = font
    body.icon = icon
    body.check = check
    body.good = good
    host.addSubview(body)
    panel.contentView = host
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      panel.animator().alphaValue = 1
    }
    if check { body.drawCheck() }
    current = panel
    serial += 1
    let mine = serial
    guard time > 0 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + max(time, Double(text.count) * 0.045)) { if mine == serial { hide() } }
  }

  static func hide() {
    guard let old = current else { return }
    current = nil
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.2
      old.animator().alphaValue = 0
    }) { old.orderOut(nil) }
  }
}

private final class ProToastBody: NSView {
  var text = ""
  var font = NSFont.systemFont(ofSize: 15)
  var icon: ProGlass.Icon?
  var check = false
  var good = true
  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    ProGlass.gradient([(NSColor(pro: 0x141A3C, 0.9), 0), (NSColor(pro: 0x0B1748, 0.9), 1)], shape, 90)
    let rim = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    rim.lineWidth = 1.5
    (good ? NSColor(pro: 0x6F8DF0) : NSColor.systemOrange).withAlphaComponent(0.9).setStroke()
    rim.stroke()
    var x: CGFloat = 24
    if let icon = icon { ProGlass.draw(icon, NSPoint(x: 32, y: bounds.midY), 20, .white); x = 52 }
    if check { x = 58 }
    ProGlass.text(text, NSRect(x: x, y: 0, width: bounds.width - x - 20, height: bounds.height), font, .white, x > 24 ? .left : .center)
  }

  /// A green circle whose tick draws itself.
  func drawCheck() {
    wantsLayer = true
    let disc = CAShapeLayer()
    disc.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 28, height: 28), transform: nil)
    disc.fillColor = NSColor.systemGreen.cgColor
    disc.frame = CGRect(x: 18, y: 9, width: 28, height: 28)
    let tick = CAShapeLayer(), path = CGMutablePath()
    path.move(to: CGPoint(x: 8, y: 14.5))
    path.addLine(to: CGPoint(x: 12.4, y: 19))
    path.addLine(to: CGPoint(x: 20.4, y: 10))
    tick.path = path
    tick.fillColor = nil
    tick.strokeColor = CGColor(gray: 1, alpha: 1)
    tick.lineWidth = 3
    tick.lineCap = .round
    tick.lineJoin = .round
    disc.addSublayer(tick)
    layer?.addSublayer(disc)
    let pop = CAKeyframeAnimation(keyPath: "transform.scale")
    pop.values = [0.2, 1.2, 1]
    pop.duration = 0.3
    disc.add(pop, forKey: "pop")
    let write = CABasicAnimation(keyPath: "strokeEnd")
    write.fromValue = 0
    write.toValue = 1
    write.duration = 0.28
    write.beginTime = CACurrentMediaTime() + 0.15
    write.fillMode = .backwards
    tick.add(write, forKey: "write")
  }
}

/// Glowing frame while a page is held over a video or picture.
final class ProDropHint: NSView {
  private let text: String
  private init(_ frame: NSRect, _ text: String) { self.text = text; super.init(frame: frame) }
  required init?(coder: NSCoder) { return nil }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static func show(_ view: NSView, _ text: String) {
    hide(view)
    let hint = ProDropHint(view.bounds, text)
    hint.autoresizingMask = [.width, .height]
    view.addSubview(hint, positioned: .above, relativeTo: nil)
  }
  static func hide(_ view: NSView) { view.subviews.filter { $0 is ProDropHint }.forEach { $0.removeFromSuperview() } }

  override func draw(_ dirtyRect: NSRect) {
    let small = bounds.height < 260
    let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 12, yRadius: 12)
    NSColor(pro: 0x0A1238, 0.35).setFill()
    outer.fill()
    let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 12, yRadius: 12)
    ring.append(NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 7), xRadius: 9, yRadius: 9))
    ring.windingRule = .evenOdd
    ProGlass.gradient([(NSColor(pro: 0x9A72EE), 0), (NSColor(pro: 0x48C8EE), 1)], ring, 0)
    let font = NSFont.systemFont(ofSize: small ? 14 : 19, weight: .semibold), h: CGFloat = small ? 34 : 48
    let w = min(bounds.width - 30, ceil((text as NSString).size(withAttributes: [.font: font]).width) + h)
    let r = NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    ProGlass.gradient([(NSColor(pro: 0x9A72EE, 0.95), 0), (NSColor(pro: 0x48C8EE, 0.95), 1)], NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2), 0)
    ProGlass.text(text, r, font, .white, .center)
  }
}

enum ProDrop {
  static func isPage(_ url: URL) -> Bool { ["html", "htm"].contains(url.pathExtension.lowercased()) }
  /// Only if nothing else is dragged along.
  static func pages(_ urls: [URL]) -> [URL]? { !urls.isEmpty && urls.allSatisfy(isPage) ? urls : nil }
  static func pages(_ info: NSDraggingInfo) -> [URL]? {
    pages(info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
  }
}

// MARK: - Entry points

final class ProPrompts: NSObject {
  static let shared = ProPrompts()
  private var loaded: ProStore?
  private var failed = false

  var store: ProStore? {
    if let store = loaded { return store }
    guard !failed else { return nil }
    do {
      let base = Utility.appSupportDirUrl
      let store = try ProStore(root: base.appendingPathComponent("Seiten", isDirectory: true),
                               temp: FileManager.default.temporaryDirectory.appendingPathComponent("IINAProSeiten", isDirectory: true))
      loaded = store
      // The boxes of version 1.1 are not used any more.
      try? FileManager.default.removeItem(at: base.appendingPathComponent("Prompts", isDirectory: true))
      if store.unreadable > 0 {
        ProMedia.notify("\(store.unreadable) gespeicherte Prompts sind nicht lesbar. Sie bleiben unverändert erhalten.")
      }
      return store
    } catch {
      failed = true
      NSApp.presentError(error)
      return nil
    }
  }

  /// Right click in Finder, with or without a page.
  func service(_ urls: [URL]) {
    let pages = urls.filter { ProDrop.isPage($0) }, files = urls.filter { ProKind.of($0) != nil }
    if files.isEmpty {
      NSApp.activate(ignoringOtherApps: true)
      ProMedia.notify(pages.isEmpty ? "Das geht mit Videos, Bildern und Tönen." : "Markiere im Finder das Video und die HTML zusammen und klicke dann rechts.")
    } else if pages.isEmpty {
      NSApp.activate(ignoringOtherApps: true)
      files.prefix(5).forEach { open($0) }
    } else { assign(pages, to: files, over: nil) }
  }

  func open(_ url: URL) {
    guard url.isFileURL, ProKind.of(url) != nil, FileManager.default.isReadableFile(atPath: url.path) else {
      ProMedia.notify("Einen Prompt gibt es nur zu Videos, Bildern und Tönen.")
      return
    }
    guard let store = store else { return }
    if let page = store.find(url, deep: true) { ProPageWindow.open(store, page, url) } else { ProAssignWindow.open(url) }
  }

  func page(_ url: URL) -> ProPage? { store?.find(url) }

  /// The entries for one file in a right click menu.
  func fill(_ menu: NSMenu, _ url: URL) {
    let has = page(url) != nil
    func add(_ title: String, _ action: Selector) {
      let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      row.target = self
      row.representedObject = url
    }
    add(has ? "Prompt und Referenzen ansehen" : "Prompt und Referenzen hinzufügen …", #selector(menuOpen(_:)))
    if has {
      add("Prompt kopieren", #selector(menuCopy(_:)))
      add("Prompt exportieren", #selector(menuExport(_:)))
      add("Prompts vergleichen …", #selector(menuCompare(_:)))
      add("Andere HTML zuweisen …", #selector(menuAssign(_:)))
      add("Prompt entfernen …", #selector(menuRemove(_:)))
    }
    if ProKind.of(url) != nil, let store = store, !store.all.isEmpty { add("Wo habe ich das benutzt?", #selector(menuUses(_:))) }
  }

  private func url(_ item: NSMenuItem) -> URL? { item.representedObject as? URL }
  @objc private func menuOpen(_ item: NSMenuItem) { url(item).map(open) }
  @objc private func menuAssign(_ item: NSMenuItem) { url(item).map { ProAssignWindow.open($0) } }
  @objc private func menuExport(_ item: NSMenuItem) { url(item).map(export) }
  @objc private func menuCopy(_ item: NSMenuItem) { if let u = url(item), let p = page(u) { copy(p.prompt) } }
  @objc private func menuCompare(_ item: NSMenuItem) { if let store = store, let u = url(item) { ProCompare.open(store, right: page(u)?.id) } }
  @objc private func menuRemove(_ item: NSMenuItem) { url(item).map { _ = remove($0) } }
  @objc private func menuUses(_ item: NSMenuItem) {
    guard let u = url(item), let kind = ProKind.of(u) else { return }
    ProToast.show("Ich suche …", time: 0)
    DispatchQueue.global(qos: .userInitiated).async {
      let hash = ProStore.hash(u), look = kind == .image ? ProThumb.small(u, 240).flatMap { ProThumb.look($0) } : nil
      DispatchQueue.main.async {
        ProToast.hide()
        self.uses(hash, look, kind, u.lastPathComponent)
      }
    }
  }

  func uses(_ hash: String?, _ look: UInt64?, _ kind: ProKind, _ name: String) {
    guard let store = store else { return }
    let hits = store.uses(hash: hash, look: look, kind: kind)
    guard !hits.isEmpty else { ProToast.show("„\(name)“ kommt in keinem gespeicherten Prompt vor.", good: false); return }
    ProUsesWindow.open(name, hits.map { $0.0 })
  }

  func copy(_ text: String) {
    guard !text.isEmpty else { NSSound.beep(); return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    ProToast.show("Prompt kopiert", over: NSApp.keyWindow, check: true, time: 1)
  }

  func remove(_ url: URL) -> Bool {
    guard page(url) != nil else { return false }
    let alert = NSAlert()
    alert.messageText = "Prompt von „\(url.lastPathComponent)“ entfernen?"
    alert.informativeText = "Der Prompt und seine Referenzen werden gelöscht, die Datei selbst bleibt. Kopien dieser Datei verlieren ihn auch."
    alert.addButton(withTitle: "Entfernen")
    alert.proCancel()
    guard alert.runModal() == .alertFirstButtonReturn else { return false }
    store?.unlink(url)
    changed()
    return true
  }

  func changed() { NotificationCenter.default.post(name: .proPromptChanged, object: nil) }

  /// The complete page on the desktop, with the name the file has right now.
  func export(_ url: URL) {
    guard let store = store, let page = page(url) else { return }
    ProToast.show("Wird exportiert …", over: NSApp.keyWindow, time: 0)
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { () -> URL in
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try store.page(page).write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        return try ProJob.place(temp, in: ProProgress.desktop(), stem: url.deletingPathExtension().lastPathComponent, ext: "html")
      }
      DispatchQueue.main.async {
        switch result {
        case .success(let file): ProToast.show("Auf dem Schreibtisch: " + file.lastPathComponent, over: NSApp.keyWindow, check: true)
        case .failure(let error): ProToast.hide(); ProMedia.notify("Export nicht möglich: " + error.localizedDescription)
        }
      }
    }
  }

  // MARK: Assigning

  /// What is being assigned right now and what waits for it.
  private var current: String?
  private var asking = false
  private var waiting = [(key: String, work: () -> Void)]()

  func assign(_ pages: [URL], to files: [URL], over window: NSWindow?, done: ((Bool) -> Void)? = nil) {
    guard let store = store, !pages.isEmpty, !files.isEmpty else { done?(false); return }
    let key = (pages + files).map { $0.path }.joined(separator: "\n")
    if let now = current {
      // A double click asks for the same thing twice.
      if key != now, !waiting.contains(where: { $0.key == key }) {
        waiting.append((key, { [weak self, weak window] in self?.assign(pages, to: files, over: window, done: done) }))
      }
      // The question may be behind another program.
      if asking { NSApp.activate(ignoringOtherApps: true) }
      return
    }
    current = key
    let taken = files.filter { store.find($0) != nil }
    if !taken.isEmpty {
      NSApp.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = taken.count == 1 ? "„\(taken[0].lastPathComponent)“ hat schon einen Prompt." : "\(taken.count) Dateien haben schon einen Prompt."
      alert.informativeText = "Soll er durch die neue HTML ersetzt werden?"
      alert.addButton(withTitle: "Ersetzen")
      alert.proCancel()
      asking = true
      let answer = alert.runModal()
      asking = false
      guard answer == .alertFirstButtonReturn else { done?(false); next(); return }
    }
    ProToast.show("Wird zugewiesen …", over: window, time: 0)
    let compare = pages.count > 1
    DispatchQueue.global(qos: .userInitiated).async {
      var built = [(URL, ProPage)](), errors = [String]()
      for url in pages {
        do { built.append((url, try store.build(url))) } catch { errors.append(url.lastPathComponent + ": " + error.localizedDescription) }
      }
      let items = compare && !built.isEmpty ? files.map { ProMatch.describe($0) } : []
      DispatchQueue.main.async {
        self.finish(built, errors, files, items, window, done)
        self.next()
      }
    }
  }

  private func next() {
    current = nil
    guard !waiting.isEmpty else { return }
    let work = waiting.removeFirst().work
    // Long enough to read the last message.
    ProMain.later(0.8) { work() }
  }

  private func finish(_ built: [(URL, ProPage)], _ errors: [String], _ files: [URL], _ items: [ProItem], _ window: NSWindow?, _ done: ((Bool) -> Void)?) {
    guard let store = store else { return }
    var errors = errors, plan = [(URL, ProPage, [URL])]()
    if built.count == 1 && items.isEmpty { plan = [(built[0].0, built[0].1, files)] }
    else if !built.isEmpty {
      let pairs = ProMatch.pairs(built.map { $0.1 }, items)
      for pair in pairs { plan.append((built[pair.page].0, built[pair.page].1, [files[pair.file]])) }
      for (i, page) in built.enumerated() where !pairs.contains(where: { $0.page == i }) {
        store.drop(page.1)
        errors.append(page.0.lastPathComponent + ": passt zu keiner Datei eindeutig, bleibt liegen")
      }
    }
    var trash = [URL](), linked = [ProPage](), count = 0
    for (html, page, targets) in plan {
      do {
        try store.link(page, to: targets)
        trash.append(html)
        linked.append(page)
        count += targets.count
      } catch {
        store.drop(page)
        errors.append(html.lastPathComponent + ": " + error.localizedDescription)
      }
    }
    if !trash.isEmpty {
      NSWorkspace.shared.recycle(trash) { moved, _ in if !moved.isEmpty { DispatchQueue.main.async { Self.trashSound() } } }
      changed()
    }
    let missing = linked.reduce(0) { $0 + $1.missing }
    if linked.count == 1, let page = linked.first {
      let what = page.used.isEmpty ? "Prompt" : page.used
      ProToast.show("Zugewiesen: " + what + (count > 1 ? " · \(count) Dateien" : ""), over: window, check: true)
    } else if !linked.isEmpty { ProToast.show("\(linked.count) Prompts zugewiesen", over: window, check: true) } else { ProToast.hide() }
    if missing > 0 {
      errors.append(missing == 1 ? "Eine Referenz fehlt in der HTML." : "\(missing) Referenzen fehlen in der HTML.")
    }
    if !errors.isEmpty {
      ProMain.later(linked.isEmpty ? 0 : 1.6) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = linked.isEmpty ? "Nichts zugewiesen" : "Zugewiesen, aber nicht vollständig"
        alert.informativeText = errors.joined(separator: "\n")
          + (missing > 0 ? "\n\nIn SingleFile muss unter „Netzwerk“ das Häkchen bei blockierten Bildern, Videos und Audios weg sein." : "")
        alert.runModal()
      }
    }
    done?(!linked.isEmpty)
  }

  private static var sounds = [String: SystemSoundID]()
  /// The same way Finder plays it. It never makes the app wait for a sound device.
  static func trashSound() {
    let base = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/"
    for name in ["dock/drag to trash.aif", "finder/move to trash.aif"] where FileManager.default.fileExists(atPath: base + name) {
      var id = sounds[name] ?? 0
      if id == 0, AudioServicesCreateSystemSoundID(URL(fileURLWithPath: base + name) as CFURL, &id) != noErr { continue }
      sounds[name] = id
      AudioServicesPlaySystemSound(id)
      return
    }
  }

  /// The file was renamed or moved inside the app.
  func moved(from old: String, to new: String) { store?.moved(from: old, to: new) }
  func quit() { loaded?.clearTemp() }
}

extension Notification.Name {
  static let proPromptChanged = Notification.Name("ProPromptChanged")
}

// MARK: - List with small pictures

final class ProListView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  struct Entry {
    var image: NSImage?
    var title: String
    var detail: String
    var note = ""
    var badge = ""
  }
  private final class Table: NSTableView {
    weak var list: ProListView?
    override func keyDown(with event: NSEvent) {
      switch event.keyCode {
      case 49: list?.space()
      case 36, 76: list?.take(selectedRow)
      case 53: window?.performClose(nil)
      default: super.keyDown(with: event)
      }
    }
    override func mouseMoved(with event: NSEvent) {
      let line = row(at: convert(event.locationInWindow, from: nil))
      if line >= 0, line != selectedRow { selectRowIndexes([line], byExtendingSelection: false) }
    }
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let old = area { removeTrackingArea(old) }
      let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
      addTrackingArea(next)
      area = next
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
  }
  private final class Line: NSTableRowView {
    override var isEmphasized: Bool { get { true } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
      ProGlass.gradient([(NSColor(pro: 0x9A72EE, 0.55), 0), (NSColor(pro: 0x48C8EE, 0.5), 1)],
                        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 2), xRadius: 10, yRadius: 10), 0)
    }
  }
  private let table = Table()
  var entries = [Entry]() {
    didSet {
      let old = table.selectedRow
      table.reloadData()
      if !entries.isEmpty { table.selectRowIndexes([max(0, min(old, entries.count - 1))], byExtendingSelection: false) }
    }
  }
  /// The only column always fills the whole width.
  override func tile() {
    super.tile()
    let width = contentView.bounds.width
    if let column = table.tableColumns.first, width > 20, abs(column.width - width) > 0.5 { column.width = width }
  }
  var pick: ((Int) -> Void)?
  var look: ((Int) -> Void)?
  var selected: Int { table.selectedRow }
  var first: NSResponder { table }

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
    let column = NSTableColumn(identifier: .init("c"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.list = self
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 66
    table.backgroundColor = .clear
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.action = #selector(clicked)
    table.intercellSpacing = NSSize(width: 0, height: 2)
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    documentView = table
    drawsBackground = false
    hasVerticalScroller = true
    wantsLayer = true
    layer?.cornerRadius = 10
    layer?.backgroundColor = NSColor(white: 1, alpha: 0.06).cgColor
  }
  required init?(coder: NSCoder) { return nil }

  @objc private func clicked() { take(table.clickedRow) }
  fileprivate func take(_ i: Int) { if entries.indices.contains(i) { pick?(i) } }
  fileprivate func space() { if entries.indices.contains(table.selectedRow) { look?(table.selectedRow) } }
  func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { Line() }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard entries.indices.contains(row) else { return nil }
    let entry = entries[row]
    let cell = Cell()
    cell.entry = entry
    return cell
  }

  private final class Cell: NSView {
    var entry = Entry(title: "", detail: "")
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsDisplay = true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityValue() -> Any? { [entry.title, entry.detail, entry.note, entry.badge].filter { !$0.isEmpty }.joined(separator: ", ") }

    override func draw(_ dirtyRect: NSRect) {
      let box = NSRect(x: 14, y: bounds.midY - 25, width: 72, height: 50)
      if let image = entry.image, image.size.width > 0, image.size.height > 0 {
        let k = min(box.width / image.size.width, box.height / image.size.height)
        let size = NSSize(width: image.size.width * k, height: image.size.height * k)
        let r = NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).addClip()
        image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
      } else {
        // A small sheet of paper
        let r = NSRect(x: box.midX - 14, y: box.midY - 18, width: 28, height: 36)
        NSColor(white: 1, alpha: 0.6).setStroke()
        let sheet = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        sheet.lineWidth = 1.5
        sheet.stroke()
        for (i, w) in [CGFloat(16), 16, 10].enumerated() {
          let line = NSBezierPath()
          line.move(to: NSPoint(x: r.minX + 6, y: r.minY + 10 + CGFloat(i) * 7))
          line.line(to: NSPoint(x: r.minX + 6 + w, y: r.minY + 10 + CGFloat(i) * 7))
          line.lineWidth = 1.5
          line.stroke()
        }
      }
      let x = box.maxX + 14
      var right = bounds.maxX - 14
      if !entry.badge.isEmpty {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold), text = "✓ " + entry.badge
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 16
        let pill = NSRect(x: right - width, y: bounds.midY - 26, width: width, height: 18)
        NSColor.systemGreen.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
        ProGlass.text(text, pill, font, .white, .center)
        right = pill.minX - 8
      }
      ProGlass.text(entry.title, NSRect(x: x, y: bounds.midY - 27, width: max(10, right - x), height: 19), .systemFont(ofSize: 13, weight: .semibold), .white)
      let wide = max(10, bounds.maxX - 14 - x)
      ProGlass.text(entry.detail, NSRect(x: x, y: bounds.midY - 8, width: wide, height: 17), .systemFont(ofSize: 12), NSColor(white: 1, alpha: 0.72), .left, .byTruncatingTail)
      ProGlass.text(entry.note, NSRect(x: x, y: bounds.midY + 10, width: wide, height: 16), .systemFont(ofSize: 11), NSColor(white: 1, alpha: 0.58))
    }
  }
}

// MARK: - Choosing a page for one file

final class ProAssignWindow: NSObject, NSWindowDelegate {
  private static var open = [ProAssignWindow]()
  private struct Page {
    var url: URL
    var date: Date
    var entry: ProListView.Entry
    var read = false
    var fits = false
  }
  private let file: URL
  private var window: ProToolWindow!
  private let list = ProListView()
  private let empty = ProLook.label("", 13, dim: true)
  private var pages = [Page]()
  private let queue = OperationQueue()
  private var watch: DispatchSourceFileSystemObject?
  private lazy var size = Int(ProStore.size(file.path))
  private var sum: String?
  private let lock = NSLock()
  private static let day: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "de_DE")
    f.dateStyle = .medium
    f.timeStyle = .short
    f.doesRelativeDateFormatting = true
    return f
  }()

  static func open(_ url: URL) {
    if let old = open.first(where: { $0.file == url }) { old.window.makeKeyAndOrderFront(nil); return }
    let item = ProAssignWindow(url)
    open.append(item)
    NSApp.activate(ignoringOtherApps: true)
    item.window.makeKeyAndOrderFront(nil)
    item.window.makeFirstResponder(item.list.first)
  }

  private init(_ url: URL) {
    file = url
    super.init()
    queue.maxConcurrentOperationCount = 2
    window = ProLook.window(NSSize(width: 640, height: 560), "Prompt und Referenzen hinzufügen", delegate: self, min: NSSize(width: 460, height: 360))
    let drop = ProDropArea()
    drop.dropped = { [weak self] in self?.assign($0) }
    window.contentView?.addSubview(drop)
    drop.frame = window.contentView?.bounds ?? .zero
    drop.autoresizingMask = [.width, .height]
    let stack = ProLook.fill(window)
    ProLook.add(stack, ProLook.label(url.lastPathComponent, 15, bold: true), gap: 2)
    ProLook.add(stack, ProLook.label("Klicke die HTML an, die dazu gehört. Leertaste zeigt sie vorher an.", 12, dim: true), gap: 12)
    ProLook.add(stack, list, gap: 12)
    list.setContentHuggingPriority(.init(1), for: .vertical)
    empty.alignment = .center
    empty.maximumNumberOfLines = 4
    empty.lineBreakMode = .byWordWrapping
    empty.translatesAutoresizingMaskIntoConstraints = false
    window.contentView?.addSubview(empty)
    NSLayoutConstraint.activate([empty.centerXAnchor.constraint(equalTo: list.centerXAnchor), empty.centerYAnchor.constraint(equalTo: list.centerYAnchor),
                                 empty.widthAnchor.constraint(lessThanOrEqualTo: list.widthAnchor, constant: -40)])
    ProLook.add(stack, ProLook.row([ProLook.label("Du kannst auch eine HTML hier hineinziehen.", 12, dim: true), ProLook.space(),
                                    ProButton("Andere HTML wählen …", self, #selector(choose))]))
    list.pick = { [weak self] i in self.map { $0.assign([$0.pages[i].url]) } }
    list.look = { [weak self] i in self.map { ProPageViewer.toggle($0.pages[i].url, $0.pages[i].entry.title) } }
    refresh()
    if let folder = Self.folder {
      let fd = Darwin.open(folder.path, O_EVTONLY)
      if fd >= 0 {
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setCancelHandler { Darwin.close(fd) }
        source.setEventHandler { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() } }
        watch = source
        source.resume()
      }
    }
  }

  private static var folder: URL? { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }

  private func refresh() {
    var found = [(URL, Date)](), denied = false
    do {
      if let folder = Self.folder {
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .addedToDirectoryDateKey],
                                                               options: .skipsHiddenFiles) where ProDrop.isPage(url) {
          let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
          found.append((url, v?.addedToDirectoryDate ?? v?.contentModificationDate ?? .distantPast))
        }
      }
    } catch { denied = true }
    found.sort { $0.1 > $1.1 }
    let old = pages
    pages = found.prefix(30).map { url, date in
      old.first { $0.url == url && $0.date == date } ??
        Page(url: url, date: date, entry: ProListView.Entry(title: url.deletingPathExtension().lastPathComponent, detail: "Wird gelesen …", note: Self.day.string(from: date)))
    }
    empty.stringValue = !pages.isEmpty ? "" : denied ? "IINA Pro darf deine Downloads nicht lesen. Schalte es ein unter Systemeinstellungen → Datenschutz & Sicherheit → Dateien und Ordner → IINA Pro. Oder zieh die HTML hier hinein."
      : "In Downloads liegt keine HTML. Speichere die Seite mit SingleFile oder zieh eine HTML hier hinein."
    show()
    for page in pages where !page.read { read(page.url) }
  }

  private func show() {
    pages.sort { ($0.fits ? 1 : 0, $0.date) > ($1.fits ? 1 : 0, $1.date) }
    list.entries = pages.map { $0.entry }
  }

  private func read(_ url: URL) {
    let file = self.file, size = self.size
    queue.addOperation { [weak self] in
      guard let owner = self else { return }
      var entry: ProListView.Entry?, fits = false
      autoreleasepool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), let page = try? ProHTML(data, quick: true) else { return }
        fits = page.contains(size) {
          owner.lock.lock()
          defer { owner.lock.unlock() }
          if owner.sum == nil { owner.sum = ProStore.hash(file) }
          return owner.sum
        }
        let used = ProKind.allCases.compactMap { k in page.hitCount(k) > 0 ? k.count(page.hitCount(k)) : nil }.joined(separator: ", ")
        let text = (page.texts.first?.text ?? "").replacingOccurrences(of: "\n", with: " ")
        entry = ProListView.Entry(title: page.model.isEmpty ? page.title : page.model, detail: text.isEmpty ? "Kein Text" : String(text.prefix(200)), note: used)
        if let preview = page.preview() { entry?.image = NSImage(data: preview) }
      }
      DispatchQueue.main.async {
        guard let self = self, let i = self.pages.firstIndex(where: { $0.url == url }) else { return }
        let day = Self.day.string(from: self.pages[i].date)
        if var entry = entry {
          entry.note = entry.note.isEmpty ? day : day + "  ·  " + entry.note
          if fits { entry.badge = "passt genau" }
          self.pages[i].entry = entry
          self.pages[i].fits = fits
        } else { self.pages[i].entry.detail = "Ohne Prompt" }
        self.pages[i].read = true
        self.show()
      }
    }
  }

  private func assign(_ urls: [URL]) {
    ProPageViewer.close()
    ProPrompts.shared.assign(urls, to: [file], over: window) { [weak self] ok in if ok { self?.window.close() } }
  }

  @objc private func choose() {
    let panel = NSOpenPanel()
    panel.allowedFileTypes = ["html", "htm"]
    panel.directoryURL = Self.folder
    panel.beginSheetModal(for: window) { [weak self] answer in
      if answer == .OK, let url = panel.url { ProMain.later { self?.assign([url]) } }
    }
  }

  func windowWillClose(_ notification: Notification) {
    ProPageViewer.close()
    queue.cancelAllOperations()
    watch?.cancel()
    Self.open.removeAll { $0 === self }
  }
}

/// Takes pages dropped anywhere on a window.
final class ProDropArea: NSView {
  var dropped: (([URL]) -> Void)?
  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL])
  }
  required init?(coder: NSCoder) { return nil }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard ProDrop.pages(sender) != nil, let host = window?.contentView else { return [] }
    ProDropHint.show(host, "Prompt zuweisen")
    return .copy
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { window?.contentView.map(ProDropHint.hide) }
  override func draggingEnded(_ sender: NSDraggingInfo) { window?.contentView.map(ProDropHint.hide) }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let urls = ProDrop.pages(sender) else { return false }
    ProMain.later { self.dropped?(urls) }
    return true
  }
}

// MARK: - The saved page itself, without any network

final class ProPageViewer: NSObject, NSWindowDelegate, WKNavigationDelegate {
  private static var current: ProPageViewer?
  private let window: ProToolWindow
  private let web: WKWebView
  private let url: URL
  private static let rules = """
  [{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
   {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}},
   {"trigger":{"url-filter":"^ftps?:"},"action":{"type":"block"}}]
  """

  static func toggle(_ url: URL, _ title: String) {
    if current?.url == url { close(); return }
    show(url, title)
  }
  static func show(_ url: URL, _ title: String) {
    close()
    let item = ProPageViewer(url, title)
    current = item
    item.window.makeKeyAndOrderFront(nil)
  }
  static func close() { current?.window.close() }

  private init(_ url: URL, _ title: String) {
    self.url = url
    let setup = WKWebViewConfiguration()
    setup.websiteDataStore = .nonPersistent()
    setup.defaultWebpagePreferences.allowsContentJavaScript = false
    web = ProWeb(frame: NSRect(x: 0, y: 0, width: 1080, height: 760), configuration: setup)
    window = ProToolWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init()
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.title = title
    window.contentView = web
    window.delegate = self
    window.center()
    web.navigationDelegate = self
    WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "IINAProOffline", encodedContentRuleList: Self.rules) { [weak self] list, error in
      guard let self = self else { return }
      // Without the block nothing is shown, a saved page must not contact anyone.
      guard let list = list else {
        self.window.close()
        ProMedia.notify("Die Seite kann gerade nicht gezeigt werden. " + (error?.localizedDescription ?? ""))
        return
      }
      self.web.configuration.userContentController.add(list)
      self.web.loadFileURL(url, allowingReadAccessTo: url)
      self.window.makeFirstResponder(self.web)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let scheme = action.request.url?.scheme ?? ""
    decisionHandler(action.navigationType == .other && ["file", "about", "data", "blob"].contains(scheme) ? .allow : .cancel)
  }

  func windowWillClose(_ notification: Notification) {
    web.stopLoading()
    if Self.current === self { Self.current = nil }
  }
}

private final class ProWeb: WKWebView {
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 49 || event.keyCode == 53 { window?.performClose(nil) } else { super.keyDown(with: event) }
  }
}

// MARK: - Prompt and references of one file

final class ProPageWindow: NSObject, NSWindowDelegate {
  private static var open = [ProPageWindow]()
  private let store: ProStore
  private var page: ProPage
  private let file: URL
  private var window: ProToolWindow!
  private var strips = [ProItem.Role: ProStrip]()
  private var heads = [ProItem.Role: NSTextField]()
  private let more = ProButton("Weitere Medien der Seite", nil, nil)
  private var observer: NSObjectProtocol?

  static func open(_ store: ProStore, _ page: ProPage, _ file: URL) {
    if let old = open.first(where: { $0.file == file }) {
      if old.page.id == page.id { old.window.makeKeyAndOrderFront(nil); return }
      old.window.close()
    }
    let item = ProPageWindow(store, page, file)
    open.append(item)
    NSApp.activate(ignoringOtherApps: true)
    item.window.makeKeyAndOrderFront(nil)
  }

  private init(_ store: ProStore, _ page: ProPage, _ file: URL) {
    self.store = store
    self.page = page
    self.file = file
    super.init()
    let many = page.items(.used).isEmpty ? 0 : 1
    window = ProLook.window(NSSize(width: 760, height: CGFloat(560 + many * 130)), "Prompt · " + file.lastPathComponent, delegate: self, min: NSSize(width: 640, height: 480))
    let stack = ProLook.fill(window)
    ProLook.add(stack, ProLook.label(file.lastPathComponent, 16, bold: true), gap: 2)
    let line = [page.model, Self.day(page.saved)].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    ProLook.add(stack, ProLook.label(line, 12, dim: true), gap: 10)
    var buttons: [NSView] = [ProButton("Prompt kopieren", strong: true, self, #selector(copyPrompt))]
    if URL(string: page.url)?.scheme?.hasPrefix("http") == true { buttons.append(ProButton("Nochmal machen", self, #selector(again))) }
    buttons += [ProButton("Originalseite", self, #selector(original)), ProButton("Vergleichen …", self, #selector(compare)),
                ProButton("Exportieren", self, #selector(export)), ProLook.space()]
    ProLook.add(stack, ProLook.row(buttons), gap: 12)
    let reader = ProLook.reader()
    let text = NSMutableAttributedString()
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor(pro: 0x8FD8F5)]
    let normal: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white]
    for (i, t) in page.texts.enumerated() {
      if page.texts.count > 1 { text.append(NSAttributedString(string: (i > 0 ? "\n\n" : "") + t.label.uppercased() + "\n", attributes: small)) }
      text.append(NSAttributedString(string: t.text, attributes: normal))
    }
    if page.texts.isEmpty { text.append(NSAttributedString(string: "Auf dieser Seite stand kein Prompt.", attributes: normal)) }
    (reader.documentView as? NSTextView)?.textStorage?.setAttributedString(text)
    ProLook.add(stack, reader, gap: 10)
    reader.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
    reader.setContentHuggingPriority(.init(1), for: .vertical)
    if !page.params.isEmpty {
      let line = ProLook.label(page.params.map { $0.label + ": " + $0.text }.joined(separator: "   ·   "), 12, dim: true)
      line.toolTip = line.stringValue
      ProLook.add(stack, line, gap: 10)
    }
    if page.missing > 0 {
      let line = ProLook.label(page.missing == 1 ? "Eine Referenz stand auf der Seite, fehlt aber in der HTML." : "\(page.missing) Referenzen standen auf der Seite, fehlen aber in der HTML.", 12)
      line.textColor = .systemOrange
      ProLook.add(stack, line, gap: 10)
    }
    for (role, title) in [(ProItem.Role.used, "Benutzt"), (.result, "Ergebnis"), (.other, "")] {
      if role == .other {
        more.target = self
        more.action = #selector(toggleMore)
        let row = ProLook.row([more, ProLook.space()])
        ProLook.add(stack, row, gap: 6)
      } else {
        let head = ProLook.label(title, 13, bold: true)
        heads[role] = head
        ProLook.add(stack, head, gap: 5)
      }
      let strip = ProStrip(hint: "", acceptsFiles: false)
      strips[role] = strip
      strip.opened = { [weak self] i in self?.show(role, i) }
      strip.fileFor = { [weak self] i in self?.fileOf(role, i) }
      strip.menuFor = { [weak self] i in self?.menu(role, i) }
      ProLook.add(stack, strip, gap: 10)
    }
    strips[.other]?.isHidden = true
    stack.detachesHiddenViews = true
    fill()
    observer = NotificationCenter.default.addObserver(forName: .proPromptChanged, object: nil, queue: .main) { [weak self] _ in
      guard let self = self else { return }
      if self.store.all[self.page.id] == nil { self.window.close() }
    }
  }

  /// "Wed Dec 23 2026 06:04:22 GMT+0100 (…)" becomes "23.12.2026, 06:04"
  static func day(_ text: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT'Z"
    let head = text.components(separatedBy: " (").first ?? text
    guard let date = f.date(from: head) else { return "" }
    f.dateFormat = "dd.MM.yyyy, HH:mm"
    return f.string(from: date)
  }

  private func fill() {
    for (role, strip) in strips {
      let items = page.items(role)
      strip.items = items.map { item in
        let symbol = item.kind == .audio ? "waveform" : item.kind == .video ? "film" : "photo"
        var tip = [item.name]
        if item.width > 0 { tip.append("\(item.width) × \(item.height)") }
        if item.seconds > 0 { tip.append(ProGlass.time(item.seconds)) }
        tip.append(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
        return ProStrip.Item(title: page.label(item), image: item.thumb.flatMap { NSImage(data: $0) } ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
                             tip: tip.joined(separator: " · ") + "\nKlicken zum Ansehen, in den Browser ziehen, Rechtsklick zum Sichern")
      }
      heads[role]?.isHidden = items.isEmpty
      if role != .other { strip.isHidden = items.isEmpty }
    }
    heads[.used]?.stringValue = "Benutzt: " + page.used
    more.title = "Weitere Medien der Seite (\(page.items(.other).count))"
    more.superview?.isHidden = page.items(.other).isEmpty
    if page.items(.other).isEmpty { strips[.other]?.isHidden = true }
  }

  @objc private func toggleMore() { strips[.other].map { $0.isHidden.toggle() } }

  private func item(_ role: ProItem.Role, _ i: Int) -> ProItem? {
    let items = page.items(role)
    return items.indices.contains(i) ? items[i] : nil
  }

  private func fileOf(_ role: ProItem.Role, _ i: Int) -> URL? {
    guard let item = item(role, i) else { return nil }
    do { return try store.export(item, label: page.label(item)) } catch {
      ProMedia.notify(error.localizedDescription)
      return nil
    }
  }

  private func show(_ role: ProItem.Role, _ i: Int) {
    if let item = item(role, i), let url = fileOf(role, i) { ProPeek.show(url, kind: item.kind) }
  }

  private func menu(_ role: ProItem.Role, _ i: Int) -> NSMenu? {
    guard let item = item(role, i) else { return nil }
    let menu = NSMenu()
    func add(_ title: String, _ work: @escaping () -> Void) {
      let row = ProMenuItem(title: title, action: #selector(ProMenuItem.fire), keyEquivalent: "")
      row.work = work
      row.target = row
      menu.addItem(row)
    }
    add("Ansehen") { [weak self] in self?.show(role, i) }
    add("Sichern unter …") { [weak self] in self?.save(role, i) }
    add("Wo habe ich das benutzt?") { ProPrompts.shared.uses(item.hash, item.look, item.kind, item.name) }
    menu.addItem(.separator())
    for (other, title) in [(ProItem.Role.used, "Gehört zu „Benutzt“"), (.result, "Ist das Ergebnis"), (.other, "Gehört nicht dazu")] where other != role {
      add(title) { [weak self] in self?.move(item.id, other) }
    }
    return menu
  }

  private func move(_ id: String, _ role: ProItem.Role) {
    guard let i = page.items.firstIndex(where: { $0.id == id }) else { return }
    page.items[i].role = role
    do { try store.write(page) } catch { ProMedia.notify(error.localizedDescription) }
    fill()
    if role == .other { strips[.other]?.isHidden = false }
  }

  private func save(_ role: ProItem.Role, _ i: Int) {
    guard let item = item(role, i), let url = fileOf(role, i) else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = item.name.contains(".") ? item.name : page.label(item) + "." + item.ext
    panel.beginSheetModal(for: window) { answer in
      guard answer == .OK, let target = panel.url else { return }
      do {
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.copyItem(at: url, to: target)
      } catch { ProMedia.notify(error.localizedDescription) }
    }
  }

  @objc private func copyPrompt() { ProPrompts.shared.copy(page.prompt) }
  @objc private func again() {
    guard let url = URL(string: page.url) else { return }
    ProPrompts.shared.copy(page.prompt)
    NSWorkspace.shared.open(url)
  }
  @objc private func original() {
    let page = self.page, store = self.store
    ProToast.show("Wird geöffnet …", over: window, time: 0)
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { try store.pageFile(page) }
      DispatchQueue.main.async {
        ProToast.hide()
        switch result {
        case .success(let url): ProPageViewer.show(url, page.title)
        case .failure(let error): ProMedia.notify(error.localizedDescription)
        }
      }
    }
  }
  @objc private func compare() { ProCompare.open(store, right: page.id) }
  @objc private func export() { ProPrompts.shared.export(file) }

  func windowWillClose(_ notification: Notification) {
    if let token = observer { NotificationCenter.default.removeObserver(token) }
    Self.open.removeAll { $0 === self }
  }
}

final class ProMenuItem: NSMenuItem {
  var work: (() -> Void)?
  @objc func fire() { work?() }
}

// MARK: - Where a file was used

final class ProUsesWindow: NSObject, NSWindowDelegate {
  private static var current: ProUsesWindow?
  private var window: ProToolWindow!

  static func open(_ name: String, _ pages: [ProPage]) {
    current?.window.close()
    let item = ProUsesWindow(name, pages)
    current = item
    item.window.makeKeyAndOrderFront(nil)
  }

  private init(_ name: String, _ pages: [ProPage]) {
    super.init()
    window = ProLook.window(NSSize(width: 580, height: 440), "Benutzt in", delegate: self, min: NSSize(width: 420, height: 260))
    let stack = ProLook.fill(window), list = ProListView()
    ProLook.add(stack, ProLook.label("„\(name)“ steckt in \(pages.count == 1 ? "einem Prompt" : "\(pages.count) Prompts")", 15, bold: true), gap: 12)
    ProLook.add(stack, list)
    let files = pages.map { page in page.links.map { URL(fileURLWithPath: $0.path) }.first { FileManager.default.fileExists(atPath: $0.path) } }
    list.entries = pages.enumerated().map { i, page in
      let thumb = (page.items(.result).first ?? page.items(.used).first)?.thumb.flatMap { NSImage(data: $0) }
      return ProListView.Entry(image: thumb, title: page.name, detail: page.prompt.replacingOccurrences(of: "\n", with: " "),
                               note: page.model + (files[i] == nil ? "  ·  Datei ist nicht mehr da" : ""))
    }
    list.pick = { i in
      guard let store = ProPrompts.shared.store else { return }
      ProPageWindow.open(store, pages[i], files[i] ?? URL(fileURLWithPath: pages[i].links.first?.path ?? "/" + pages[i].title))
    }
    window.makeFirstResponder(list.first)
  }

  func windowWillClose(_ notification: Notification) { if Self.current === self { Self.current = nil } }
}

// MARK: - Looking at a reference

final class ProPeek: NSObject, NSWindowDelegate {
  private static var open = [ProPeek]()
  private let window: NSWindow
  private var player: AVPlayer?

  private init(_ window: NSWindow) { self.window = window }

  static func show(_ url: URL, kind: ProKind) {
    let content: NSView
    var size = NSSize(width: 720, height: 460)
    var player: AVPlayer?
    if kind == .image {
      guard let image = NSImage(contentsOf: url) else { NSWorkspace.shared.open(url); return }
      let view = NSImageView()
      view.image = image
      view.imageScaling = .scaleProportionallyUpOrDown
      view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      view.setContentCompressionResistancePriority(.init(1), for: .vertical)
      let scale = min(1, 900 / max(1, image.size.width), 700 / max(1, image.size.height))
      size = NSSize(width: max(240, image.size.width * scale), height: max(180, image.size.height * scale))
      content = view
    } else {
      let asset = AVURLAsset(url: url)
      guard asset.isPlayable else { NSWorkspace.shared.open(url); return }
      let view = AVPlayerView()
      player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
      view.player = player
      if kind == .audio { size = NSSize(width: 460, height: 90) }
      content = view
    }
    let window = ProViewWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                               backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.title = url.lastPathComponent
    window.contentView = content
    window.setContentSize(size)
    window.center()
    let peek = ProPeek(window)
    peek.player = player
    window.delegate = peek
    open.append(peek)
    window.makeKeyAndOrderFront(nil)
    player?.play()
  }

  func windowWillClose(_ notification: Notification) {
    player?.pause()
    Self.open.removeAll { $0 === self }
  }
}

// MARK: - Comparison window

final class ProCompare: NSObject, NSWindowDelegate {
  private static var open = [ProCompare]()
  private var window: ProToolWindow!
  private let menus = [NSPopUpButton(), NSPopUpButton()]
  private let sides = [ProLook.reader(), ProLook.reader()]
  private let boxes = [NSView(), NSView()]
  private var players: [AVPlayer?] = [nil, nil]
  private let play = ProButton("Beide abspielen", strong: true, nil, nil)
  private let note = ProLook.label("", 12, dim: true)
  private let list: [ProPage]

  static func open(_ store: ProStore, right: String? = nil) {
    guard store.all.count > 1 else {
      ProToast.show("Zum Vergleichen brauchst du mindestens zwei zugewiesene Prompts.", over: NSApp.keyWindow, good: false)
      return
    }
    let item = ProCompare(store, right)
    open.append(item)
    NSApp.activate(ignoringOtherApps: true)
    item.window.makeKeyAndOrderFront(nil)
  }

  private init(_ store: ProStore, _ right: String?) {
    list = store.latest
    super.init()
    window = ProLook.window(NSSize(width: 1040, height: 780), "Prompts vergleichen", delegate: self, min: NSSize(width: 680, height: 520))
    let date = DateFormatter()
    date.dateStyle = .short
    date.timeStyle = .short
    let second = list.firstIndex { $0.id == right } ?? 0
    let firstChoice = second == 0 ? 1 : 0
    let columns = (0..<2).map { side -> NSStackView in
      let menu = menus[side]
      for value in list {
        // Added directly because the pop-up button merges equal titles.
        menu.menu?.addItem(NSMenuItem(title: value.name + " · " + date.string(from: value.changed), action: nil, keyEquivalent: ""))
      }
      menu.selectItem(at: side == 0 ? firstChoice : second)
      menu.target = self
      menu.action = #selector(refresh)
      menu.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      let box = boxes[side]
      box.wantsLayer = true
      box.layer?.cornerRadius = 10
      box.layer?.masksToBounds = true
      box.layer?.backgroundColor = CGColor(gray: 0, alpha: 1)
      let column = NSStackView(views: [menu, box, sides[side]])
      column.orientation = .vertical
      column.spacing = 8
      box.translatesAutoresizingMaskIntoConstraints = false
      let shape = box.heightAnchor.constraint(equalTo: box.widthAnchor, multiplier: 9 / 16)
      shape.priority = .defaultHigh
      NSLayoutConstraint.activate([shape, box.heightAnchor.constraint(lessThanOrEqualTo: column.heightAnchor, multiplier: 0.5)])
      for view in [menu, box, sides[side]] as [NSView] { view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
      sides[side].setContentHuggingPriority(.init(1), for: .vertical)
      return column
    }
    let row = NSStackView(views: columns)
    row.distribution = .fillEqually
    row.alignment = .top
    row.spacing = 14
    let stack = ProLook.fill(window)
    ProLook.add(stack, row, gap: 10)
    for column in columns { column.heightAnchor.constraint(equalTo: row.heightAnchor).isActive = true }
    play.target = self
    play.action = #selector(playBoth)
    ProLook.add(stack, ProLook.row([note, ProLook.space(), play]))
    refresh()
  }

  private func page(_ side: Int) -> ProPage? {
    let i = menus[side].indexOfSelectedItem
    return list.indices.contains(i) ? list[i] : nil
  }

  @objc private func refresh() {
    let texts = [0, 1].map { page($0)?.summary ?? "" }
    let marks = ProDiff.changes(texts[0], texts[1])
    for (side, ranges) in [marks.left, marks.right].enumerated() {
      let value = NSMutableAttributedString(string: texts[side], attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
      let color = (side == 0 ? NSColor.systemRed : NSColor.systemGreen).withAlphaComponent(0.5)
      for range in ranges where NSMaxRange(range) <= value.length { value.addAttribute(.backgroundColor, value: color, range: range) }
      (sides[side].documentView as? NSTextView)?.textStorage?.setAttributedString(value)
      media(side)
    }
    note.stringValue = marks.left.isEmpty && marks.right.isEmpty ? "Beide Prompts sind gleich." : "Rot steht nur links, grün nur rechts."
    play.isHidden = players.compactMap { $0 }.count < 2
  }

  private func media(_ side: Int) {
    players[side]?.pause()
    players[side] = nil
    let box = boxes[side]
    box.subviews.forEach { $0.removeFromSuperview() }
    guard let page = page(side) else { return }
    let url = page.links.map { URL(fileURLWithPath: $0.path) }.first { FileManager.default.isReadableFile(atPath: $0.path) }
    let content: NSView
    if let url = url, let kind = ProKind.of(url), kind != .image, AVURLAsset(url: url).isPlayable {
      let view = AVPlayerView(), player = AVPlayer(url: url)
      view.player = player
      view.controlsStyle = .inline
      players[side] = player
      content = view
    } else {
      let view = NSImageView()
      view.imageScaling = .scaleProportionallyUpOrDown
      view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      view.setContentCompressionResistancePriority(.init(1), for: .vertical)
      let own = url.flatMap { ProKind.of($0) == .image ? NSImage(contentsOf: $0) : nil }
      view.image = own ?? (page.items(.result).first ?? page.items(.used).first)?.thumb.flatMap { NSImage(data: $0) }
      content = view
    }
    content.frame = box.bounds
    content.autoresizingMask = [.width, .height]
    box.addSubview(content)
  }

  @objc private func playBoth() {
    let both = players.compactMap { $0 }
    if both.contains(where: { $0.rate > 0 }) { both.forEach { $0.pause() }; return }
    var waiting = both.count
    for player in both {
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
        DispatchQueue.main.async {
          waiting -= 1
          if waiting == 0 { both.forEach { $0.play() } }
        }
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    players.forEach { $0?.pause() }
    Self.open.removeAll { $0 === self }
  }
}

// MARK: - Export progress

/// A thin line that fills up, in the colours of the logo.
private final class ProMeter: NSView {
  var value = 0.0 { didSet { needsDisplay = true } }

  override func draw(_ dirtyRect: NSRect) {
    let line = NSRect(x: 0, y: bounds.midY - 3, width: bounds.width, height: 6)
    NSColor(white: 1, alpha: 0.16).setFill()
    NSBezierPath(roundedRect: line, xRadius: 3, yRadius: 3).fill()
    guard value > 0 else { return }
    let done = NSRect(x: 0, y: line.minY, width: max(6, line.width * CGFloat(min(1, value))), height: 6)
    ProGlass.gradient([(NSColor(pro: 0xA98BFF), 0), (NSColor(pro: 0x4FD5F3), 1)], NSBezierPath(roundedRect: done, xRadius: 3, yRadius: 3), 0)
  }
}

final class ProProgress: NSObject, NSWindowDelegate {
  private static var open = [ProProgress]()
  private var window: ProToolWindow!
  private let meter = ProMeter()
  private let label = ProLook.label("", 13)
  private let button = ProButton("Abbrechen", nil, nil)
  private let job: ProTask, began = Date()
  private var result: URL?
  private var finished = false, quiet = false
  /// The Mac must not fall asleep in the middle of a long film.
  private var awake: NSObjectProtocol?

  static func desktop() throws -> URL {
    guard let url = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { throw CocoaError(.fileNoSuchFile) }
    return url
  }

  /// `quiet`: there is no new file to show at the end.
  static func run(_ title: String, _ job: ProTask, quiet: Bool = false, completion: ((URL?) -> Void)? = nil) {
    let item = ProProgress(title, job)
    item.quiet = quiet
    open.append(item)
    job.start(progress: { [weak item] value in item?.update(value) }) { outcome in
      item.finish(outcome)
      completion?(try? outcome.get())
    }
  }

  /// Asks before a new movie would be lost. True: the app may quit.
  static func mayQuit() -> Bool {
    let running = open.filter { !$0.finished && !$0.quiet }.count
    guard running > 0 else { return true }
    let alert = NSAlert()
    alert.messageText = running == 1 ? "Ein Video wird noch gespeichert" : "\(running) Videos werden noch gespeichert"
    alert.addButton(withTitle: "Weiter speichern")
    alert.addButton(withTitle: "Trotzdem beenden")
    return alert.runModal() == .alertSecondButtonReturn
  }

  private init(_ title: String, _ job: ProTask) {
    self.job = job
    super.init()
    awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: title)
    let size = NSSize(width: 420, height: 136)
    window = ProLook.window(size, title, delegate: self, min: size)
    window.styleMask.remove([.closable, .resizable, .miniaturizable])
    let stack = ProLook.fill(window)
    ProLook.add(stack, label, gap: 8)
    ProLook.add(stack, meter, gap: 12)
    meter.heightAnchor.constraint(equalToConstant: 8).isActive = true
    ProLook.add(stack, ProLook.row([ProLook.space(), button]))
    button.target = self
    button.action = #selector(press)
    update(0)
    // The video keeps the keyboard.
    window.orderFront(nil)
  }

  private func update(_ value: Double) {
    meter.value = value
    let gone = Date().timeIntervalSince(began), rest = value > 0.02 ? gone / value * (1 - value) : 0
    label.stringValue = "\(Int(value * 100)) %" + (gone > 4 && rest > 90 ? " · noch etwa \(Int((rest / 60).rounded(.up))) Minuten" : "")
  }

  private func finish(_ outcome: Result<URL, Error>) {
    finished = true
    if let activity = awake { ProcessInfo.processInfo.endActivity(activity) }
    awake = nil
    switch outcome {
    case .success where quiet: dismiss()
    case .success(let url):
      result = url
      update(1)
      label.stringValue = "Auf dem Schreibtisch: " + url.lastPathComponent
      button.title = "Im Finder zeigen"
      button.invalidateIntrinsicContentSize()
      // Whoever doesn't want to see it in the Finder closes the box with the red button or Escape.
      window.styleMask.insert(.closable)
      // The one of the system stays grey as long as the film has the keyboard, so there is one that is always red.
      if let own = window.standardWindowButton(.closeButton), let bar = own.superview {
        let red = ProRedButton(frame: own.frame)
        red.target = self
        red.action = #selector(shut)
        red.autoresizingMask = own.autoresizingMask
        bar.addSubview(red)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(kind)?.isHidden = true }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.dismiss() }
    case .failure(ProMovieError.cancelled): dismiss()
    case .failure(let error):
      dismiss()
      ProMedia.notify(error.localizedDescription)
    }
  }

  @objc private func shut() { dismiss() }

  @objc private func press() {
    if let url = result { NSWorkspace.shared.activateFileViewerSelecting([url]); dismiss() }
    else if !finished { button.isEnabled = false; job.cancel() }
  }

  func windowWillClose(_ notification: Notification) { Self.open.removeAll { $0 === self } }

  private func dismiss() {
    window.orderOut(nil)
    Self.open.removeAll { $0 === self }
  }
}

extension ProProgress {
  /// ⌘E: the part between A and B of the active video as a new file on the desktop.
  static func exportLoop() {
    guard ProImageWindow.active == nil else { NSSound.beep(); return }
    let p = PlayerCore.active
    guard ProFiles.source(p) != nil, let url = p.info.currentURL else { NSSound.beep(); return }
    // With an effect the film is saved the way it is seen, without A and B all of it.
    if p.magic.wish.shapesFilm { ProRender.save(p, four: false); return }
    let a = p.abLoopA, b = p.abLoopB
    guard a > 0, b > 0 else {
      p.sendOSD(.custom("Setze zuerst A und B mit der Taste L"))
      return
    }
    do {
      let part = try ProMovie.segment(url, from: a, to: b)
      let job = try ProJob(part, edit: nil, stem: url.deletingPathExtension().lastPathComponent + " – AB", folder: desktop())
      run("A/B-Bereich exportieren", job)
    } catch ProMovieError.tooShort {
      p.sendOSD(.custom(ProMovieError.tooShort.localizedDescription))
    } catch { ProMedia.notify(error.localizedDescription) }
  }
}

/// A round red button with a cross, also in a window that is not in front.
final class ProRedButton: NSButton {
  override init(frame: NSRect) {
    super.init(frame: frame)
    title = ""
    isBordered = false
    toolTip = "Schließen"
    setAccessibilityLabel("Schließen")
  }
  required init?(coder: NSCoder) { nil }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let side = min(bounds.width, bounds.height, 13), r = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    (isHighlighted ? NSColor(pro: 0xC9423A) : NSColor(pro: 0xFF5F57)).setFill()
    NSBezierPath(ovalIn: r).fill()
    let cross = NSBezierPath(), i = r.insetBy(dx: side * 0.31, dy: side * 0.31)
    cross.move(to: NSPoint(x: i.minX, y: i.minY)); cross.line(to: NSPoint(x: i.maxX, y: i.maxY))
    cross.move(to: NSPoint(x: i.minX, y: i.maxY)); cross.line(to: NSPoint(x: i.maxX, y: i.minY))
    cross.lineWidth = 1.3
    cross.lineCapStyle = .round
    NSColor(pro: 0x5A0B07).setStroke()
    cross.stroke()
  }
}
