//
//  ProOpenings.swift
//  IINA Pro
//
//  What the app remembers about how films begin, to know an intro when it comes again. Encrypted, and only on this Mac.
//

import CryptoKit
import Foundation

final class ProOpenings {
  static let shared = ProOpenings()

  struct Record: Codable {
    /// Name and size of the file, so a film is known again when it lies in another folder.
    let name: String
    var path: String
    var trace: ProTrace
    /// Shown by hand: how long the intro is, counted from the first moment with something to see. 0: this beginning is no intro. nil: simply a film that was open once.
    var shown: Double?
    /// The app has found this one by itself.
    var guessed = false
    var date = Date()
  }

  /// More are never kept, the oldest go first.
  static let most = 800
  private let lock = NSLock()
  private var all = [(file: URL, record: Record)](), read = false
  private let root: URL
  private var key: SymmetricKey?

  init(root: URL? = nil) {
    self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent((Bundle.main.bundleIdentifier ?? "local.iinapro.player") + "/openings", isDirectory: true)
  }

  // MARK: On the disk

  /// Everything below is called with the lock.
  private func load() {
    guard !read else { return }
    read = true
    let fm = FileManager.default
    try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let files = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "box" }
    let place = root.appendingPathComponent("key")
    if let data = try? Data(contentsOf: place), data.count == 32 { key = SymmetricKey(data: data) } else {
      // Without its key nobody can read the old ones any more.
      files.forEach { try? fm.removeItem(at: $0) }
      let new = SymmetricKey(size: .bits256)
      guard (try? new.withUnsafeBytes { Data($0) }.write(to: place, options: .atomic)) != nil else { return }
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: place.path)
      key = new
      return
    }
    guard let key = key else { return }
    for file in files {
      guard let box = try? Data(contentsOf: file), let sealed = try? AES.GCM.SealedBox(combined: box), let small = try? AES.GCM.open(sealed, using: key),
            let data = try? (small as NSData).decompressed(using: .lzfse) as Data, let record = try? PropertyListDecoder().decode(Record.self, from: data) else {
        try? fm.removeItem(at: file)
        continue
      }
      all.append((file, record))
    }
    all.sort { $0.record.date < $1.record.date }
  }

  private func write(_ record: Record) {
    guard let key = key else { return }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    guard let data = try? encoder.encode(record), let small = try? (data as NSData).compressed(using: .lzfse) as Data, let box = try? AES.GCM.seal(small, using: key).combined else { return }
    let file = root.appendingPathComponent(UUID().uuidString).appendingPathExtension("box")
    guard (try? box.write(to: file, options: .atomic)) != nil else { return }
    all.append((file, record))
    while all.count > Self.most, let old = all.firstIndex(where: { $0.record.shown == nil }) { try? FileManager.default.removeItem(at: all.remove(at: old).file) }
  }

  private func remove(_ gone: (Record) -> Bool) {
    all.removeAll { entry in
      guard gone(entry.record) else { return false }
      try? FileManager.default.removeItem(at: entry.file)
      return true
    }
  }

  private func locked<T>(_ work: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    load()
    return work()
  }

  func wipe() { locked { remove { _ in true } } }
  var count: (films: Int, shown: Int) { locked { (all.filter { $0.record.shown == nil }.count, all.filter { ($0.record.shown ?? 0) > 0 }.count) } }

  static func name(_ url: URL) -> String {
    "\(url.lastPathComponent)|\((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)"
  }

  // MARK: Shown by hand

  /// `guessed`: nobody has said so, two films had it in common.
  enum Answer { case nothing, never, end(Double, guessed: Bool) }

  /// Has somebody shown this beginning? `more` reads the film again, up to so many seconds.
  func shown(_ film: ProPrelude, more: (Double) -> ProPrelude?) -> Answer {
    let known = locked { all.compactMap { $0.record.shown == nil ? nil : $0.record } }
    guard !known.isEmpty, var trace = ProTrace(film) else { return .nothing }
    var whole = film
    // The newest counts, and somebody who says that there is no intro is right in any case.
    for record in known.sorted(by: { ($0.shown == 0 ? 1 : 0, $0.date) > ($1.shown == 0 ? 1 : 0, $1.date) }) {
      var fit = record.trace.fits(trace, whole)
      if fit == .short, let longer = more(trace.head + record.trace.seconds + 2.5), let t = ProTrace(longer) {
        (whole, trace) = (longer, t)
        fit = record.trace.fits(trace, whole)
      }
      guard fit == .yes, let long = record.shown else { continue }
      if long == 0 { return .never }
      let at = trace.head + long
      return .end(ProIntroFinder.splice(whole, at).map { whole.times[$0] } ?? at, guessed: record.guessed)
    }
    return .nothing
  }

  /// The intro of this film ends about here. Nobody presses in time, so the cut just before counts. Returns the exact place.
  func learn(_ url: URL, _ film: ProPrelude, at: Double) -> Double? {
    let end = ProIntroFinder.splice(film, at - 0.45, before: 0.75, after: 0.6).map { film.times[$0] } ?? at
    guard let first = film.blank.firstIndex(of: false), end - film.times[first] >= 0.5,
          let trace = ProTrace(film, length: end - film.times[first], fine: true) else { return nil }
    keep(Record(name: Self.name(url), path: url.path, trace: trace, shown: end - film.times[first]), film)
    return end
  }

  /// This beginning belongs to the film.
  func never(_ url: URL, _ film: ProPrelude) {
    guard let trace = ProTrace(film, length: 10, fine: true) else { return }
    keep(Record(name: Self.name(url), path: url.path, trace: trace, shown: 0), film)
  }

  /// What was said before about the same beginning no longer counts.
  private func keep(_ record: Record, _ film: ProPrelude) {
    let trace = ProTrace(film)
    locked {
      remove { old in old.shown != nil && trace.map { old.trace.fits($0, film) != .no } == true }
      write(record)
    }
  }

  // MARK: Seen before

  /// Has another film, that was open once, begun with the same pictures and then become something else? The end of that opening in seconds, 0 without one.
  /// `more` reads any film from its beginning, up to so many seconds.
  func again(_ url: URL, _ film: ProPrelude, more: (URL, Double) -> ProPrelude?, _ look: (ProPrelude) -> ProIntroFinder.Look) -> Double {
    guard let short = ProTrace(film) else { return 0 }
    let name = Self.name(url)
    let alike = locked { all.filter { $0.record.shown == nil && $0.record.name != name }.map { $0.record } }.filter { if case .other = short.follow($0.trace) { return false }; return true }.suffix(12)
    var whole = film, mine = short
    if !alike.isEmpty, let longer = more(url, ProPrelude.window), let t = ProTrace(longer) { (whole, mine) = (longer, t) }
    // Where they part, for each of them.
    var ways = [(at: Double, trace: ProTrace)]()
    for other in alike {
      var theirs = other.trace, way = mine.follow(theirs)
      if case .same = way, theirs.seconds < mine.seconds - 0.5, FileManager.default.isReadableFile(atPath: other.path) {
        // So far only its beginning is known.
        let file = URL(fileURLWithPath: other.path)
        if Self.name(file) == other.name, let longer = more(file, ProPrelude.window), let t = ProTrace(longer) {
          theirs = t
          way = mine.follow(t)
          locked { remove { $0.shown == nil && $0.name == other.name }; write(Record(name: other.name, path: other.path, trace: t, shown: nil)) }
        }
      }
      if case .apart(let at) = way, at >= 2, at <= ProPrelude.longest, theirs.isCut(at) { ways.append((at, theirs)) }
    }
    locked { remove { $0.shown == nil && $0.name == name }; write(Record(name: name, path: url.path, trace: mine, shown: nil)) }
    // The place on which most agree, and of those the first.
    let best = ways.map { way in (way, ways.filter { abs($0.at - way.at) < 0.4 }) }.max { ($0.1.count, -$0.0.at) < ($1.1.count, -$1.0.at) }
    guard let (way, same) = best, let end = ProIntroFinder.splice(whole, mine.head + way.at) else { return 0 }
    // Two of them that also part from each other there, or a name that can be read.
    let several = same.indices.contains { i in same.indices.contains { k in
      guard i < k, case .apart(let at) = same[i].trace.follow(same[k].trace) else { return false }
      return abs(at - way.at) < 0.4
    } }
    guard several || ProIntroFinder.isSigned(whole, from: mine.head, long: way.at, look(whole)) else { return 0 }
    let exact = whole.times[ProIntroFinder.end(whole, start: end, look(whole))]
    // The next one is recognised at once.
    if let trace = ProTrace(whole, length: exact - mine.head, fine: true) { keep(Record(name: name, path: url.path, trace: trace, shown: exact - mine.head, guessed: true), whole) }
    return exact
  }
}
