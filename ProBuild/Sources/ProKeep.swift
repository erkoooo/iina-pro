//
//  ProKeep.swift
//  IINA Pro
//
//  Hold K while a good scene plays. ⌘E puts all of these scenes into one new film, copied and never encoded.
//

import Cocoa

final class ProKeep {
  /// The scenes of every file since the app was started.
  private static var all = [String: [ProScene]]()
  static func moved(from old: String, to new: String) { if let parts = all.removeValue(forKey: old) { all[new] = parts } }

  private struct Hold {
    let key: UInt16, erases: Bool
    var path: String, length: Double, from: Double, last: Double, clock: Double
    /// All that was held in one go, before the film jumped.
    var gone = 0.0
    var told = 0.0
  }

  private unowned let player: PlayerCore
  private var hold: Hold?
  private var timer: Timer?
  /// A and B when the last scene was kept. Whoever sets them after that wants to save them.
  private var loop = [0.0, 0.0]

  init(_ player: PlayerCore) { self.player = player }

  private var path: String? {
    guard player.info.state.loaded, let url = player.info.currentURL, url.isFileURL else { return nil }
    return url.path
  }
  private var now: Double { player.mpv.getFlag(MPVProperty.eofReached) ? player.info.videoDuration?.second ?? 0 : player.mpv.getDouble(MPVProperty.timePos) }

  /// The scenes of the film that plays.
  var parts: [ProScene] { path.flatMap { Self.all[$0] } ?? [] }
  /// The same with the one that is held right now.
  var shown: [ProScene] {
    guard let h = hold, h.path == path else { return parts }
    let one = ProScene(a: h.from, b: max(h.from, h.last))
    return h.erases ? ProExact.without(parts, one) : ProExact.tidy(parts + [one])
  }
  /// A and B are newer than the scenes.
  func isOlder(than a: Double, _ b: Double) -> Bool { a > 0 && b > 0 && loop != [a, b] }

  // MARK: Keys

  /// K keeps, with the shift key it takes away.
  func down(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    guard flags.isEmpty || flags == .shift, event.charactersIgnoringModifiers?.lowercased() == "k" else { return false }
    guard !event.isARepeat, hold == nil else { return true }
    guard let path = path else {
      if player.info.state.loaded { player.magic.tell("Keep works with files on this Mac") }
      return true
    }
    let t = now
    hold = Hold(key: event.keyCode, erases: flags == .shift, path: path, length: player.info.videoDuration?.second ?? 0, from: t < 0.08 ? 0 : t, last: t, clock: ProcessInfo.processInfo.systemUptime)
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
    if long < 0.12 { player.magic.tell(h.erases ? "Hold ⇧K to take a part away" : "Hold K while a good scene plays"); show(); return }
    put(h)
    say()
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
      h.gone += h.last - h.from
      (h.path, h.length, h.from) = (new, player.info.videoDuration?.second ?? 0, t < 0.3 ? 0 : t)
    } else if t < h.last - 0.05 || t > h.last + went * max(1, player.info.playSpeed) + 0.6 {
      // A loop went back, or somebody jumped.
      put(h)
      h.gone += h.last - h.from
      h.from = t
    }
    h.last = t
    h.clock = clock
    if clock - h.told > 0.15 {
      h.told = clock
      player.magic.tell((h.erases ? "Take away " : "● Keep ") + Self.time(h.gone + h.last - h.from))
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
    let old = Self.all[h.path] ?? []
    let new = h.erases ? ProExact.without(old, one) : ProExact.tidy(old + [one], length: h.length > 0 ? h.length : .infinity)
    if new != old { change(h.path, new, h.erases ? "Take Away" : "Keep") }
  }

  /// Every change can be undone with ⌘Z.
  private func change(_ path: String, _ parts: [ProScene], _ name: String, tell: Bool = false) {
    let old = Self.all[path] ?? []
    Self.all[path] = parts.isEmpty ? nil : parts
    loop = [player.abLoopA, player.abLoopB]
    if let undo = player.mainWindow.window?.undoManager {
      undo.registerUndo(withTarget: self) { $0.change(path, old, name, tell: true) }
      undo.setActionName(name)
    }
    if tell { say() }
    show()
  }

  func clear(_ path: String? = nil) {
    guard let path = path ?? self.path, Self.all[path] != nil else { return }
    change(path, [], "Clear Kept Scenes")
  }

  private func say() {
    let parts = self.parts
    player.magic.tell(parts.isEmpty ? "Nothing kept" : "Keep · " + (parts.count == 1 ? "1 scene" : "\(parts.count) scenes") + " · " + Self.time(ProExact.total(parts)))
  }
  private func show() { player.mainWindow.proKeepChanged() }

  private static func time(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s - Double(Int(s) / 60 * 60)) }
}

// MARK: - Saving

/// Copies the parts into a new file.
final class ProCutJob: ProTask {
  private let source: URL, parts: [ProScene], near: Bool, stem: String, folder: URL, lock = NSLock()
  private var stopped = false

  init(_ source: URL, _ parts: [ProScene], near: Bool, stem: String, folder: URL) {
    (self.source, self.parts, self.near, self.stem, self.folder) = (source, parts, near, stem, folder)
  }

  private var goes: Bool {
    lock.lock()
    defer { lock.unlock() }
    return !stopped
  }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var told = 0.0
      let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      let result = Result { () -> URL in
        let made = try ProExact.cut(source, parts, near: near, temp) { value in
          let clock = ProcessInfo.processInfo.systemUptime
          if clock - told > 0.1 { told = clock; DispatchQueue.main.async { progress(value) } }
          return self.goes
        }
        defer { try? FileManager.default.removeItem(at: made) }
        return try ProJob.place(made, in: folder, stem: stem, ext: made.pathExtension)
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
}
