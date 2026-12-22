//
//  ProPromptUI.swift
//  IINA Pro
//
//  Prompt box, comparison and export progress.
//

import AVKit
import Cocoa
import UniformTypeIdentifiers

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
      cell.show(items[path.item])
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
    if dragged != nil { return .move }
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

final class ProStripCell: NSCollectionViewItem {
  var remove: (() -> Void)?
  private let picture = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private let close = NSButton()

  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 84))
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

  func show(_ item: ProStrip.Item) {
    _ = view
    picture.image = item.image
    label.stringValue = item.title
    view.toolTip = item.tip
  }

  func closeContains(_ event: NSEvent) -> Bool { close.bounds.contains(close.convert(event.locationInWindow, from: nil)) }
  @objc private func removeItem() { remove?() }
}

// MARK: - Entry points

final class ProPrompts {
  static let shared = ProPrompts()
  private var opened = [ProPromptWindow]()
  private var loaded: ProPromptStore?

  var store: ProPromptStore? {
    if let store = loaded { return store }
    do {
      let store = try ProPromptStore(root: Utility.appSupportDirUrl.appendingPathComponent("Prompts", isDirectory: true),
                                     temp: FileManager.default.temporaryDirectory.appendingPathComponent("IINAProPrompt", isDirectory: true))
      loaded = store
      if store.unreadable > 0 {
        ProMedia.notify("\(store.unreadable) gespeicherte Prompts sind nicht lesbar. Sie bleiben unverändert erhalten.")
      }
      return store
    } catch {
      NSApp.presentError(error)
      return nil
    }
  }

  func open(_ url: URL) {
    let type = Utility.mediaType(forExtension: url.pathExtension.lowercased())
    guard url.isFileURL, type == .video || type == .audio, FileManager.default.isReadableFile(atPath: url.path) else {
      ProMedia.notify("Ein Prompt lässt sich nur zu Video- und Audiodateien speichern.")
      return
    }
    NSApp.activate(ignoringOtherApps: true)
    let path = url.standardizedFileURL.path
    if let window = opened.first(where: { $0.prompt.path == path }) { window.focus(); return }
    guard let store = store else { return }
    let window = ProPromptWindow(store, store.record(for: url, isAudio: type == .audio))
    opened.append(window)
    window.focus()
  }

  func openCurrent() {
    guard let url = PlayerCore.active.info.currentURL, url.isFileURL else { NSSound.beep(); return }
    open(url)
  }

  func closed(_ window: ProPromptWindow) {
    opened.removeAll { $0 === window }
    NotificationCenter.default.post(name: .proPromptChanged, object: nil)
  }

  /// The file was renamed or moved inside the app.
  func moved(from old: String, to new: String) {
    for window in opened where window.prompt.path == old { window.follow(new) }
    guard let store = store else { return }
    for value in store.all.values where value.path == old {
      var copy = value
      copy.path = new
      try? store.save(copy)
    }
  }

  func quit() {
    opened.forEach { $0.save() }
    loaded?.clearTemp()
  }
}

extension Notification.Name {
  static let proPromptChanged = Notification.Name("ProPromptChanged")
}

// MARK: - Prompt box

final class ProPromptWindow: NSObject, NSWindowDelegate, NSTextViewDelegate, NSComboBoxDelegate {
  private(set) var prompt: ProPrompt
  private let store: ProPromptStore
  private let window = ProToolWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 760),
                                     styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  private var strips = [ProKind: ProStrip]()
  private var counts = [ProKind: NSTextField]()
  private let body = ProPromptWindow.editor()
  private let speech = ProPromptWindow.editor()
  private let model = NSComboBox()
  private let resolution = NSComboBox()
  private let length = NSComboBox()
  private let format = NSComboBox()
  private let status = NSTextField(labelWithString: "")
  private let queue = OperationQueue()
  private var pending: Timer?
  private var stored: ProPrompt

  init(_ store: ProPromptStore, _ prompt: ProPrompt) {
    self.store = store
    self.prompt = prompt
    stored = prompt
    super.init()
    queue.maxConcurrentOperationCount = 1
    build()
    show()
  }

  func focus() {
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(body.documentView)
  }

  func follow(_ path: String) {
    prompt.path = path
    window.title = "Prompt · " + prompt.name
  }

  private static func editor() -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.borderType = .bezelBorder
    if let view = scroll.documentView as? NSTextView {
      view.isRichText = false
      view.importsGraphics = false
      view.allowsUndo = true
      view.usesFindBar = true
      view.font = .systemFont(ofSize: 13)
      view.textContainerInset = NSSize(width: 4, height: 6)
      // A prompt must stay exactly as pasted.
      view.isAutomaticQuoteSubstitutionEnabled = false
      view.isAutomaticDashSubstitutionEnabled = false
      view.isAutomaticTextReplacementEnabled = false
      view.isAutomaticSpellingCorrectionEnabled = false
      view.isContinuousSpellCheckingEnabled = false
      view.isAutomaticLinkDetectionEnabled = false
      view.isAutomaticDataDetectionEnabled = false
    }
    return scroll
  }

  private func text(_ scroll: NSScrollView) -> NSTextView { scroll.documentView as! NSTextView }

  private func heading(_ title: String, _ extra: [NSView] = []) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .boldSystemFont(ofSize: 13)
    let space = NSView()
    space.setContentHuggingPriority(.init(1), for: .horizontal)
    let row = NSStackView(views: [label, space] + extra)
    row.orientation = .horizontal
    return row
  }

  private func button(_ title: String, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded
    b.controlSize = .small
    b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    return b
  }

  private func build() {
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.title = "Prompt · " + prompt.name
    window.minSize = NSSize(width: 520, height: 600)
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 7
    stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
    stack.translatesAutoresizingMaskIntoConstraints = false
    func add(_ view: NSView, gap: CGFloat = 7) {
      stack.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
      stack.setCustomSpacing(gap, after: view)
    }
    add(heading(prompt.name, [button("Vom letzten übernehmen", #selector(takeOver)), button("Vergleichen …", #selector(compare))]), gap: 12)

    let kinds: [(ProKind, String, String)] = prompt.isAudio
      ? [(.audio, "Audios", "WAV oder MP3 hier hineinziehen")]
      : [(.image, "Bilder", "Bilder hier hineinziehen"), (.video, "Videos", "Videos hier hineinziehen")]
    for (kind, title, hint) in kinds {
      let count = NSTextField(labelWithString: "")
      count.textColor = .secondaryLabelColor
      counts[kind] = count
      let plus = button("Hinzufügen …", #selector(choose(_:)))
      plus.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
      add(heading(title, [count, plus]))
      let strip = ProStrip(hint: hint, acceptsFiles: true)
      strips[kind] = strip
      strip.dropped = { [weak self] urls, index in self?.importFiles(urls, kind, at: index) }
      strip.reordered = { [weak self] from, to in self?.reorder(kind, from, to) }
      strip.removed = { [weak self] index in self?.remove(kind, index) }
      strip.opened = { [weak self] index in
        guard let self = self, let url = self.file(kind, index) else { return }
        ProPeek.show(url, kind: kind)
      }
      strip.fileFor = { [weak self] index in self?.file(kind, index) }
      add(strip, gap: 12)
    }

    let copy = button("Kopieren", #selector(copyPrompt))
    if prompt.isAudio {
      add(heading("Text", [button("Kopieren", #selector(copySpeech))]))
      add(speech, gap: 12)
      speech.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
      addModel(add)
      add(heading("Prompt", [copy]))
      add(body, gap: 8)
      speech.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true
    } else {
      add(heading("Prompt", [copy]))
      add(body, gap: 12)
      let row = NSStackView()
      row.orientation = .horizontal
      row.distribution = .fillEqually
      row.spacing = 10
      let boxes: [(String, NSComboBox, [String])] = [
        ("Auflösung", resolution, ["480p", "720p", "1080p", "1440p", "4K"]),
        ("Länge", length, ["4 s", "5 s", "8 s", "10 s", "12 s", "15 s", "20 s", "30 s"]),
        ("Format", format, ["16:9", "9:16", "1:1", "4:3", "3:4", "21:9"])
      ]
      for (title, box, values) in boxes {
        box.addItems(withObjectValues: values)
        box.numberOfVisibleItems = 10
        box.completes = false
        box.delegate = self
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        let column = NSStackView(views: [label, box])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 3
        box.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        row.addArrangedSubview(column)
      }
      add(row, gap: 12)
      addModel(add)
    }
    body.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
    body.setContentHuggingPriority(.init(1), for: .vertical)
    status.textColor = .secondaryLabelColor
    status.font = .systemFont(ofSize: 11)
    status.lineBreakMode = .byTruncatingTail
    status.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    add(status)

    let host = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 760))
    host.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: host.leadingAnchor), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
      stack.topAnchor.constraint(equalTo: host.topAnchor), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor)
    ])
    window.contentView = host
    text(body).delegate = self
    text(speech).delegate = self
    if let area = NSScreen.main?.visibleFrame, area.height < 800 {
      window.setContentSize(NSSize(width: 640, height: max(600, area.height - 60)))
    }
    window.center()
  }

  private func addModel(_ add: (NSView, CGFloat) -> Void) {
    add(heading("Modell"), 7)
    model.placeholderString = prompt.isAudio ? "Name des Modells" : "z. B. Seedance 2.5"
    model.addItems(withObjectValues: store.models)
    model.completes = true
    model.delegate = self
    add(model, 12)
  }

  private func show() {
    text(body).string = prompt.prompt
    text(speech).string = prompt.text
    model.stringValue = prompt.model
    resolution.stringValue = prompt.resolution
    length.stringValue = prompt.length
    format.stringValue = prompt.format
    ProKind.allCases.forEach(showRefs)
  }

  private func showRefs(_ kind: ProKind) {
    guard let strip = strips[kind] else { return }
    strip.items = prompt[kind].enumerated().map { index, ref in
      let symbol = kind == .audio ? "waveform" : kind == .video ? "film" : "photo"
      return ProStrip.Item(title: label(kind, index),
                           image: ref.thumb.flatMap { NSImage(data: $0) } ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
                           tip: ref.name + "\nKlicken zum Ansehen, ziehen zum Verschieben oder in den Browser")
    }
    counts[kind]?.stringValue = "\(prompt[kind].count) von \(ProPrompt.limit)"
  }

  private func label(_ kind: ProKind, _ index: Int) -> String { kind.rawValue + String(index + 1) }

  private func file(_ kind: ProKind, _ index: Int) -> URL? {
    guard prompt[kind].indices.contains(index) else { return nil }
    do { return try store.export(prompt[kind][index], label: label(kind, index)) } catch {
      DispatchQueue.main.async { NSApp.presentError(error) }
      return nil
    }
  }

  // MARK: References

  @objc private func choose(_ sender: NSButton) {
    guard let kind = sender.identifier.flatMap({ ProKind(rawValue: $0.rawValue) }) else { return }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.beginSheetModal(for: window) { [weak self] answer in
      guard answer == .OK, let self = self else { return }
      self.importFiles(panel.urls, kind, at: self.prompt[kind].count)
    }
  }

  private static func fits(_ url: URL, _ kind: ProKind) -> Bool {
    let ext = url.pathExtension.lowercased()
    switch kind {
    case .image: return UTType(filenameExtension: ext)?.conforms(to: .image) == true
    case .video: return Utility.mediaType(forExtension: ext) == .video && ext != "gif"
    case .audio: return Utility.mediaType(forExtension: ext) == .audio
    }
  }

  private func importFiles(_ urls: [URL], _ kind: ProKind, at index: Int) {
    let good = urls.filter { Self.fits($0, kind) }
    guard !good.isEmpty else { say("Diese Dateiart passt hier nicht."); NSSound.beep(); return }
    say("Wird gesichert …")
    let store = self.store
    var position = index
    queue.addOperation {
      for url in good {
        let result = Result { try store.importFile(url, kind: kind) }
        DispatchQueue.main.async {
          switch result {
          case .failure(let error): self.say(url.lastPathComponent + ": " + error.localizedDescription)
          case .success(let ref):
            guard self.prompt[kind].count < ProPrompt.limit else {
              self.say("Höchstens \(ProPrompt.limit) je Art. „\(url.lastPathComponent)“ wurde nicht hinzugefügt.")
              return
            }
            let shifted = position < self.prompt[kind].count ? position : nil
            self.prompt[kind].insert(ref, at: min(position, self.prompt[kind].count))
            position += 1
            self.showRefs(kind)
            self.save()
            if let first = shifted { self.warn(kind, from: first) }
          }
        }
      }
    }
  }

  private func reorder(_ kind: ProKind, _ from: Int, _ to: Int) {
    guard prompt[kind].indices.contains(from), prompt[kind].indices.contains(to) else { return }
    let ref = prompt[kind].remove(at: from)
    prompt[kind].insert(ref, at: to)
    showRefs(kind)
    save()
    warn(kind, from: min(from, to), through: max(from, to))
  }

  private func remove(_ kind: ProKind, _ index: Int) {
    guard prompt[kind].indices.contains(index) else { return }
    let used = mentioned(kind, from: index, through: prompt[kind].count - 1)
    if !used.isEmpty {
      let alert = NSAlert()
      alert.messageText = label(kind, index) + " entfernen?"
      alert.informativeText = "Dein Prompt nennt " + used.joined(separator: ", ") + ". Die Nummern dahinter rutschen eins nach vorn, der Text ändert sich nicht."
      alert.addButton(withTitle: "Entfernen")
      alert.addButton(withTitle: "Abbrechen")
      guard alert.runModal() == .alertFirstButtonReturn, prompt[kind].indices.contains(index) else { return }
    }
    prompt[kind].remove(at: index)
    showRefs(kind)
    save()
  }

  private func mentioned(_ kind: ProKind, from: Int, through: Int) -> [String] {
    guard from <= through else { return [] }
    let all = text(body).string + " " + text(speech).string
    return (from...through).filter {
      all.range(of: "\\b" + kind.rawValue + "\\s?\($0 + 1)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }.map { label(kind, $0) }
  }

  private func warn(_ kind: ProKind, from: Int, through: Int? = nil) {
    let used = mentioned(kind, from: from, through: through ?? prompt[kind].count - 1)
    if !used.isEmpty { say("Achtung: Neue Reihenfolge. Prüfe im Prompt " + used.joined(separator: ", ") + ".") }
  }

  // MARK: Saving

  func textDidChange(_ notification: Notification) { schedule() }
  func controlTextDidChange(_ notification: Notification) { schedule() }
  func comboBoxSelectionDidChange(_ notification: Notification) {
    // The field receives the chosen value after this call.
    DispatchQueue.main.async { [weak self] in self?.schedule() }
  }

  private func schedule() {
    pending?.invalidate()
    pending = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.save() }
  }

  private func say(_ message: String) { status.stringValue = message }

  func save() {
    pending?.invalidate()
    pending = nil
    prompt.prompt = text(body).string
    prompt.text = text(speech).string
    prompt.model = model.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    prompt.resolution = resolution.stringValue
    prompt.length = length.stringValue
    prompt.format = format.stringValue
    guard prompt != stored, !(prompt.isEmpty && store.all[prompt.id] == nil) else { return }
    prompt.changed = Date()
    do {
      try store.save(prompt)
      stored = prompt
      say("Gesichert")
    } catch { say("Nicht gesichert: " + error.localizedDescription) }
  }

  func windowWillClose(_ notification: Notification) {
    save()
    ProPrompts.shared.closed(self)
  }

  // MARK: Actions

  private func copy(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
    say("Kopiert")
  }

  @objc private func copyPrompt() { copy(text(body).string) }
  @objc private func copySpeech() { copy(text(speech).string) }

  @objc private func takeOver() {
    save()
    guard let last = store.latest(isAudio: prompt.isAudio, except: prompt.id) else {
      say("Es gibt noch keinen anderen gespeicherten Prompt.")
      return
    }
    if !prompt.isEmpty {
      let alert = NSAlert()
      alert.messageText = "Prompt von „\(last.name)“ übernehmen?"
      alert.informativeText = "Text, Dateien und Einstellungen in diesem Kasten werden ersetzt."
      alert.addButton(withTitle: "Übernehmen")
      alert.addButton(withTitle: "Abbrechen")
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    prompt.adopt(last)
    show()
    save()
    say("Übernommen von " + last.name)
  }

  @objc private func compare() {
    save()
    ProCompare.open(store, left: store.latest(isAudio: prompt.isAudio, except: prompt.id)?.id, right: prompt.id)
  }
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
    let window = ProToolWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                               backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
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
  private let store: ProPromptStore
  private let window = ProToolWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
                                     styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  private let menus = [NSPopUpButton(), NSPopUpButton()]
  private let sides = [NSTextView.scrollableTextView(), NSTextView.scrollableTextView()]
  private let note = NSTextField(labelWithString: "")
  private let list: [ProPrompt]

  static func open(_ store: ProPromptStore, left: String?, right: String?) {
    guard store.all.values.filter({ !$0.isEmpty }).count > 1 else {
      ProMedia.notify("Zum Vergleichen brauchst du mindestens zwei gespeicherte Prompts.")
      return
    }
    let item = ProCompare(store, left, right)
    open.append(item)
    item.window.makeKeyAndOrderFront(nil)
  }

  private init(_ store: ProPromptStore, _ left: String?, _ right: String?) {
    self.store = store
    list = store.all.values.filter { !$0.isEmpty }.sorted { $0.changed > $1.changed }
    super.init()
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.title = "Prompts vergleichen"
    window.minSize = NSSize(width: 620, height: 360)
    let date = DateFormatter()
    date.dateStyle = .short
    date.timeStyle = .short
    let columns = (0..<2).map { side -> NSStackView in
      let menu = menus[side]
      for value in list {
        // Added directly because the pop-up button merges equal titles.
        menu.menu?.addItem(NSMenuItem(title: value.name + " · " + date.string(from: value.changed), action: nil, keyEquivalent: ""))
      }
      let wanted = side == 0 ? left : right
      menu.selectItem(at: list.firstIndex { $0.id == wanted } ?? min(1 - side, list.count - 1))
      menu.target = self
      menu.action = #selector(refresh)
      menu.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      let view = sides[side].documentView as! NSTextView
      view.isEditable = false
      view.isRichText = false
      view.usesFindBar = true
      view.textContainerInset = NSSize(width: 6, height: 8)
      let column = NSStackView(views: [menu, sides[side]])
      column.orientation = .vertical
      column.spacing = 8
      sides[side].widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
      menu.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
      return column
    }
    let row = NSStackView(views: columns)
    row.distribution = .fillEqually
    row.alignment = .top
    row.spacing = 12
    note.textColor = .secondaryLabelColor
    let stack = NSStackView(views: [row, note])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.translatesAutoresizingMaskIntoConstraints = false
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 980, height: 640))
    host.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 14),
      stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -12),
      row.widthAnchor.constraint(equalTo: stack.widthAnchor),
      columns[0].heightAnchor.constraint(equalTo: row.heightAnchor),
      columns[1].heightAnchor.constraint(equalTo: row.heightAnchor)
    ])
    window.contentView = host
    window.center()
    refresh()
  }

  @objc private func refresh() {
    let texts = menus.map { list.indices.contains($0.indexOfSelectedItem) ? list[$0.indexOfSelectedItem].summary : "" }
    let marks = ProDiff.changes(texts[0], texts[1])
    for (side, ranges) in [marks.left, marks.right].enumerated() {
      let value = NSMutableAttributedString(string: texts[side], attributes: [
        .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor
      ])
      let color = (side == 0 ? NSColor.systemRed : NSColor.systemGreen).withAlphaComponent(0.32)
      for range in ranges where NSMaxRange(range) <= value.length { value.addAttribute(.backgroundColor, value: color, range: range) }
      (sides[side].documentView as? NSTextView)?.textStorage?.setAttributedString(value)
    }
    note.stringValue = marks.left.isEmpty && marks.right.isEmpty ? "Beide Prompts sind gleich."
      : "Rot steht nur links, grün nur rechts."
  }

  func windowWillClose(_ notification: Notification) { Self.open.removeAll { $0 === self } }
}

// MARK: - Export progress

final class ProProgress: NSObject, NSWindowDelegate {
  private static var open = [ProProgress]()
  private let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 112), styleMask: [.titled], backing: .buffered, defer: false)
  private let bar = NSProgressIndicator(frame: NSRect(x: 18, y: 54, width: 344, height: 18))
  private let label = NSTextField(labelWithString: "")
  private let button = NSButton(title: "Abbrechen", target: nil, action: nil)
  private let job: ProJob
  private var result: URL?
  private var finished = false

  static func desktop() throws -> URL {
    guard let url = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { throw CocoaError(.fileNoSuchFile) }
    return url
  }

  static func run(_ title: String, _ job: ProJob, completion: ((URL?) -> Void)? = nil) {
    let item = ProProgress(title, job)
    open.append(item)
    job.start(progress: { [weak item] value in item?.update(value) }) { outcome in
      item.finish(outcome)
      completion?(try? outcome.get())
    }
  }

  private init(_ title: String, _ job: ProJob) {
    self.job = job
    super.init()
    window.isReleasedWhenClosed = false
    window.title = title
    window.hidesOnDeactivate = false
    bar.isIndeterminate = false
    bar.maxValue = 1
    label.frame = NSRect(x: 18, y: 78, width: 344, height: 18)
    label.lineBreakMode = .byTruncatingMiddle
    button.bezelStyle = .rounded
    button.frame = NSRect(x: 238, y: 12, width: 130, height: 32)
    button.target = self
    button.action = #selector(press)
    [bar, label, button].forEach { window.contentView?.addSubview($0) }
    update(0)
    window.center()
    window.orderFront(nil)
  }

  private func update(_ value: Double) {
    bar.doubleValue = value
    label.stringValue = "\(Int(value * 100)) %"
  }

  private func finish(_ outcome: Result<URL, Error>) {
    finished = true
    switch outcome {
    case .success(let url):
      result = url
      update(1)
      label.stringValue = "Auf dem Schreibtisch: " + url.lastPathComponent
      button.title = "Im Finder zeigen"
      DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.dismiss() }
    case .failure(ProMovieError.cancelled): dismiss()
    case .failure(let error):
      dismiss()
      NSApp.presentError(error)
    }
  }

  @objc private func press() {
    if let url = result { NSWorkspace.shared.activateFileViewerSelecting([url]); dismiss() }
    else if !finished { button.isEnabled = false; job.cancel() }
  }

  private func dismiss() {
    window.orderOut(nil)
    Self.open.removeAll { $0 === self }
  }
}

extension ProProgress {
  /// ⌘E: the part between A and B of the active video as a new file on the desktop.
  static func exportLoop() {
    let p = PlayerCore.active
    guard ProFiles.source(p) != nil, let url = p.info.currentURL else { NSSound.beep(); return }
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
