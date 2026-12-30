//
//  ProKeep.swift
//  IINA Pro
//
//  Hold K while a good scene plays: ⌘E puts all of these scenes into one new film on the desktop.
//  Hold D while something plays that has to go, such as an intro: ⌘E takes it out of the film itself. Everything is copied and never encoded.
//

import Cocoa

final class ProKeep {
  /// What the marked scenes are for. A film has only one kind of them, until they are reset.
  enum Kind {
    case keep, cut
    var name: String { self == .keep ? "Keep" : "Delete" }
    var letter: String { self == .keep ? "K" : "D" }
    var tool: ProTool { self == .keep ? .keepKey : .cutKey }
  }
  struct Marks {
    var kind: Kind
    var parts: [ProScene]
  }
  /// The scenes of every file. They are written down at once, so hours of work outlive the app.
  private static var all = read() { didSet { write() } }

  private static let file = Utility.appSupportDirUrl.appendingPathComponent("Keep-v1.json")
  private struct Line: Codable { var cut: Bool, parts: [[Double]], size: Int, changed: Double, used: Double }
  private static var lines = [String: Line]()
  /// Which film it was. Scenes of another one with the same name mean nothing.
  private static func facts(_ path: String) -> (size: Int, changed: Double)? {
    guard let a = try? FileManager.default.attributesOfItem(atPath: path), let size = a[.size] as? Int, let date = a[.modificationDate] as? Date else { return nil }
    return (size, date.timeIntervalSince1970)
  }
  private static func read() -> [String: Marks] {
    guard let data = try? Data(contentsOf: file), let found = try? JSONDecoder().decode([String: Line].self, from: data) else { return [:] }
    lines = found
    return found.mapValues { line in Marks(kind: line.cut ? .cut : .keep, parts: line.parts.filter { $0.count == 2 && $0[0] < $0[1] }.map { ProScene(a: $0[0], b: $0[1]) }) }
  }
  private static func write() {
    var new = [String: Line]()
    for (path, marks) in all where !marks.parts.isEmpty {
      let parts = marks.parts.map { [$0.a, $0.b] }
      if let old = lines[path], old.parts == parts, old.cut == (marks.kind == .cut) { new[path] = old; continue }
      guard let f = facts(path) else { continue }
      new[path] = Line(cut: marks.kind == .cut, parts: parts, size: f.size, changed: f.changed, used: Date().timeIntervalSince1970)
    }
    if new.count > 500 { for old in new.sorted(by: { $0.value.used < $1.value.used }).prefix(new.count - 500) { new[old.key] = nil } }
    lines = new
    do { try JSONEncoder().encode(new).write(to: file, options: .atomic) } catch { Logger.log("Keep: \(error.localizedDescription)", level: .error) }
  }
  /// The film was changed since its scenes were marked.
  private static func isOther(_ path: String) -> Bool {
    guard let line = lines[path], let f = facts(path) else { return false }
    return f.size != line.size || abs(f.changed - line.changed) > 1
  }
  static func moved(from old: String, to new: String) {
    guard let marks = all[old] else { return }
    if let line = lines[old] { lines[new] = line }
    var next = all
    next[old] = nil
    next[new] = marks
    all = next
  }
  static func forget(_ path: String) { all[path] = nil }

  private struct Hold {
    let key: UInt16, kind: Kind
    var path: String, length: Double, from: Double, last: Double, clock: Double
    /// All that was held in one go, before the film jumped.
    var gone = 0.0
    var told = 0.0
  }

  private unowned let player: PlayerCore
  private var hold: Hold?
  private var timer: Timer?
  /// A and B when the last scene was marked. Whoever sets them after that wants to save them.
  private var loop = [0.0, 0.0]

  init(_ player: PlayerCore) { self.player = player }

  private var path: String? {
    guard player.info.state.loaded, let url = player.info.currentURL, url.isFileURL else { return nil }
    return url.path
  }
  private var now: Double { player.mpv.getFlag(MPVProperty.eofReached) ? player.info.videoDuration?.second ?? 0 : player.mpv.getDouble(MPVProperty.timePos) }

  /// The scenes of the film that plays.
  var marks: Marks? { path.flatMap { Self.all[$0] } }
  /// A film was opened: its scenes from the last time are there again, unless the file is another one by now.
  func opened() {
    guard let path = path, Self.all[path] != nil else { return }
    if Self.isOther(path) { Self.all[path] = nil }
    show()
  }
  /// The same with the one that is held right now.
  var shown: [ProScene] {
    let parts = marks?.parts ?? []
    guard let h = hold, h.path == path else { return parts }
    return ProExact.tidy(parts + [ProScene(a: h.from, b: max(h.from, h.last))])
  }
  /// Red instead of green: these scenes go away.
  var isCut: Bool { (hold.flatMap { $0.path == path ? $0.kind : nil } ?? marks?.kind) == .cut }
  /// A and B are newer than the scenes.
  func isOlder(than a: Double, _ b: Double) -> Bool { a > 0 && b > 0 && loop != [a, b] }

  // MARK: Keys

  /// K and D mark as long as they are held. As long as there are scenes of the one, the other does nothing.
  func down(_ event: NSEvent) -> Bool {
    guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
    let kind: Kind
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "k": kind = .keep
    case "d": kind = .cut
    default: return false
    }
    guard kind.tool.on else { return true }
    guard !event.isARepeat, hold == nil, let path = path, Self.all[path].map({ $0.kind == kind }) ?? true else { return true }
    let t = now
    // An intro begins at the very first picture, however late the finger was.
    hold = Hold(key: event.keyCode, kind: kind, path: path, length: player.info.videoDuration?.second ?? 0, from: t < (kind == .cut ? 0.6 : 0.08) ? 0 : t, last: t,
                clock: ProcessInfo.processInfo.systemUptime)
    let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in self?.step() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    step()
    return true
  }

  func up(_ event: NSEvent) -> Bool {
    guard let h = hold, event.keyCode == h.key else { return false }
    stop()
    return true
  }

  /// The key was let go, or the window has lost the keyboard.
  func stop() {
    guard hold != nil else { return }
    step()
    timer?.invalidate()
    timer = nil
    guard let h = hold else { return }
    hold = nil
    let long = h.gone + h.last - h.from
    if long < 0.12 {
      player.magic.tell(h.kind == .keep ? "Hold K while a good scene plays" : "Hold D while something plays that has to go")
      show()
      return
    }
    put(h)
    say(h.kind)
  }

  private func step() {
    guard var h = hold else { return }
    let clock = ProcessInfo.processInfo.systemUptime
    guard player.info.state.loaded else { h.clock = clock; hold = h; return }
    let t = now, went = clock - h.clock
    if path != h.path {
      // The next film came while the key was down. The scene goes until the end, and on in the new one.
      put(h)
      guard let new = path else { return }
      guard Self.all[new].map({ $0.kind == h.kind }) ?? true else { timer?.invalidate(); (timer, hold) = (nil, nil); show(); return }
      h.gone += h.last - h.from
      (h.path, h.length, h.from) = (new, player.info.videoDuration?.second ?? 0, t < 0.3 ? 0 : t)
    } else if t < h.last - 0.05 || t > h.last + went * max(1, player.info.playSpeed) + 0.6 {
      if clock - player.mpv.proAsked < 2.5 {
        // Somebody jumps with the key held down: the band comes along, there and back.
        h.from = min(h.from, t)
      } else {
        // A loop went back.
        put(h)
        h.gone += h.last - h.from
        h.from = t
      }
    }
    h.last = t
    h.clock = clock
    if clock - h.told > 0.15 {
      h.told = clock
      player.magic.tell("● \(h.kind.name) " + Self.time(h.gone + h.last - h.from))
    }
    hold = h
    show()
  }

  // MARK: The list

  private func put(_ h: Hold) {
    var one = ProScene(a: h.from, b: h.last)
    // The last pictures of a film go by faster than anybody can look.
    if h.length > 0, h.length - one.b < 0.3, one.length > 0.12 { one.b = h.length }
    guard one.length > 0.02 else { return }
    Self.all[h.path] = Marks(kind: h.kind, parts: ProExact.tidy((Self.all[h.path]?.parts ?? []) + [one], length: h.length > 0 ? h.length : .infinity))
    loop = [player.abLoopA, player.abLoopB]
    show()
  }

  /// Back to 0: this film has no scenes of this kind any more. They stay after saving, so only this takes them away.
  func reset(_ kind: Kind) {
    guard (hold?.kind ?? marks?.kind ?? kind) == kind else { return }
    timer?.invalidate()
    (timer, hold) = (nil, nil)
    if let path = path { Self.all[path] = nil }
    say(kind)
    show()
  }

  private func say(_ kind: Kind) {
    let parts = marks?.parts ?? []
    player.magic.tell(parts.isEmpty ? kind.name + " · 0" : kind.name + " · " + (parts.count == 1 ? "1 scene" : "\(parts.count) scenes") + " · " + Self.time(ProExact.total(parts)))
  }
  private func show() { player.mainWindow.proKeepChanged() }

  static func time(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s - Double(Int(s) / 60 * 60)) }
}

// MARK: - Saving

/// Copies the parts into a new file. `over`: it takes the place of the old one, which goes to the trash.
final class ProCutJob: ProTask {
  private let source: URL, parts: [ProScene], near: Bool, stem: String, folder: URL?, sound: Int, lock = NSLock()
  private var stopped = false

  /// `sound`: the language that plays, for films that have to be repacked. `folder`: nil to change the film itself.
  init(_ source: URL, _ parts: [ProScene], near: Bool, stem: String, folder: URL?, sound: Int) {
    (self.source, self.parts, self.near, self.stem, self.folder, self.sound) = (source, parts, near, stem, folder, sound)
  }

  private var goes: Bool {
    lock.lock()
    defer { lock.unlock() }
    return !stopped
  }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var told = 0.0
      let result = Result { () -> URL in
        let fm = FileManager.default
        // On the same disk as the film, then nothing has to be copied twice.
        var room: URL?
        if folder == nil { room = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: source, create: true) }
        defer { if let room = room { try? fm.removeItem(at: room) } }
        let temp = (room ?? fm.temporaryDirectory).appendingPathComponent(UUID().uuidString)
        let made = try ProExact.cut(source, parts, near: near, temp, sound: sound) { value in
          let clock = ProcessInfo.processInfo.systemUptime
          if clock - told > 0.1 { told = clock; DispatchQueue.main.async { progress(value) } }
          return self.goes
        }
        defer { try? fm.removeItem(at: made) }
        if let folder = folder { return try ProJob.place(made, in: folder, stem: stem, ext: made.pathExtension) }
        return try Self.replace(source, made)
      }
      DispatchQueue.main.async {
        if case .failure(let error) = result, (error as? CocoaError)?.code == .userCancelled { done(.failure(ProMovieError.cancelled)) } else { done(result) }
      }
    }
  }

  func cancel() {
    lock.lock()
    stopped = true
    lock.unlock()
  }

  /// The new film gets the name, the tags, the prompt and the date of the old one. If anything goes wrong the old one stays where it is.
  static func replace(_ old: URL, _ made: URL) throws -> URL {
    let fm = FileManager.default, folder = old.deletingLastPathComponent(), one = old.pathExtension.lowercased(), other = made.pathExtension.lowercased()
    let relatives = ["mp4", "m4v", "mov", "m4a", "m4b"], same = one == other || relatives.contains(one) && relatives.contains(other)
    guard let size = try? made.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw CocoaError(.fileWriteUnknown) }
    let wait = folder.appendingPathComponent("." + UUID().uuidString).appendingPathExtension(same ? old.pathExtension : other)
    try fm.moveItem(at: made, to: wait)
    var trashed: NSURL?
    do {
      _ = copyfile(old.path, wait.path, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL))
      let facts = try fm.attributesOfItem(atPath: old.path)
      try? fm.setAttributes(facts.filter { $0.key == .creationDate || $0.key == .posixPermissions }, ofItemAtPath: wait.path)
      try fm.trashItem(at: old, resultingItemURL: &trashed)
      if same {
        try fm.moveItem(at: wait, to: old)
        return old
      }
      return try ProJob.place(wait, in: folder, stem: old.deletingPathExtension().lastPathComponent, ext: other)
    } catch {
      try? fm.removeItem(at: wait)
      if let back = trashed as URL?, !fm.fileExists(atPath: old.path) { try? fm.moveItem(at: back, to: old) }
      throw error
    }
  }
}

/// ⌘E. It asks only before it changes the film itself. One green light says that it worked, two that nothing was saved.
enum ProSave {
  private static var busy = Set<String>()

  static func start() {
    guard ProImageWindow.active == nil else { return }
    let p = PlayerCore.active
    guard p.info.state.loaded else { return }
    guard ProFiles.source(p) != nil, let url = p.info.currentURL else { failed(p); return }
    // The same film is still being saved, its light comes at the end.
    guard !busy.contains(url.path) else { return }
    p.keep.stop()
    let a = p.abLoopA, b = p.abLoopB, sound = p.mpv.real("current-tracks/audio/ff-index").flatMap { Int($0) } ?? -1
    if let marks = p.keep.marks, !marks.parts.isEmpty, !p.keep.isOlder(than: a, b) {
      if marks.kind == .cut { shorten(p, url, marks.parts, sound) } else { save(p, url, marks.parts, true, " – Keep", sound) }
    } else if a > 0, b > 0 { save(p, url, [ProScene(a: min(a, b), b: max(a, b))], false, " – AB", sound) }
    else { failed(p) }
  }

  private static func told(_ result: Result<URL, Error>) { if case .failure(let error) = result { Logger.log("Keep: \(error.localizedDescription)", level: .error) } }
  private static func failed(_ p: PlayerCore) { ProGlow.show(ProGlow.green, p.mainWindow.window, times: 2) }

  private static func save(_ p: PlayerCore, _ url: URL, _ parts: [ProScene], _ near: Bool, _ end: String, _ sound: Int) {
    guard ProExact.total(parts) >= 0.1, let desktop = try? ProProgress.desktop() else { failed(p); return }
    busy.insert(url.path)
    ProProgress.still(ProCutJob(url, parts, near: near, stem: url.deletingPathExtension().lastPathComponent + end, folder: desktop, sound: sound)) { result in
      busy.remove(url.path)
      if case .success = result { ProGlow.show(ProGlow.green, p.mainWindow.window) } else { told(result); failed(p) }
    }
  }

  /// Takes the marked parts out of the film that plays.
  private static func shorten(_ p: PlayerCore, _ url: URL, _ parts: [ProScene], _ sound: Int) {
    let length = p.info.videoDuration?.second ?? 0, rest = ProExact.rest(parts, length)
    guard length > 0, ProExact.total(rest) >= 0.1 else { failed(p); return }
    let alert = NSAlert()
    alert.messageText = "Overwrite this clip?"
    alert.informativeText = "“\(url.lastPathComponent)” gets \(ProKeep.time(length - ProExact.total(rest))) shorter. The old version goes to the Trash."
    alert.addButton(withTitle: "Overwrite")
    alert.proCancel()
    guard alert.runModal() == .alertFirstButtonReturn, !busy.contains(url.path) else { return }
    busy.insert(url.path)
    ProFiles.shared.hold(url.path, true)
    ProProgress.still(ProCutJob(url, rest, near: true, stem: "", folder: nil, sound: sound)) { result in
      busy.remove(url.path)
      ProFiles.shared.hold(url.path, false)
      guard case .success(let made) = result else { told(result); failed(p); return }
      ProKeep.forget(url.path)
      if made.path != url.path { ProSessions.shared.moved(from: url.path, to: made.path) }
      show(p, url, made, parts)
      ProGlow.show(ProGlow.green, p.mainWindow.window)
    }
  }

  /// The player goes on at the same place in the new film.
  private static func show(_ p: PlayerCore, _ old: URL, _ new: URL, _ gone: [ProScene]) {
    let place = p.info.playlist.firstIndex { $0.filename == old.path }
    p.proLastList = p.proLastList?.map { $0 == old.path ? new.path : $0 }
    guard p.info.state.loaded, p.info.currentURL == old, p.mpv.getString(MPVProperty.path) == old.path else {
      // Another film plays by now, only the list has to know the new name.
      if new.path != old.path, let i = place { p.addToPlaylist(paths: [new.path], at: i); p.playlistRemove(i + 1) }
      return
    }
    let playing = p.info.state == .playing
    p.keep.stop()
    // These times mean something else now.
    p.proSuspended = nil
    p.proLoop(0, 0)
    guard var state = ProVideo(p) else { return }
    let time = state.position
    state.path = new.path
    state.position = max(0, time - gone.reduce(0) { $0 + max(0, min($1.b, time) - $1.a) })
    (p.proLastVideo, p.proPending, p.proGeometry, p.proResumeMove) = (nil, state, state, playing)
    let here = p.mpv.getInt(MPVProperty.playlistPos)
    if new.path != old.path {
      p.addToPlaylist(paths: [new.path], at: here + 1)
      p.mpv.setInt(MPVProperty.playlistPos, here + 1)
      p.playlistRemove(here)
    } else { _ = p.mpv.command(rawString: "playlist-play-index current") }
    p.getPlaylist()
    p.mainWindow.proKeepChanged()
  }
}
