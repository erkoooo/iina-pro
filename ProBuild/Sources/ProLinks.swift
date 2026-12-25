//
//  ProLinks.swift
//  IINA Pro
//
//  Links from the internet: yt-dlp finds the film behind an address. Websites change all the time, so it is renewed every day.
//

import Cocoa
import CryptoKit

final class ProLinks {
  static let shared = ProLinks()

  /// Two programs live in the folder of the app: yt-dlp itself, and Deno, without which it can't read the pages of YouTube.
  static let folder = Utility.appSupportDirUrl.appendingPathComponent("yt-dlp", isDirectory: true)

  private struct Tool {
    let name: String, page: String, sums: String, file: String, program: String
  }
  private static let finder = Tool(name: "yt-dlp", page: "https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/latest/download/", sums: "SHA2-256SUMS", file: "yt-dlp_macos.zip", program: "yt-dlp_macos")
  private static let runner: Tool = {
    #if arch(arm64)
    let file = "deno-aarch64-apple-darwin.zip"
    #else
    let file = "deno-x86_64-apple-darwin.zip"
    #endif
    return Tool(name: "deno", page: "https://github.com/denoland/deno/releases/latest/download/", sums: file + ".sha256sum", file: file, program: "deno")
  }()

  private enum Trouble: LocalizedError {
    case net(String), sum(String), start(String)
    var errorDescription: String? {
      switch self {
      case .net(let what): return "\(what) ließ sich nicht laden. Besteht eine Verbindung zum Internet?"
      case .sum(let what): return "\(what) ist beschädigt angekommen und wurde nicht benutzt."
      case .start(let what): return "\(what) startet auf diesem Mac nicht."
      }
    }
  }

  private let queue = DispatchQueue(label: "local.iinapro.links", qos: .utility)
  private var working = false, waiting = [(Error?) -> Void](), timer: Timer?
  private static let last = "ProLinksChecked"

  // MARK: Every day

  func start() {
    guard timer == nil else { return }
    let timer = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in self?.daily() }
    timer.tolerance = 300
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    ProMain.later(6) { self.daily() }
  }

  private func daily() {
    guard Preference.bool(for: .ytdlEnabled) else { return }
    let hours = Date().timeIntervalSince(UserDefaults.standard.object(forKey: Self.last) as? Date ?? .distantPast) / 3600
    if hours >= 24 || hours < 0 || !Self.isReady { renew() }
  }

  static var isReady: Bool { [finder, runner].allSatisfy { FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent($0.name).path) } }

  static var version: String? { (try? String(contentsOf: folder.appendingPathComponent("yt-dlp.version"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// Looks whether there is something newer and fetches it.
  func renew(_ done: ((Error?) -> Void)? = nil) {
    if let done = done { waiting.append(done) }
    guard !working else { return }
    working = true
    queue.async {
      var trouble: Error?
      for tool in [Self.finder, Self.runner] {
        do { try self.fetch(tool) } catch {
          Logger.log("\(tool.name): \(error.localizedDescription)", level: .warning)
          trouble = trouble ?? error
        }
      }
      DispatchQueue.main.async {
        self.working = false
        if trouble == nil { UserDefaults.standard.set(Date(), forKey: Self.last) }
        let all = self.waiting
        self.waiting = []
        all.forEach { $0(trouble) }
      }
    }
  }

  private func load(_ address: String, _ what: String, seconds: Double) throws -> URL {
    var request = URLRequest(url: URL(string: address)!)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = 30
    let wait = DispatchSemaphore(value: 0)
    let place = FileManager.default.temporaryDirectory.appendingPathComponent("iina-pro-" + UUID().uuidString)
    var good = false
    let task = URLSession.shared.downloadTask(with: request) { file, answer, _ in
      if let file = file, (answer as? HTTPURLResponse)?.statusCode == 200 { good = (try? FileManager.default.moveItem(at: file, to: place)) != nil }
      wait.signal()
    }
    task.resume()
    if wait.wait(timeout: .now() + seconds) == .timedOut { task.cancel(); wait.wait() }
    guard good else { throw Trouble.net(what) }
    return place
  }

  private func fetch(_ tool: Tool) throws {
    let files = FileManager.default, folder = Self.folder, note = folder.appendingPathComponent(tool.name + ".sha256"), start = folder.appendingPathComponent(tool.name)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    // The list with the checksums is small. If it still names the same file, there is nothing to do.
    let list = try load(tool.page + tool.sums, tool.name, seconds: 40)
    defer { try? files.removeItem(at: list) }
    let lines = (try String(contentsOf: list, encoding: .utf8)).components(separatedBy: .newlines).map { $0.split(whereSeparator: { $0 == " " || $0 == "*" || $0 == "\t" }).map(String.init) }
    guard let sum = lines.first(where: { $0.count == 2 && $0[1].hasSuffix(tool.file) })?[0].lowercased(), sum.count == 64 else { throw Trouble.net(tool.name) }
    if files.isExecutableFile(atPath: start.path), (try? String(contentsOf: note, encoding: .utf8)) == sum { return }

    let zip = try load(tool.page + tool.file, tool.name, seconds: 900)
    defer { try? files.removeItem(at: zip) }
    let handle = try FileHandle(forReadingFrom: zip)
    defer { try? handle.close() }
    var hash = SHA256()
    while case let part = handle.readData(ofLength: 1 << 20), !part.isEmpty { hash.update(data: part) }
    guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sum else { throw Trouble.sum(tool.name) }

    let home = folder.appendingPathComponent("\(tool.name)-\(sum.prefix(12))", isDirectory: true)
    try? files.removeItem(at: home)
    guard Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, home.path], seconds: 120).code == 0 else { throw Trouble.sum(tool.name) }
    let program = home.appendingPathComponent(tool.program)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    // Only what really runs here takes the place of the old one.
    let answer = Self.run(program.path, ["--version"], seconds: 90)
    guard answer.code == 0, let version = answer.out.split(separator: "\n").first else {
      try? files.removeItem(at: home)
      throw Trouble.start(tool.name)
    }
    try "#!/bin/sh\nexec \"\(program.path)\" \"$@\"\n".write(to: start, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: start.path)
    try String(version).write(to: folder.appendingPathComponent(tool.name + ".version"), atomically: true, encoding: .utf8)
    try sum.write(to: note, atomically: true, encoding: .utf8)
    Logger.log("\(tool.name) is now \(version)")
    // The one before may still be running, the ones before that go.
    let old = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { $0.lastPathComponent.hasPrefix(tool.name + "-") && $0 != home }
      .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    old.dropFirst().forEach { try? files.removeItem(at: $0) }
  }

  /// Runs a program to its end. Not on the main thread.
  static func run(_ program: String, _ words: [String], seconds: Double) -> (code: Int32, out: String, err: String) {
    let process = Process(), out = Pipe(), err = Pipe()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = words
    process.environment = ProcessInfo.processInfo.environment.merging(["PATH": folder.path + ":/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
    process.standardOutput = out
    process.standardError = err
    process.standardInput = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return (-1, "", "") }
    let alarm = DispatchWorkItem { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: alarm)
    var second = Data()
    let group = DispatchGroup()
    DispatchQueue.global().async(group: group) { second = err.fileHandleForReading.readDataToEndOfFile() }
    let first = out.fileHandleForReading.readDataToEndOfFile()
    group.wait()
    process.waitUntilExit()
    alarm.cancel()
    return (process.terminationStatus, String(decoding: first, as: UTF8.self), String(decoding: second, as: UTF8.self))
  }

  // MARK: Opening

  /// The first link needs the two programs. True: it waits for them and `open` comes later.
  func hold(_ url: URL, _ open: @escaping () -> Void) -> Bool {
    let media = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m3u8", "mpd", "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus"]
    guard ["http", "https"].contains(url.scheme?.lowercased()), Preference.bool(for: .ytdlEnabled), !Self.isReady, !media.contains(url.pathExtension.lowercased()) else { return false }
    ProToast.show("yt-dlp wird einmalig geladen, das Video kommt gleich …", time: 0)
    renew { _ in
      ProToast.hide()
      open()
    }
    return true
  }

  /// The link that was copied last.
  static var copied: URL? {
    let board = NSPasteboard.general
    let text = board.string(forType: .URL) ?? board.string(forType: .string) ?? ""
    guard text.count < 4000 else { return nil }
    for word in text.components(separatedBy: .whitespacesAndNewlines) where word.lowercased().hasPrefix("http://") || word.lowercased().hasPrefix("https://") {
      if let url = URL(string: word), url.host != nil { return url }
    }
    // Without the beginning, as some browsers show it.
    let bare = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !bare.contains(" "), !bare.contains("\n"), !bare.contains("@"), let url = URL(string: "https://" + bare), let host = url.host, host.contains("."), bare.contains("/"), !bare.hasPrefix("/") else { return nil }
    return url
  }

  static func play() {
    guard let url = copied else {
      ProToast.show("Kopiere zuerst einen Link, zum Beispiel aus dem Browser", good: false)
      return
    }
    PlayerCore.activeOrNewForMenuAction(isAlternative: false).openURL(url)
  }

  /// A link did not open. Says why, or tries again with a newer yt-dlp.
  func explain(_ url: URL, _ again: @escaping () -> Void) {
    guard ["http", "https"].contains(url.scheme?.lowercased()), Self.isReady else { Utility.showAlert("error_open"); return }
    let old = Self.version, fresh = Date().timeIntervalSince(UserDefaults.standard.object(forKey: Self.last) as? Date ?? .distantPast) < 3600
    ProToast.show("Der Link öffnet sich nicht, ich sehe nach …", time: 0)
    func why() {
      queue.async {
        let answer = Self.run(Self.folder.appendingPathComponent("yt-dlp").path, ["--simulate", "--no-playlist", "--no-warnings", "--socket-timeout", "15", "--", url.absoluteString], seconds: 60)
        let line = answer.err.components(separatedBy: "\n").last { $0.hasPrefix("ERROR:") } ?? ""
        DispatchQueue.main.async {
          ProToast.hide()
          let alert = NSAlert()
          alert.messageText = "Der Link ließ sich nicht öffnen"
          alert.informativeText = Self.plain(line, url.host ?? "Die Seite")
          alert.runModal()
        }
      }
    }
    if fresh { why(); return }
    renew { _ in if Self.version != old { ProToast.hide(); again() } else { why() } }
  }

  /// What yt-dlp says, in words that help.
  static func plain(_ line: String, _ host: String) -> String {
    let low = line.lowercased(), known: [(String, String)] = [
      ("not a bot", "\(host) will gerade eine Anmeldung sehen. Später noch einmal versuchen hilft oft."), ("private video", "Das Video ist privat."), ("unsupported url", "Auf dieser Seite findet yt-dlp kein Video. Kopiere die Adresse des Videos selbst."),
      ("confirm your age", "Das Video ist erst nach einer Anmeldung mit Altersprüfung zu sehen."), ("members-only", "Das Video ist nur für Mitglieder."), ("not available in your country", "Das Video ist in diesem Land gesperrt."),
      ("geo", "Das Video ist in diesem Land gesperrt."), ("log in", "Das Video ist nur nach einer Anmeldung zu sehen."), ("login", "Das Video ist nur nach einer Anmeldung zu sehen."), ("404", "Das Video gibt es nicht mehr."),
      ("unavailable", "Das Video ist nicht mehr verfügbar."), ("timed out", "\(host) antwortet nicht."), ("resolve", "\(host) ist nicht erreichbar. Besteht eine Verbindung zum Internet?"), ("drm", "Das Video ist kopiergeschützt."),
    ]
    if let hit = known.first(where: { low.contains($0.0) }) { return hit.1 }
    let rest = line.replacingOccurrences(of: "ERROR: ", with: "")
    return rest.isEmpty ? "\(host) gibt das Video nicht heraus." : "yt-dlp meldet: " + String(rest.prefix(300))
  }
}
