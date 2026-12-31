//
//  ProCore.swift
//  IINA Pro
//
//  Saved pages with prompts and references, text comparison and exports.
//  Independent of the player so it can be tested alone.
//

import AVFoundation
import CryptoKit
import Foundation
import ImageIO

enum ProKind: String, Codable, CaseIterable {
  case image, video, audio

  static let images: Set<String> = [
    "jpg", "jpeg", "jpe", "jfif", "png", "apng", "webp", "heic", "heif", "heics", "avif", "gif", "tif", "tiff", "bmp", "dib",
    "ico", "icns", "psd", "jp2", "j2k", "jpf", "jpx", "jxl", "exr", "hdr", "tga", "pbm", "pgm", "ppm", "svg", "dng", "cr2", "cr3",
    "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "rw2", "pef", "srw", "3fr", "erf", "mrw", "rwl"
  ]
  static let videos: Set<String> = [
    "mkv", "mp4", "avi", "m4v", "mov", "3gp", "ts", "mts", "m2ts", "wmv", "flv", "f4v", "asf", "webm", "rm", "rmvb", "qt", "dv",
    "mpg", "mpeg", "mxf", "vob", "ogv", "ogm"
  ]
  static let audios: Set<String> = [
    "mp3", "aac", "mka", "dts", "flac", "ogg", "oga", "mogg", "m4a", "ac3", "opus", "wav", "wv", "aiff", "aif", "ape", "tta", "tak"
  ]

  static func of(_ url: URL) -> ProKind? { of(ext: url.pathExtension) }
  static func of(ext: String) -> ProKind? {
    let e = ext.lowercased()
    if images.contains(e) { return .image }
    if videos.contains(e) { return .video }
    return audios.contains(e) ? .audio : nil
  }

  func count(_ n: Int) -> String {
    switch self {
    case .image: return n == 1 ? "1 image" : "\(n) images"
    case .video: return n == 1 ? "1 video" : "\(n) videos"
    case .audio: return n == 1 ? "1 sound" : "\(n) sounds"
    }
  }
}

struct ProText: Codable, Equatable {
  var label: String
  var text: String
}

struct ProItem: Codable, Equatable {
  enum Role: String, Codable { case used, result, other }
  var id = UUID().uuidString
  var kind: ProKind
  var role: Role
  var field = ""
  var name = ""
  var ext: String
  var bytes: Int
  var hash: String
  var look: UInt64?
  var width = 0
  var height = 0
  var seconds = 0.0
  var thumb: Data?
}

struct ProLink: Codable, Equatable {
  var path: String
  var size: Int64
}

/// One saved web page that belongs to one or more files.
struct ProPage: Codable, Equatable {
  var id = UUID().uuidString
  var title = ""
  var model = ""
  var url = ""
  var saved = ""
  var texts = [ProText]()
  var params = [ProText]()
  var items = [ProItem]()
  var missing = 0
  var links = [ProLink]()
  var html = UUID().uuidString
  var changed = Date()

  var name: String { links.first.map { URL(fileURLWithPath: $0.path).lastPathComponent } ?? title }
  var prompt: String { (texts.first { $0.label.lowercased() == "prompt" } ?? texts.first)?.text ?? "" }

  func items(_ role: ProItem.Role) -> [ProItem] { items.filter { $0.role == role } }

  /// image1, video2 and so on, counted per kind among the used files.
  func label(_ item: ProItem) -> String {
    let same = items.filter { $0.role == item.role && $0.kind == item.kind }
    let n = (same.firstIndex { $0.id == item.id } ?? 0) + 1
    switch item.role {
    case .used: return item.kind.rawValue + String(n)
    case .result: return same.count > 1 ? "Result \(n)" : "Result"
    case .other: return "\(item.kind.rawValue)-\(n)"
    }
  }

  /// "3 Bilder, 2 Videos"
  var used: String {
    ProKind.allCases.compactMap { kind in
      let n = items.filter { $0.role == .used && $0.kind == kind }.count
      return n > 0 ? kind.count(n) : nil
    }.joined(separator: ", ")
  }

  func matches(_ query: String) -> Bool {
    ([name, title, model] + texts.map { $0.text }).contains { $0.localizedStandardContains(query) }
  }

  /// Plain text used for the comparison window.
  var summary: String {
    var head = [String]()
    if !model.isEmpty { head.append("Model: " + model) }
    for p in params { head.append(p.label + ": " + p.text) }
    if !used.isEmpty { head.append("Used: " + used) }
    var parts = head.isEmpty ? [] : [head.joined(separator: "\n")]
    for t in texts { parts.append(texts.count > 1 ? t.label + "\n" + t.text : t.text) }
    return parts.joined(separator: "\n\n")
  }
}

enum ProStoreError: LocalizedError {
  case missingKey, damaged, notAPage
  var errorDescription: String? {
    switch self {
    case .missingKey: return "The key for the saved prompts is missing. The data stays as it is."
    case .damaged: return "This saved file is damaged."
    case .notAPage: return "There is no prompt and no file in this HTML."
    }
  }
}

// MARK: - Reading a page saved with SingleFile

/// Works on the raw bytes, a page can be far over 50 MB.
final class ProHTML {
  struct Found {
    var kind: ProKind
    var role: ProItem.Role
    var field: String
    var name = ""
    var ext: String
    var data: Data
    var hash: String
    var token: String
  }

  private(set) var title = ""
  private(set) var model = ""
  private(set) var url = ""
  private(set) var saved = ""
  private(set) var texts = [ProText]()
  private(set) var params = [ProText]()
  private(set) var media = [Found]()
  private(set) var missing = 0
  /// The page without the large files and without the account data of the user.
  private(set) var slim = Data()

  private struct Tag {
    var name: String
    var close: Bool
    var range: Range<Int>
    var attrs: [(name: String, value: Range<Int>)]
  }
  private struct Hit {
    var kind: ProKind
    var role: ProItem.Role
    var field: String
    var ext: String
    var payload: Range<Int>
  }

  private let source: Data
  private var hits = [Hit]()
  private var styles = [Range<Int>]()
  private var expected = [String: [(kind: ProKind, name: String)]]()
  private var names = [String]()
  private var given = "", family = ""
  private var loose = [ProText]()

  /// `quick` reads only the texts, for lists of pages.
  init(_ data: Data, quick: Bool = false) throws {
    source = data
    data.withUnsafeBytes { raw in
      if let base = raw.bindMemory(to: UInt8.self).baseAddress { walk(base, data.count) }
    }
    finishTexts()
    if !quick {
      try collect()
      strip()
    }
    guard !texts.isEmpty || !media.isEmpty || (quick && !hits.isEmpty) else { throw ProStoreError.notAPage }
  }

  /// Number of used files, available after a quick read as well.
  func hitCount(_ kind: ProKind) -> Int { hits.filter { $0.kind == kind && $0.role == .used }.count }

  /// True if one of the results on the page is exactly this file.
  func contains(_ size: Int, _ hash: () -> String?) -> Bool {
    for hit in hits where hit.role != .used && abs(hit.payload.count / 4 * 3 - size) <= 3 {
      let own: String? = autoreleasepool { part(hit).map { Self.hex(SHA256.hash(data: $0)) } }
      if let own = own, own == hash() { return true }
    }
    return false
  }

  /// A small picture for lists: the first used picture, otherwise a large one from the page.
  func preview() -> Data? {
    for hit in hits.filter({ $0.kind == .image && $0.role == .used }) + hits.filter({ $0.kind == .image && $0.role == .result }) {
      if let data = part(hit), let size = ProThumb.size(data), min(size.width, size.height) >= 48 { return ProThumb.reduce(data) }
    }
    return nil
  }

  private func part(_ hit: Hit) -> Data? {
    source.withUnsafeBytes { raw -> Data? in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
      return Self.decode(UnsafeBufferPointer(start: base + hit.payload.lowerBound, count: hit.payload.count))
    }
  }

  // MARK: Scanner

  private func string(_ p: UnsafePointer<UInt8>, _ r: Range<Int>) -> String {
    String(decoding: UnsafeBufferPointer(start: p + r.lowerBound, count: r.count), as: UTF8.self)
  }

  private static func space(_ c: UInt8) -> Bool { c == 32 || (c >= 9 && c <= 13) }

  private func seek(_ p: UnsafePointer<UInt8>, _ from: Int, _ end: Int, _ byte: UInt8) -> Int {
    guard from < end, let hit = memchr(p + from, Int32(byte), end - from) else { return end }
    return UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)) - p
  }

  private func find(_ p: UnsafePointer<UInt8>, _ from: Int, _ end: Int, _ text: String, fold: Bool = false) -> Int? {
    let want = Array(text.utf8)
    guard let first = want.first else { return nil }
    var i = from
    while i + want.count <= end {
      i = seek(p, i, end, first)
      guard i + want.count <= end else { return nil }
      var same = true
      for k in 1..<max(1, want.count) {
        var c = p[i + k]
        if fold, c >= 65, c <= 90 { c += 32 }
        if c != want[k] { same = false; break }
      }
      if same { return i }
      i += 1
    }
    return nil
  }

  private func readTag(_ p: UnsafePointer<UInt8>, _ at: Int, _ end: Int) -> Tag {
    var i = at + 1
    let close = i < end && p[i] == 47
    if close { i += 1 }
    let nameStart = i
    while i < end, !Self.space(p[i]), p[i] != 62, p[i] != 47 { i += 1 }
    var tag = Tag(name: string(p, nameStart..<i).lowercased(), close: close, range: at..<end, attrs: [])
    while i < end {
      while i < end, Self.space(p[i]) || p[i] == 47 { i += 1 }
      guard i < end else { break }
      if p[i] == 62 { i += 1; break }
      let from = i
      while i < end, !Self.space(p[i]), p[i] != 61, p[i] != 62, p[i] != 47 { i += 1 }
      if i == from { i += 1; continue }
      let key = string(p, from..<i).lowercased()
      var j = i
      while j < end, Self.space(p[j]) { j += 1 }
      guard j < end, p[j] == 61 else { tag.attrs.append((key, i..<i)); continue }
      j += 1
      while j < end, Self.space(p[j]) { j += 1 }
      guard j < end else { i = end; break }
      if p[j] == 34 || p[j] == 39 {
        let stop = seek(p, j + 1, end, p[j])
        tag.attrs.append((key, j + 1..<stop))
        i = min(end, stop + 1)
      } else {
        let start = j
        while j < end, p[j] != 62, !Self.space(p[j]) { j += 1 }
        tag.attrs.append((key, start..<j))
        i = j
      }
    }
    tag.range = at..<i
    return tag
  }

  // MARK: Meaning

  private func walk(_ p: UnsafePointer<UInt8>, _ end: Int) {
    var i = 0
    var sections = 0, formDepth = 0, limit = 0
    var inForm = false, formUseful = false, formDone = false, inResult = false
    var field: String?, labelFor: String?, option = false, combo = false, holder: ProKind?

    func value(_ tag: Tag, _ name: String) -> Range<Int>? { tag.attrs.first { $0.name == name }?.value }
    func text(_ tag: Tag, _ name: String) -> String? { value(tag, name).map { Self.plain(string(p, $0)) } }
    func short(_ tag: Tag, _ name: String) -> String? {
      guard let r = value(tag, name), r.count < 20_000 else { return nil }
      return Self.plain(string(p, r))
    }
    func add(_ label: String, _ text: String) {
      let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, clean.count < 300 else { return }
      let item = ProText(label: Self.pretty(label), text: clean)
      if !params.contains(item) { params.append(item) }
    }
    func role() -> ProItem.Role { inForm ? .used : inResult ? .result : .other }
    func note(_ kind: ProKind, _ r: Range<Int>) {
      guard let part = Self.payload(p, r), part.mime != "image/svg+xml", !part.mime.contains("icon") else { return }
      hits.append(Hit(kind: kind, role: role(), field: inForm ? field ?? "" : "", ext: Self.ext(part.mime, kind), payload: part.range))
    }
    func style(_ tag: Tag) {
      guard let r = value(tag, "style"), r.count > 20 else { return }
      if let at = find(p, r.lowerBound, r.upperBound, "url(data:image/") ?? find(p, r.lowerBound, r.upperBound, "url(\"data:image/")
          ?? find(p, r.lowerBound, r.upperBound, "url('data:image/") ?? find(p, r.lowerBound, r.upperBound, "url(&quot;data:image/") {
        let from = seek(p, at, r.upperBound, 100)
        var stop = from
        while stop < r.upperBound, p[stop] != 41, p[stop] != 34, p[stop] != 39, p[stop] != 38 { stop += 1 }
        note(.image, from..<stop)
      } else if let at = find(p, r.lowerBound, r.upperBound, "var(--sf-img-") {
        let stop = seek(p, at, r.upperBound, 41)
        let name = string(p, at + 4..<stop)
        // SingleFile keeps pictures that occur twice in a style sheet.
        for sheet in styles {
          guard let def = find(p, sheet.lowerBound, sheet.upperBound, name + ":") else { continue }
          let from = seek(p, def, sheet.upperBound, 40) + 1
          guard from < sheet.upperBound else { continue }
          let quoted = p[from] == 34 || p[from] == 39
          let first = quoted ? from + 1 : from
          let last = seek(p, first, sheet.upperBound, quoted ? p[from] : 41)
          note(.image, first..<last)
          break
        }
      }
    }

    while i < end {
      let at = seek(p, i, end, 60)
      if at > i, labelFor != nil || combo || option {
        let words = Self.plain(string(p, i..<min(at, i + 2000))).trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
          if labelFor != nil { labelFor = nil } else if let f = field { add(f, words) }
          combo = false
          option = false
        }
      }
      guard at + 1 < end else { break }
      let c = p[at + 1]
      if c == 33 || c == 63 {
        if at + 3 < end, p[at + 2] == 45, p[at + 3] == 45 {
          let stop = find(p, at + 4, end, "-->") ?? end
          if url.isEmpty, stop - at < 5000 { readNote(string(p, at..<stop)) }
          i = min(end, stop + 3)
        } else { i = seek(p, at, end, 62) + 1 }
        continue
      }
      guard c == 47 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) else { i = at + 1; continue }
      let tag = readTag(p, at, end)
      i = tag.range.upperBound
      if tag.close {
        switch tag.name {
        case "section":
          sections = max(0, sections - 1)
          if inResult, sections < limit { inResult = false }
        case "form":
          if inForm {
            inForm = false
            field = nil
            if formUseful, !formDone {
              formDone = true
              inResult = true
              // The result sits beside the form, one section further out.
              limit = max(1, formDepth - 1)
              if formDepth == 0 { limit = 0 }
            }
          }
        case "video", "audio": holder = nil
        case "footer", "main": if limit == 0 { inResult = false }
        default: break
        }
        continue
      }
      switch tag.name {
      case "script", "style", "textarea", "title":
        let stop = find(p, i, end, "</" + tag.name, fold: true) ?? end
        let r = i..<stop
        if tag.name == "style" { styles.append(r) }
        if tag.name == "title", title.isEmpty, r.count < 2000 { title = Self.plain(string(p, r)).trimmingCharacters(in: .whitespacesAndNewlines) }
        if tag.name == "textarea", r.count < 4_000_000 {
          var words = Self.plain(string(p, r))
          // A leading line break directly after the tag does not belong to the text.
          if words.hasPrefix("\n") { words.removeFirst() }
          if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = ProText(label: Self.pretty(field ?? "Prompt"), text: words)
            if inForm && !formDone { texts.append(item); formUseful = true } else { loose.append(item) }
          }
        }
        i = stop
      case "section":
        sections += 1
        if inResult, limit == 0 { inResult = false }
      case "form":
        if !formDone, short(tag, "aria-hidden") != "true" { inForm = true; formDepth = sections; field = nil }
      case "label":
        guard inForm, let key = short(tag, "for"), key != "root" else { break }
        field = key.hasPrefix("root_") ? String(key.dropFirst(5)) : key
        labelFor = field
        formUseful = true
      case "button":
        if short(tag, "type") == "submit" { field = nil }
        guard inForm, field != nil else { break }
        let kind = short(tag, "role")
        if kind == "combobox" { combo = true; labelFor = nil }
        if kind == "switch" || kind == "checkbox", let state = short(tag, "aria-checked"), let f = field {
          add(f, state == "true" ? "an" : "aus")
        }
      case "option":
        if inForm, field != nil, value(tag, "selected") != nil { option = true; labelFor = nil }
      case "input":
        let type = short(tag, "type") ?? "text", auto = short(tag, "autocomplete") ?? "", v = (short(tag, "value") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if type == "email" || ["email", "username", "tel"].contains(auto) { if v.count > 2 { names.append(v) }; break }
        if auto == "given-name" { given = v; break }
        if auto == "family-name" { family = v; break }
        if auto == "name" { if v.count > 2 { names.append(v) }; break }
        guard inForm, let f = field, !v.isEmpty else { break }
        if v.hasPrefix("http://") || v.hasPrefix("https://") {
          let file = URL(string: v)?.lastPathComponent ?? ""
          let hint = (f + " " + (short(tag, "placeholder") ?? "")).lowercased()
          let kind = ProKind.of(ext: (file as NSString).pathExtension) ?? ProKind.allCases.first { hint.contains($0.rawValue) }
          if let kind = kind { expected[f, default: []].append((kind, file)) } else { add(f, v) }
        } else if type == "radio" || type == "checkbox" {
          if value(tag, "checked") != nil, short(tag, "aria-hidden") != "true" { add(f, v == "on" ? "an" : v) }
        } else if !["hidden", "file", "submit", "button"].contains(type) { add(f, v) }
      case "video", "audio":
        holder = tag.name == "video" ? .video : .audio
        if let r = value(tag, "src"), let kind = holder { note(kind, r) }
      case "source":
        if let kind = holder, let r = value(tag, "src") { note(kind, r) }
      case "img":
        // Small pictures of other models on the page.
        if value(tag, "data-model-artwork") != nil { break }
        if let r = value(tag, "src"), Self.payload(p, r).map({ $0.mime != "image/svg+xml" }) == true { note(.image, r) } else { style(tag) }
      case "div", "span", "a", "li", "figure", "i": style(tag)
      default: break
      }
    }
  }

  private func readNote(_ note: String) {
    guard note.contains("SingleFile") else { return }
    for line in note.components(separatedBy: .newlines) {
      let l = line.trimmingCharacters(in: .whitespaces)
      if l.hasPrefix("url: ") { url = String(l.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
      if l.hasPrefix("saved date: ") { saved = String(l.dropFirst(12)).trimmingCharacters(in: .whitespaces) }
    }
  }

  private func finishTexts() {
    if texts.isEmpty, let longest = loose.max(by: { $0.text.count < $1.text.count }) { texts = [longest] }
    if let r = url.range(of: "/models/") {
      model = String(url[r.upperBound...]).components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? ""
      model = model.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    if model.isEmpty {
      model = title.components(separatedBy: " | ").first ?? title
      if model.hasSuffix(" API") { model = String(model.dropLast(4)) }
    }
  }

  private func collect() throws {
    var seen = [String: Int](), perField = [String: Int]()
    for hit in hits {
      guard let data = autoreleasepool(invoking: { part(hit) }), data.count > 200 else { continue }
      if hit.kind == .image {
        // Icons and avatars stay inside the page.
        guard let size = ProThumb.size(data), min(size.width, size.height) >= (hit.role == .used ? 48 : 200) else { continue }
      }
      let hash = Self.hex(SHA256.hash(data: data))
      if hit.role == .used { perField[Self.pretty(hit.field), default: 0] += 1 }
      if let old = seen[hash] {
        // The same file in the form and beside it counts as used.
        if hit.role == .used, media[old].role != .used { media[old].role = .used; media[old].field = hit.field }
        else if hit.role == .result, media[old].role == .other { media[old].role = .result }
        continue
      }
      seen[hash] = media.count
      media.append(Found(kind: hit.kind, role: hit.role, field: Self.pretty(hit.field), ext: Self.sniff(data) ?? hit.ext, data: data,
                         hash: hash, token: "@@PRO-\(hash)@@"))
    }
    // Names of the uploaded files stand in the address fields.
    for (field, list) in expected {
      let label = Self.pretty(field)
      let mine = media.indices.filter { media[$0].role == .used && media[$0].field == label }
      for (n, index) in mine.enumerated() where n < list.count { media[index].name = list[n].name }
      missing += max(0, list.count - perField[label, default: 0])
    }
    for i in media.indices where media[i].name.isEmpty {
      media[i].name = media[i].kind.rawValue + "." + media[i].ext
    }
  }

  private func strip() {
    let known = Dictionary(media.map { ($0.hash, $0.token) }, uniquingKeysWith: { a, _ in a })
    var parts = [(Range<Int>, String)]()
    source.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      for hit in hits {
        autoreleasepool {
          let bytes = UnsafeBufferPointer(start: base + hit.payload.lowerBound, count: hit.payload.count)
          guard let data = Self.decode(bytes), let token = known[Self.hex(SHA256.hash(data: data))] else { return }
          // Only if putting it back later gives exactly the same page.
          let again = data.base64EncodedData()
          guard again.count == bytes.count, again.elementsEqual(bytes) else { return }
          parts.append((hit.payload, token))
        }
      }
    }
    parts.sort { $0.0.lowerBound < $1.0.lowerBound }
    var out = Data(), at = 0
    for (range, token) in parts where range.lowerBound >= at {
      out.append(source.subdata(in: at..<range.lowerBound))
      out.append(contentsOf: token.utf8)
      at = range.upperBound
    }
    out.append(source.subdata(in: at..<source.count))
    slim = Data(anonymous(String(decoding: out, as: UTF8.self)).utf8)
  }

  /// Mail address, name and picture of the account do not belong into a saved prompt.
  private func anonymous(_ page: String) -> String {
    var words = names
    let full = (given + " " + family).trimmingCharacters(in: .whitespaces)
    if full.count > 3 { words.append(full) }
    let host = (URL(string: url)?.host ?? "").components(separatedBy: ".").suffix(2).joined(separator: ".")
    var result = ""
    var rest = Substring(page)
    func clean(_ piece: Substring) -> String {
      var s = String(piece)
      if let mail = try? NSRegularExpression(pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}") {
        let whole = NSRange(s.startIndex..., in: s)
        for m in mail.matches(in: s, range: whole).reversed() {
          guard let r = Range(m.range, in: s) else { continue }
          let domain = s[r].components(separatedBy: "@").last ?? ""
          if host.isEmpty || !domain.hasSuffix(host) { s.replaceSubrange(r, with: "") }
        }
      }
      if full.count > 3, let face = try? NSRegularExpression(
        pattern: "(<img\\b[^>]*" + NSRegularExpression.escapedPattern(for: full) + "[^>]*?;base64,)[A-Za-z0-9+/=]+", options: [.caseInsensitive]) {
        s = face.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate:
          "$1R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==")
      }
      for word in words { s = s.replacingOccurrences(of: word, with: "") }
      for (key, value) in [("given-name", given), ("family-name", family)] where !value.isEmpty {
        let safe = NSRegularExpression.escapedPattern(for: value)
        s = s.replacingOccurrences(of: "(autocomplete=\"?" + key + "\"?[^>]*value=\"?)" + safe, with: "$1", options: .regularExpression)
      }
      return s
    }
    // The own prompt may contain anything and stays as it is.
    while let open = rest.range(of: "<textarea") {
      let close = rest.range(of: "</textarea", range: open.upperBound..<rest.endIndex)?.upperBound ?? rest.endIndex
      result += clean(rest[rest.startIndex..<open.lowerBound]) + rest[open.lowerBound..<close]
      rest = rest[close...]
    }
    return result + clean(rest)
  }

  // MARK: Helpers

  static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 { bytes.map { String(format: "%02x", $0) }.joined() }

  /// The base64 part of a data address.
  private static func payload(_ p: UnsafePointer<UInt8>, _ r: Range<Int>) -> (mime: String, range: Range<Int>)? {
    guard r.count > 30, String(decoding: UnsafeBufferPointer(start: p + r.lowerBound, count: 5), as: UTF8.self) == "data:" else { return nil }
    var i = r.lowerBound + 5
    let stop = min(r.upperBound, i + 200)
    while i < stop, p[i] != 44 { i += 1 }
    guard i < stop else { return nil }
    let head = String(decoding: UnsafeBufferPointer(start: p + r.lowerBound + 5, count: i - r.lowerBound - 5), as: UTF8.self).lowercased()
    guard head.hasSuffix(";base64") else { return nil }
    return (head.components(separatedBy: ";")[0], i + 1..<r.upperBound)
  }

  private static func decode(_ bytes: UnsafeBufferPointer<UInt8>) -> Data? {
    guard let base = bytes.baseAddress else { return nil }
    let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: bytes.count, deallocator: .none)
    if let data = Data(base64Encoded: view) { return data }
    let text = String(decoding: bytes, as: UTF8.self)
    var clean = text.removingPercentEncoding ?? text
    clean.removeAll { $0.isWhitespace }
    while clean.utf8.count % 4 != 0 { clean += "=" }
    return Data(base64Encoded: clean)
  }

  static func pretty(_ field: String) -> String { field.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces) }

  private static func ext(_ mime: String, _ kind: ProKind) -> String {
    let map = ["image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif", "image/avif": "avif", "image/heic": "heic",
               "image/bmp": "bmp", "image/tiff": "tiff", "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
               "video/x-matroska": "mkv", "audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/wav": "wav", "audio/x-wav": "wav", "audio/wave": "wav",
               "audio/vnd.wave": "wav", "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/aac": "aac", "audio/ogg": "ogg", "audio/flac": "flac",
               "audio/x-flac": "flac", "audio/webm": "webm"]
    return map[mime] ?? (kind == .image ? "png" : kind == .video ? "mp4" : "mp3")
  }

  /// The first bytes tell the truth, the address sometimes does not.
  static func sniff(_ d: Data) -> String? {
    let b = [UInt8](d.prefix(16))
    guard b.count == 16 else { return nil }
    func ascii(_ r: Range<Int>) -> String { String(decoding: b[r], as: UTF8.self) }
    if b[0] == 0xFF, b[1] == 0xD8 { return "jpg" }
    if b[0] == 0x89, ascii(1..<4) == "PNG" { return "png" }
    if ascii(0..<3) == "GIF" { return "gif" }
    if ascii(0..<4) == "RIFF" { return ascii(8..<12) == "WEBP" ? "webp" : ascii(8..<12) == "WAVE" ? "wav" : nil }
    if ascii(0..<3) == "ID3" { return "mp3" }
    if ascii(0..<4) == "fLaC" { return "flac" }
    if ascii(0..<4) == "OggS" { return "ogg" }
    if ascii(4..<8) == "ftyp" {
      let brand = ascii(8..<12)
      if brand.hasPrefix("M4A") { return "m4a" }
      if brand.hasPrefix("avi") { return "avif" }
      if brand.hasPrefix("hei") || brand.hasPrefix("mif") { return "heic" }
      return brand.hasPrefix("qt") ? "mov" : nil
    }
    return nil
  }

  static func plain(_ s: String) -> String {
    guard s.contains("&") else { return s }
    let names: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
    var out = "", rest = Substring(s)
    while let i = rest.firstIndex(of: "&") {
      out += rest[..<i]
      rest = rest[i...]
      if let semi = rest.prefix(12).firstIndex(of: ";") {
        let code = String(rest[rest.index(after: i)..<semi])
        var hit = names[code]
        if hit == nil, code.hasPrefix("#") {
          let hex = code.lowercased().hasPrefix("#x")
          if let n = UInt32(code.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), let u = Unicode.Scalar(n) { hit = String(Character(u)) }
        }
        if let hit = hit { out += hit; rest = rest[rest.index(after: semi)...]; continue }
      }
      out += "&"
      rest = rest[rest.index(after: i)...]
    }
    return out + rest
  }
}

// MARK: - Encrypted storage

/// One encrypted file per page and per reference. Records are used on the main thread,
/// `build`, `data` and `export` may run on any thread.
final class ProStore {
  static let attribute = "local.iinapro.page"
  private static let chunk = 4 * 1024 * 1024
  private let records: URL
  private let blobs: URL
  private let temp: URL
  private let key: SymmetricKey
  private let fm = FileManager.default
  private(set) var all = [String: ProPage]() { didSet { places = nil } }
  /// Which pages belong to a path. Built again after every change, a gallery asks for thousands of files.
  private var places: [String: [String]]?
  private(set) var unreadable = 0

  init(root: URL, temp: URL) throws {
    records = root.appendingPathComponent("records", isDirectory: true)
    blobs = root.appendingPathComponent("blobs", isDirectory: true)
    self.temp = temp
    for dir in [records, blobs] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let files = try fm.contentsOfDirectory(at: records, includingPropertiesForKeys: nil).filter { $0.pathExtension == "pro" }
    let keyFile = root.appendingPathComponent("key")
    if let data = try? Data(contentsOf: keyFile), data.count == 32 {
      key = SymmetricKey(data: data)
    } else {
      // Never replace the key while encrypted records depend on it.
      guard files.isEmpty, !fm.fileExists(atPath: keyFile.path) else { throw ProStoreError.missingKey }
      key = SymmetricKey(size: .bits256)
      try key.withUnsafeBytes { Data($0) }.write(to: keyFile, options: [.atomic])
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    }
    for file in files {
      if let box = try? Data(contentsOf: file), let sealed = try? AES.GCM.SealedBox(combined: box),
         let data = try? AES.GCM.open(sealed, using: key), let value = try? JSONDecoder().decode(ProPage.self, from: data) {
        all[value.id] = value
      } else { unreadable += 1 }
    }
    clearTemp()
    collectGarbage()
  }

  func clearTemp() { try? fm.removeItem(at: temp) }

  /// Remove stored files that no record uses. Skipped if any record could not be read.
  /// New files stay, a second copy of the app could be writing them right now.
  private func collectGarbage() {
    guard unreadable == 0 else { return }
    let used = Set(all.values.flatMap { $0.items.map { $0.id } + [$0.html] })
    for file in (try? fm.contentsOfDirectory(at: blobs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    where !used.contains(file.deletingPathExtension().lastPathComponent) {
      let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
      if Date().timeIntervalSince(date) > 3600 { try? fm.removeItem(at: file) }
    }
  }

  // MARK: Linking a page to a file

  static func tag(_ url: URL) -> String? { tag(path: url.path) }
  private static func tag(path: String) -> String? {
    var buffer = [UInt8](repeating: 0, count: 64)
    let n = getxattr(path, attribute, &buffer, buffer.count, 0, 0)
    guard n > 0 else { return nil }
    return String(bytes: buffer.prefix(n), encoding: .utf8)
  }

  @discardableResult
  static func setTag(_ url: URL, _ id: String?) -> Bool {
    guard let id = id else { return removexattr(url.path, attribute, 0) == 0 }
    let bytes = Array(id.utf8)
    return setxattr(url.path, attribute, bytes, bytes.count, 0, 0) == 0
  }

  static func size(_ path: String) -> Int64 {
    ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? -1
  }

  static func hash(_ url: URL) -> String? {
    guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    var sha = SHA256()
    while true {
      let part: Data? = autoreleasepool { try? file.read(upToCount: chunk) }
      guard let part = part, !part.isEmpty else { break }
      sha.update(data: part)
    }
    return ProHTML.hex(sha.finalize())
  }

  /// `deep` also compares the content, for files that lost their mark on the way.
  func find(_ url: URL, deep: Bool = false) -> ProPage? {
    let path = url.standardizedFileURL.path
    if let id = Self.tag(path: path), var value = all[id] {
      if !value.links.contains(where: { $0.path == path }) {
        // Moved or copied in Finder.
        let here = ProLink(path: path, size: Self.size(path))
        if let gone = value.links.firstIndex(where: { $0.size == here.size && !fm.fileExists(atPath: $0.path) }) { value.links[gone] = here }
        else { value.links.append(here) }
        try? write(value)
      }
      return value
    }
    if places == nil {
      var map = [String: [String]]()
      for page in all.values { for link in page.links { map[link.path, default: []].append(page.id) } }
      places = map
    }
    let near = (places?[path] ?? []).compactMap { all[$0] }
    if near.isEmpty && !deep { return nil }
    let size = Self.size(path)
    if let hit = near.filter({ $0.links.contains { $0.path == path && $0.size == size } }).max(by: { $0.changed < $1.changed }) { return hit }
    guard deep, size > 0 else { return nil }
    let same = all.values.filter { $0.items.contains { $0.role == .result && Int64($0.bytes) == size } }
    guard !same.isEmpty, let hash = Self.hash(url) else { return nil }
    guard let hit = same.filter({ $0.items.contains { $0.role == .result && $0.hash == hash } }).max(by: { $0.changed < $1.changed }) else { return nil }
    Self.setTag(url, hit.id)
    return hit
  }

  func write(_ page: ProPage) throws {
    let data = try JSONEncoder().encode(page)
    guard let box = try AES.GCM.seal(data, using: key).combined else { throw ProStoreError.damaged }
    try box.write(to: records.appendingPathComponent(page.id + ".pro"), options: .atomic)
    all[page.id] = page
  }

  /// Reads the page and stores everything. Nothing is linked yet.
  func build(_ file: URL) throws -> ProPage {
    let html = try ProHTML(Data(contentsOf: file, options: .mappedIfSafe))
    var page = ProPage()
    page.title = html.title
    page.model = html.model
    page.url = html.url
    page.saved = html.saved
    page.texts = html.texts
    page.params = html.params
    page.missing = html.missing
    var written = [String]()
    do {
      var slim = html.slim
      for found in html.media {
        var item = ProItem(kind: found.kind, role: found.role, field: found.field, name: found.name, ext: found.ext,
                           bytes: found.data.count, hash: found.hash)
        let probe = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(found.ext)
        try found.data.write(to: probe)
        ProThumb.describe(probe, &item)
        try? fm.removeItem(at: probe)
        written.append(item.id)
        try store(found.data, item.id)
        // Reading it back proves that the original may go to the trash.
        guard ProHTML.hex(SHA256.hash(data: try data(item.id))) == found.hash else { throw ProStoreError.damaged }
        let token = Data(found.token.utf8), own = Data("@@PRO-\(item.id)@@".utf8)
        while let r = slim.range(of: token) { slim.replaceSubrange(r, with: own) }
        page.items.append(item)
      }
      written.append(page.html)
      try store(slim, page.html)
      guard try data(page.html) == slim else { throw ProStoreError.damaged }
    } catch {
      written.forEach { try? fm.removeItem(at: blob($0)) }
      throw error
    }
    return page
  }

  func drop(_ page: ProPage) {
    guard all[page.id] == nil else { return }
    for id in page.items.map({ $0.id }) + [page.html] { try? fm.removeItem(at: blob(id)) }
  }

  func link(_ page: ProPage, to files: [URL]) throws {
    var value = page
    for url in files {
      let path = url.standardizedFileURL.path
      // The same page once more must not be thrown away in between.
      if value.links.contains(where: { $0.path == path }) { value.links.removeAll { $0.path == path } } else { unlink(url, keep: value.id) }
      value.links.append(ProLink(path: path, size: Self.size(path)))
    }
    value.changed = Date()
    try write(value)
    files.forEach { Self.setTag($0, value.id) }
  }

  /// The page goes as soon as no known file uses it any more.
  func unlink(_ url: URL, keep: String? = nil) {
    let path = url.standardizedFileURL.path
    let old = Self.tag(url)
    if old != nil { Self.setTag(url, nil) }
    let size = Self.size(path)
    for var page in all.values where page.id != keep && (page.id == old || page.links.contains(where: { $0.path == path })) {
      if page.links.contains(where: { $0.path == path }) { page.links.removeAll { $0.path == path } }
      else if let gone = page.links.firstIndex(where: { $0.size == size && !fm.fileExists(atPath: $0.path) }) { page.links.remove(at: gone) }
      if page.links.isEmpty { remove(page) } else { try? write(page) }
    }
  }

  func remove(_ page: ProPage) {
    all[page.id] = nil
    try? fm.removeItem(at: records.appendingPathComponent(page.id + ".pro"))
    drop(page)
  }

  func moved(from old: String, to new: String) {
    for var page in all.values where page.links.contains(where: { $0.path == old }) {
      page.links = page.links.map { $0.path == old ? ProLink(path: new, size: $0.size) : $0 }
      try? write(page)
    }
  }

  /// Space on disk of everything stored.
  var bytes: Int64 {
    ((try? fm.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []).reduce(0) { $0 + max(0, Self.size($1.path)) }
  }

  var latest: [ProPage] { all.values.sorted { $0.changed > $1.changed } }

  /// Where a picture, video or sound was used, also after the website compressed it again.
  func uses(hash: String?, look: UInt64?, kind: ProKind) -> [(ProPage, ProItem)] {
    latest.flatMap { page in
      page.items.filter { item in
        guard item.role == .used, item.kind == kind else { return false }
        if let hash = hash, item.hash == hash { return true }
        guard kind == .image, let a = look, let b = item.look else { return false }
        return (a ^ b).nonzeroBitCount <= 3
      }.map { (page, $0) }
    }
  }

  // MARK: Stored files

  private func blob(_ id: String) -> URL { blobs.appendingPathComponent(id + ".box") }
  private func aad(_ id: String, _ index: UInt64, _ last: Bool) -> Data { Data("\(id)|\(index)|\(last ? 1 : 0)".utf8) }

  private func store(_ data: Data, _ id: String) throws {
    let part = blobs.appendingPathComponent(id + ".part")
    guard fm.createFile(atPath: part.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
    do {
      let output = try FileHandle(forWritingTo: part)
      defer { try? output.close() }
      var index: UInt64 = 0, at = 0
      repeat {
        try autoreleasepool {
          let next = min(data.count, at + Self.chunk)
          let piece = data.subdata(in: data.startIndex + at..<data.startIndex + next)
          guard let box = try AES.GCM.seal(piece, using: key, authenticating: aad(id, index, next == data.count)).combined else {
            throw ProStoreError.damaged
          }
          var length = UInt32(box.count).littleEndian
          try output.write(contentsOf: Data(bytes: &length, count: 4))
          try output.write(contentsOf: box)
          at = next
        }
        index += 1
      } while at < data.count
      try output.synchronize()
      try fm.moveItem(at: part, to: blob(id))
    } catch {
      try? fm.removeItem(at: part)
      throw error
    }
  }

  func data(_ id: String) throws -> Data {
    let input = try FileHandle(forReadingFrom: blob(id))
    defer { try? input.close() }
    func next() throws -> Data? {
      guard let head = try input.read(upToCount: 4), !head.isEmpty else { return nil }
      guard head.count == 4 else { throw ProStoreError.damaged }
      let count = head.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
      guard count > 0, count <= Self.chunk + 64, let body = try input.read(upToCount: count), body.count == count else {
        throw ProStoreError.damaged
      }
      return body
    }
    var result = Data()
    var index: UInt64 = 0
    var current = try next()
    guard current != nil else { throw ProStoreError.damaged }
    while let body = current {
      try autoreleasepool {
        let following = try next()
        do {
          result.append(try AES.GCM.open(AES.GCM.SealedBox(combined: body), using: key, authenticating: aad(id, index, following == nil)))
        } catch { throw ProStoreError.damaged }
        current = following
      }
      index += 1
    }
    return result
  }

  /// Decrypt into the temporary folder, named image1.png, video2.mp4 and so on.
  func export(_ item: ProItem, label: String) throws -> URL {
    let dir = temp.appendingPathComponent(item.id, isDirectory: true)
    let target = dir.appendingPathComponent(label).appendingPathExtension(item.ext)
    if fm.fileExists(atPath: target.path) { return target }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try data(item.id).write(to: target, options: .atomic)
    return target
  }

  /// The complete page again, with every file at its place.
  func page(_ page: ProPage) throws -> Data {
    let slim = try data(page.html)
    let mark = Data("@@PRO-".utf8), stop = Data("@@".utf8)
    var out = Data(capacity: slim.count + page.items.reduce(0) { $0 + $1.bytes * 4 / 3 })
    var at = slim.startIndex
    while let r = slim.range(of: mark, in: at..<slim.endIndex), let e = slim.range(of: stop, in: r.upperBound..<slim.endIndex) {
      let id = String(decoding: slim[r.upperBound..<e.lowerBound], as: UTF8.self)
      guard let item = page.items.first(where: { $0.id == id }) else {
        out.append(slim[at..<r.upperBound])
        at = r.upperBound
        continue
      }
      out.append(slim[at..<r.lowerBound])
      out.append(try data(item.id).base64EncodedData())
      at = e.upperBound
    }
    out.append(slim[at...])
    return out
  }

  func pageFile(_ page: ProPage) throws -> URL {
    let dir = temp.appendingPathComponent(page.id, isDirectory: true)
    let target = dir.appendingPathComponent("Page.html")
    if fm.fileExists(atPath: target.path) { return target }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try self.page(page).write(to: target, options: .atomic)
    return target
  }
}

/// Finds out which page belongs to which file.
enum ProMatch {
  /// 0 nothing, 1 looks alike, 2 identical content.
  static func score(_ page: ProPage, _ item: ProItem) -> Int {
    var best = 0
    // The examples further down on a page only count when it has no result of its own.
    let own: ProItem.Role = page.items.contains { $0.role == .result } ? .result : .other
    for other in page.items where other.kind == item.kind && other.role == own {
      if other.hash == item.hash { return 2 }
      guard let a = other.look, let b = item.look, (a ^ b).nonzeroBitCount <= 6, a != 0, b != 0 else { continue }
      if item.kind == .image || abs(other.seconds - item.seconds) < 0.25 { best = 1 }
    }
    return best
  }

  static func describe(_ url: URL) -> ProItem {
    var item = ProItem(kind: ProKind.of(url) ?? .video, role: .result, name: url.lastPathComponent, ext: url.pathExtension.lowercased(),
                       bytes: Int(ProStore.size(url.path)), hash: "")
    ProThumb.describe(url, &item)
    item.hash = ProStore.hash(url) ?? ""
    return item
  }

  /// Best pairs first, every page and every file once.
  static func pairs(_ pages: [ProPage], _ files: [ProItem]) -> [(page: Int, file: Int)] {
    var rated = [(Int, Int, Int)]()
    for (p, page) in pages.enumerated() {
      for (f, file) in files.enumerated() {
        let s = score(page, file)
        if s > 0 { rated.append((s, p, f)) }
      }
    }
    rated.sort { ($0.0, -$0.1, -$0.2) > ($1.0, -$1.1, -$1.2) }
    var result = [(page: Int, file: Int)](), usedPages = Set<Int>(), usedFiles = Set<Int>()
    for (_, p, f) in rated where !usedPages.contains(p) && !usedFiles.contains(f) {
      result.append((p, f))
      usedPages.insert(p)
      usedFiles.insert(f)
    }
    return result
  }
}

enum ProThumb {
  static func size(_ data: Data) -> CGSize? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = info[kCGImagePropertyPixelWidth] as? NSNumber, let h = info[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
    return CGSize(width: w.doubleValue, height: h.doubleValue)
  }

  static func reduce(_ data: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                           kCGImageSourceThumbnailMaxPixelSize: 200] as CFDictionary).flatMap { jpeg($0) }
  }

  static func small(_ url: URL, _ pixels: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels
    ] as CFDictionary)
  }

  /// Size, length, small picture and a fingerprint of what it looks like.
  static func describe(_ url: URL, _ item: inout ProItem) {
    var image: CGImage?
    switch item.kind {
    case .image:
      if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
         let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
        item.width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        item.height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
      }
      image = small(url, 240)
    case .video, .audio:
      let asset = AVURLAsset(url: url)
      let t = asset.duration.seconds
      item.seconds = t.isFinite && t > 0 ? t : 0
      guard let track = asset.tracks(withMediaType: .video).first else { return }
      let box = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
      item.width = Int(abs(box.width))
      item.height = Int(abs(box.height))
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 240, height: 240)
      image = (try? generator.copyCGImage(at: CMTime(seconds: min(0.5, item.seconds / 2), preferredTimescale: 600), actualTime: nil))
        ?? (try? generator.copyCGImage(at: .zero, actualTime: nil))
    }
    guard let cg = image else { return }
    item.look = look(cg)
    item.thumb = jpeg(cg)
  }

  static func jpeg(_ cg: CGImage) -> Data? {
    let data = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(output, cg, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
    return CGImageDestinationFinalize(output) ? data as Data : nil
  }

  /// 64 comparisons of neighbouring brightness values.
  static func look(_ cg: CGImage) -> UInt64? {
    var pixels = [UInt8](repeating: 0, count: 72)
    let ok: Bool = pixels.withUnsafeMutableBufferPointer { ptr in
      guard let ctx = CGContext(data: ptr.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      ctx.interpolationQuality = .high
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 9, height: 8))
      return true
    }
    guard ok else { return nil }
    var bits: UInt64 = 0
    for y in 0..<8 { for x in 0..<8 { bits = bits << 1 | (pixels[y * 9 + x] > pixels[y * 9 + x + 1] ? 1 : 0) } }
    return bits
  }
}

// MARK: - Comparison

enum ProDiff {
  /// Ranges (UTF-16) that exist only on the left or only on the right.
  static func changes(_ a: String, _ b: String) -> (left: [NSRange], right: [NSRange]) {
    var left = [NSRange](), right = [NSRange]()
    let x = tokens(a, sentences: true), y = tokens(b, sentences: true)
    for block in blocks(x.map { $0.text }, y.map { $0.text }) {
      let p = x[block.0], q = y[block.1]
      let small = tokens(p.map { $0.text }.joined(), sentences: false)
      let other = tokens(q.map { $0.text }.joined(), sentences: false)
      let base = p.first?.range.location ?? 0, base2 = q.first?.range.location ?? 0
      for part in blocks(small.map { $0.text }, other.map { $0.text }) {
        append(small[part.0], base, &left)
        append(other[part.1], base2, &right)
      }
    }
    return (left, right)
  }

  private struct Token { let text: String; let range: NSRange }

  private static func append(_ slice: ArraySlice<Token>, _ base: Int, _ list: inout [NSRange]) {
    guard let first = slice.first, let last = slice.last else { return }
    list.append(NSRange(location: base + first.range.location, length: NSMaxRange(last.range) - first.range.location))
  }

  private static func tokens(_ s: String, sentences: Bool) -> [Token] {
    var result = [Token](), current = "", start = 0, position = 0
    func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
    func flush() {
      guard !current.isEmpty else { return }
      result.append(Token(text: current, range: NSRange(location: start, length: position - start)))
      current = ""
      start = position
    }
    for c in s {
      if !sentences, let last = current.last, !(isWord(last) && isWord(c)) { flush() }
      current.append(c)
      position += c.utf16.count
      if sentences, c.isNewline || c == "." || c == "!" || c == "?" || c == "," { flush() }
    }
    flush()
    return result
  }

  /// Changed blocks between two lists, from a longest common subsequence.
  private static func blocks(_ a: [String], _ b: [String]) -> [(Range<Int>, Range<Int>)] {
    var head = 0
    while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
    var n = a.count, m = b.count
    while n > head, m > head, a[n - 1] == b[m - 1] { n -= 1; m -= 1 }
    guard n > head || m > head else { return [] }
    let w = m - head, h = n - head
    guard w > 0, h > 0, w * h <= 4_000_000 else { return [(head..<n, head..<m)] }
    var table = [Int32](repeating: 0, count: (w + 1) * (h + 1))
    for i in stride(from: h - 1, through: 0, by: -1) {
      for j in stride(from: w - 1, through: 0, by: -1) {
        table[i * (w + 1) + j] = a[head + i] == b[head + j]
          ? table[(i + 1) * (w + 1) + j + 1] + 1
          : max(table[(i + 1) * (w + 1) + j], table[i * (w + 1) + j + 1])
      }
    }
    var result = [(Range<Int>, Range<Int>)]()
    var i = 0, j = 0, si = 0, sj = 0
    func close() {
      if i > si || j > sj { result.append((head + si..<head + i, head + sj..<head + j)) }
    }
    while i < h, j < w {
      if a[head + i] == b[head + j] {
        close()
        i += 1; j += 1
        si = i; sj = j
      } else if table[(i + 1) * (w + 1) + j] >= table[i * (w + 1) + j + 1] { i += 1 } else { j += 1 }
    }
    i = h; j = w
    close()
    return result
  }
}

// MARK: - Exports

// MARK: - Cutting a picture

/// A part of a picture, in pixels as they are stored in the file.
struct ProCut: Equatable {
  var x: Int, y: Int, w: Int, h: Int

  init(x: Int, y: Int, w: Int, h: Int) { (self.x, self.y, self.w, self.h) = (x, y, w, h) }

  /// The way it is remembered: @width:height:x:y
  var text: String { "@\(w):\(h):\(x):\(y)" }

  init?(_ text: String) {
    guard text.hasPrefix("@") else { return nil }
    let parts = text.dropFirst().split(separator: ":", omittingEmptySubsequences: false), n = parts.compactMap { Int($0) }
    guard parts.count == 4, n.count == 4, n[0] > 0, n[1] > 0, n[2] >= 0, n[3] >= 0 else { return nil }
    self.init(x: n[2], y: n[3], w: n[0], h: n[1])
  }
}

/// A picture as it lies in the file, and how it is seen.
struct ProSource: Equatable {
  var width: Int, height: Int
  /// Width of one stored pixel divided by its height.
  var pixel = 1.0
  /// Turned to the right on the way to the screen.
  var turn = 0
  var mirror = false, flip = false

  init(width: Int, height: Int, pixel: Double = 1, turn: Int = 0, mirror: Bool = false, flip: Bool = false) {
    (self.width, self.height) = (max(2, width), max(2, height))
    self.pixel = pixel.isFinite && pixel > 0.05 && pixel < 20 ? pixel : 1
    self.turn = ((turn % 360) + 360) % 360
    self.mirror = mirror
    self.flip = flip
  }

  /// The upright size in square pixels.
  var seen: CGSize {
    let w = (Double(width) * max(1, pixel)).rounded(), h = (Double(height) * max(1, 1 / pixel)).rounded()
    return turn % 180 == 0 ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
  }

  static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

  /// From a part of what is seen, 0 to 1 from the upper left corner, to whole pixels in the file.
  func cut(_ part: CGRect) -> ProCut {
    var r = part.standardized.intersection(Self.whole)
    if r.isNull { r = Self.whole }
    switch turn {
    case 90: r = CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    case 180: r = CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
    case 270: r = CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
    default: break
    }
    if mirror { r.origin.x = 1 - r.maxX }
    if flip { r.origin.y = 1 - r.maxY }
    /// Even numbers, because colour is stored for two pixels at a time.
    func span(_ from: CGFloat, _ to: CGFloat, _ total: Int) -> (Int, Int) {
      let top = total / 2 * 2, least = min(16, top)
      func even(_ v: CGFloat) -> Int { min(top, max(0, Int((Double(v) * Double(total) / 2).rounded()) * 2)) }
      let a = min(even(from), top - least)
      return (a, max(least, even(to) - a))
    }
    let (x, w) = span(r.minX, r.maxX, width), (y, h) = span(r.minY, r.maxY, height)
    return ProCut(x: x, y: y, w: w, h: h)
  }

  /// Where a cut lies in what is seen.
  func part(_ cut: ProCut) -> CGRect {
    let w = Double(width), h = Double(height)
    var r = CGRect(x: Double(cut.x) / w, y: Double(cut.y) / h, width: Double(cut.w) / w, height: Double(cut.h) / h).intersection(Self.whole)
    if r.isNull || r.isEmpty { return Self.whole }
    if mirror { r.origin.x = 1 - r.maxX }
    if flip { r.origin.y = 1 - r.maxY }
    switch turn {
    case 90: return CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
    case 180: return CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
    case 270: return CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    default: return r
    }
  }

  func isWhole(_ cut: ProCut) -> Bool { cut.x <= 1 && cut.y <= 1 && width - cut.w - cut.x <= 1 && height - cut.h - cut.y <= 1 }

  /// The largest part with this shape, taken from the middle.
  func middle(_ shape: Double) -> CGRect {
    let s = seen, now = Double(s.width / s.height)
    guard shape.isFinite, shape > 0 else { return Self.whole }
    let w = min(1, shape / now), h = min(1, now / shape)
    return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
  }
}

/// What goes away at the four sides, in pixels as they are seen.
struct ProEdges: Equatable {
  var left = 0, right = 0, top = 0, bottom = 0

  init(left: Int = 0, right: Int = 0, top: Int = 0, bottom: Int = 0) { (self.left, self.right, self.top, self.bottom) = (left, right, top, bottom) }

  init(_ part: CGRect, _ size: CGSize) {
    func n(_ v: CGFloat) -> Int { max(0, Int(v.rounded())) }
    self.init(left: n(part.minX * size.width), right: n((1 - part.maxX) * size.width), top: n(part.minY * size.height), bottom: n((1 - part.maxY) * size.height))
  }

  /// At least 16 pixels stay in both directions.
  func part(_ size: CGSize) -> CGRect {
    func span(_ a: Int, _ b: Int, _ total: CGFloat) -> (CGFloat, CGFloat) {
      let rest = max(0, total - 16), from = min(CGFloat(max(0, a)), rest), to = min(CGFloat(max(0, b)), rest - from)
      return (from / total, (total - from - to) / total)
    }
    let (x, w) = span(left, right, max(16, size.width)), (y, h) = span(top, bottom, max(16, size.height))
    return CGRect(x: x, y: y, width: w, height: h)
  }
}

/// A picture for tube televisions: always 4:3, cut a little and stretched a little.
enum ProTube: Int, CaseIterable {
  case pal, ntsc

  static let shape = 4.0 / 3.0
  static let width = 720
  var lines: Int { self == .pal ? 576 : 480 }
  /// Shape of the pixels, so that 720 of them fill 4:3 exactly.
  var pixel: (Int, Int) { self == .pal ? (16, 15) : (8, 9) }
  var title: String { self == .pal ? "576p PAL" : "480p NTSC" }

  /// The name of the new film: "titanic.german.1997.1080p" becomes "titanic.german.1997.FS.-PAL". The old size is no longer true, FS stands for fullscreen.
  func name(_ stem: String) -> String {
    let end = self == .pal ? "-PAL" : "-NTSC"
    guard !stem.hasSuffix(end) else { return stem }
    let size = #"(?<![\p{L}\p{N}])(?:[1-9]\d{2,3}[pi](?:\d{2,3})?|[1-9]\d{2,3} ?[x×] ?[1-9]\d{2,3}|[248]k|(?:u|f)?hd)(?![\p{L}\p{N}])"#
    guard let search = try? NSRegularExpression(pattern: size, options: .caseInsensitive) else { return stem + end }
    var name = stem, there = stem.range(of: #"(?<![\p{L}\p{N}])FS(?![\p{L}\p{N}])"#, options: .regularExpression) != nil
    let found = search.matches(in: stem, range: NSRange(stem.startIndex..., in: stem))
    // From the end, so that the places in front of it stay where they are.
    for (i, one) in found.enumerated().reversed() {
      guard var range = Range(one.range, in: name) else { continue }
      if i == 0, !there { name.replaceSubrange(range, with: "FS"); there = true; continue }
      while range.lowerBound > name.startIndex, " ._-".contains(name[name.index(before: range.lowerBound)]) { range = name.index(before: range.lowerBound)..<range.upperBound }
      name.removeSubrange(range)
    }
    return name + (name.hasSuffix(".FS") ? "." : "") + end
  }

  /// 0.056: everything looks 5.6 % taller than it is. Below 0 it looks wider.
  static func stretch(_ size: CGSize, _ edges: ProEdges) -> Double {
    let w = Double(size.width) - Double(edges.left + edges.right), h = Double(size.height) - Double(edges.top + edges.bottom)
    guard w > 0, h > 0 else { return 0 }
    return w / h / shape - 1
  }

  /// How much both sides, or top and bottom, have to lose until this stretch is left. Always even.
  static func side(_ size: CGSize, stretch: Double, _ wide: Bool? = nil) -> Int {
    let w = Double(size.width), h = Double(size.height)
    let extra = wide ?? Self.wide(size) ? w - h * shape * (1 + stretch) : h - w / shape * (1 + stretch)
    return max(0, Int((extra / 4).rounded()) * 2)
  }

  /// Whether the picture is wider than the television.
  static func wide(_ size: CGSize) -> Bool { size.width / size.height >= CGFloat(shape) }

  static func edges(_ size: CGSize, _ side: Int) -> ProEdges {
    wide(size) ? ProEdges(left: side, right: side) : ProEdges(top: side, bottom: side)
  }

  /// A good start: hardly visible stretching, in round numbers. 200 for Full HD.
  static func compromise(_ size: CGSize, _ wide: Bool? = nil) -> Int {
    let exact = side(size, stretch: 0.055, wide), step = max(size.width, size.height) >= 1000 ? 10 : 2
    return min(side(size, stretch: 0, wide), Int((Double(exact) / Double(step)).rounded()) * step)
  }

  static func judge(_ stretch: Double) -> String {
    let s = abs(stretch)
    return s < 0.004 ? "true 4:3" : s <= 0.062 ? "hardly noticeable" : s <= 0.1 ? "slightly visible" : "clearly visible"
  }
}

/// Where the parts of the slim bar lie. The lines for volume and time always have the same length.
struct ProBarPlan: Equatable {
  struct Span: Equatable {
    var x: CGFloat, width: CGFloat
    var end: CGFloat { x + width }
  }
  let previous, play, next, speaker, volume, time: Span
  let divider, clock: CGFloat
  /// Right edge of the remaining time, nil if there is no room for it.
  let rest: CGFloat?
  /// Free space on both sides of a line.
  let inset: CGFloat
  /// 0 in the smallest window, 1 from 440 points on.
  let room: CGFloat

  static func room(_ width: CGFloat) -> CGFloat { max(0, min(1, (width - 285) / 155)) }

  init(width: CGFloat, clock: CGFloat, rest: CGFloat) {
    let r = Self.room(width)
    func mix(_ small: CGFloat, _ large: CGFloat) -> CGFloat { small + (large - small) * r }
    var x = mix(9, 11)
    func next(_ width: CGFloat) -> Span { defer { x += width }; return Span(x: x, width: width) }
    let side = mix(20, 27)
    previous = next(side)
    play = next(mix(22, 29))
    self.next = next(side)
    speaker = next(mix(21, 27))
    let gap = mix(11, 16), after = mix(4, 8), right = mix(11, 15)
    func each(_ last: CGFloat) -> CGFloat { (width - x - gap - clock - after - last - right) / 2 }
    var length = each(rest + after), last: CGFloat? = width - right
    // Long films in tiny windows: the lines are more important than the remaining time.
    if length < 36 { length = each(0); last = nil }
    length = max(12, length)
    volume = Span(x: x, width: length)
    divider = x + length + gap * 0.3
    self.clock = x + length + gap
    time = Span(x: self.clock + clock + after, width: length)
    self.rest = last
    inset = mix(4, 6)
    room = r
  }
}

// MARK: - New movies

protocol ProTask: AnyObject {
  /// Both closures run on the main thread.
  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void)
  func cancel()
}

enum ProMovieError: LocalizedError {
  case unsupported(String), cancelled, tooShort, space(String, Int64), broken(String, String)
  var errorDescription: String? {
    switch self {
    case .unsupported(let name): return "macOS can’t export “\(name)”. MP4, MOV, MP3 and WAV work."
    case .space(let name, let bytes): return "“\(name)” needs \(ByteCountFormatter.string(fromByteCount: max(1, bytes), countStyle: .file)) more free space on this Mac."
    case .broken(let name, let why): return "“\(name)” can’t be read (\(why))."
    case .cancelled: return "Cancelled"
    case .tooShort: return "A and B are too close together. Set B a little later."
    }
  }
}

enum ProMovie {
  static func time(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 60000) }

  /// Only the part between two points, with every sound track.
  static func segment(_ url: URL, from a: Double, to b: Double) throws -> AVMutableComposition {
    let asset = AVURLAsset(url: url)
    let total = asset.duration.seconds
    let track = asset.tracks(withMediaType: .video).first
    guard track != nil || !asset.tracks(withMediaType: .audio).isEmpty, asset.isExportable, total.isFinite, total > 0 else {
      throw ProMovieError.unsupported(url.lastPathComponent)
    }
    let start = max(0, min(a, b)), end = min(total, max(a, b))
    guard end - start >= 0.1 else { throw ProMovieError.tooShort }
    let out = AVMutableComposition()
    try out.insertTimeRange(CMTimeRange(start: time(start), end: time(end)), of: asset, at: .zero)
    if let track = track { out.tracks(withMediaType: .video).first?.preferredTransform = track.preferredTransform }
    return out
  }

  /// The widest clip gives the shape, the tallest one the height. So nothing is ever cut off or made smaller, the others get black bars.
  /// Not more than 4K, because hardly anything plays larger movies.
  static func canvas(_ sizes: [CGSize]) -> CGSize {
    let good = sizes.filter { $0.width >= 2 && $0.height >= 2 }
    guard let shape = good.map({ $0.width / $0.height }).max(), let height = good.map({ $0.height }).max() else { return .zero }
    let width = height * shape, limit = min(1, 3840 / max(width, height), 2160 / min(width, height))
    func even(_ v: CGFloat) -> CGFloat { max(2, (v * limit / 2).rounded() * 2) }
    return CGSize(width: even(width), height: even(height))
  }

  /// One clip of a longer movie.
  struct Clip {
    let url: URL, asset: AVURLAsset, video: AVAssetTrack, box: CGRect
    var range: CMTimeRange { video.timeRange }
    /// With its sound, which often goes on a little after the last picture.
    var whole: CMTime {
      guard let tone = asset.tracks(withMediaType: .audio).first, tone.timeRange.end > range.end else { return range.end }
      return tone.timeRange.end
    }

    init(_ url: URL) throws {
      self.url = url
      asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      guard asset.isExportable, let video = asset.tracks(withMediaType: .video).first,
            video.timeRange.duration.seconds > 0 else { throw ProMovieError.unsupported(url.lastPathComponent) }
      self.video = video
      box = CGRect(origin: .zero, size: video.naturalSize).applying(video.preferredTransform).standardized
      guard box.width >= 2, box.height >= 2 else { throw ProMovieError.unsupported(url.lastPathComponent) }
    }
  }

  /// Pictures per second. A recording where a picture stays for minutes has a tiny average, there the shortest one counts.
  static func pace(_ track: AVAssetTrack) -> Float {
    let short = track.minFrameDuration.seconds
    return short.isFinite && short > 1 / 121 && Float(1 / short) > track.nominalFrameRate * 1.5 ? Float(1 / short) : track.nominalFrameRate
  }

  /// Clips one after another.
  static func join(_ urls: [URL]) throws -> (AVMutableComposition, AVMutableVideoComposition) { try join(urls.map(Clip.init)) }

  static func join(_ clips: [Clip]) throws -> (AVMutableComposition, AVMutableVideoComposition) {
    let out = AVMutableComposition()
    guard let picture = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      throw CocoaError(.fileWriteUnknown)
    }
    let size = canvas(clips.map { $0.box.size })
    var sound: AVMutableCompositionTrack?
    var fps: Float = 0
    var cursor = CMTime.zero
    var instructions = [AVMutableVideoCompositionInstruction]()
    for clip in clips {
      let video = clip.video, box = clip.box, range = clip.range, whole = clip.whole
      fps = max(fps, pace(video))
      try picture.insertTimeRange(range, of: video, at: cursor + range.start)
      // The last picture waits for the end of the sound.
      if whole > range.end {
        let step = CMTimeMinimum(CMTime(seconds: 1 / Double(max(1, pace(video))), preferredTimescale: 60000), range.duration), place = cursor + range.end
        try picture.insertTimeRange(CMTimeRange(start: range.end - step, duration: step), of: video, at: place)
        picture.scaleTimeRange(CMTimeRange(start: place, duration: step), toDuration: whole - range.end)
      }
      try add(clip, to: out, &sound, at: cursor)
      let scale = min(size.width / box.width, size.height / box.height)
      let fit = video.preferredTransform
        .concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(CGAffineTransform(translationX: (size.width - box.width * scale) / 2,
                                         y: (size.height - box.height * scale) / 2))
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: picture)
      layer.setTransform(fit, at: cursor)
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = CMTimeRange(start: cursor, duration: whole)
      instruction.layerInstructions = [layer]
      instructions.append(instruction)
      cursor = cursor + whole
    }
    guard !instructions.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
    let edit = AVMutableVideoComposition()
    edit.renderSize = size
    edit.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps > 0 ? min(fps, 60) : 30) * 1000))
    edit.instructions = instructions
    return (out, edit)
  }

  /// The first sound track of a clip, exactly where its picture is. Without one it stays silent there.
  static func add(_ clip: Clip, to out: AVMutableComposition, _ sound: inout AVMutableCompositionTrack?, at cursor: CMTime) throws {
    guard let audio = clip.asset.tracks(withMediaType: .audio).first else { return }
    let shared = CMTimeRange(start: .zero, end: clip.whole).intersection(audio.timeRange)
    guard shared.duration.seconds > 0 else { return }
    if sound == nil { sound = out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
    try sound?.insertTimeRange(shared, of: audio, at: cursor + shared.start)
  }
}

/// Writes to a temporary file first, then moves the finished movie without replacing anything.
final class ProJob: ProTask {
  private let session: AVAssetExportSession
  private let folder: URL
  private let stem: String
  private let temp: URL
  private let ext: String
  private var timer: Timer?

  init(_ asset: AVAsset, edit: AVVideoComposition?, stem: String, folder: URL) throws {
    let sound = asset.tracks(withMediaType: .video).isEmpty
    guard let task = AVAssetExportSession(asset: asset, presetName: sound ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality) else {
      throw CocoaError(.fileWriteUnknown)
    }
    session = task
    self.folder = folder
    self.stem = stem
    let type: AVFileType = sound ? .m4a : task.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
    ext = sound ? "m4a" : type == .mp4 ? "mp4" : "mov"
    temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    task.videoComposition = edit
    task.outputURL = temp
    task.outputFileType = type
    task.shouldOptimizeForNetworkUse = true
  }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    let ticker = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      if let self = self { progress(Double(self.session.progress)) }
    }
    RunLoop.main.add(ticker, forMode: .common)
    timer = ticker
    session.exportAsynchronously {
      DispatchQueue.main.async {
        self.timer?.invalidate()
        self.timer = nil
        defer { try? FileManager.default.removeItem(at: self.temp) }
        switch self.session.status {
        case .completed: done(Result { try Self.place(self.temp, in: self.folder, stem: self.stem, ext: self.ext) })
        case .cancelled: done(.failure(ProMovieError.cancelled))
        default: done(.failure(self.session.error ?? CocoaError(.fileWriteUnknown)))
        }
      }
    }
  }

  func cancel() { session.cancelExport() }

  static func place(_ file: URL, in folder: URL, stem: String, ext: String) throws -> URL {
    for n in 1..<10000 {
      let target = folder.appendingPathComponent(stem + (n == 1 ? "" : " \(n)")).appendingPathExtension(ext)
      if FileManager.default.fileExists(atPath: target.path) { continue }
      do {
        try FileManager.default.moveItem(at: file, to: target)
        return target
      } catch CocoaError.fileWriteFileExists { continue }
    }
    throw CocoaError(.fileWriteFileExists)
  }
}
