//
//  ProBoxes.swift
//  IINA Pro
//
//  Cuts MP4 and MOV files. The pictures and sounds are copied byte by byte, only the lists that say where they are get written anew.
//  A picture can only be read with all the pictures since the last full one. Those are copied too, and the list of edits says that they are not shown.
//

import Foundation

private struct Reader {
  let data: Data
  func u8(_ i: Int) -> Int { i >= 0 && i < data.count ? Int(data[data.startIndex + i]) : 0 }
  func u16(_ i: Int) -> Int { u8(i) << 8 | u8(i + 1) }
  func u32(_ i: Int) -> Int { u16(i) << 16 | u16(i + 2) }
  func i32(_ i: Int) -> Int { Int(Int32(truncatingIfNeeded: u32(i))) }
  func u64(_ i: Int) -> Int { Int(truncatingIfNeeded: UInt64(u32(i)) << 32 | UInt64(u32(i + 4))) }
  func bytes(_ from: Int, _ to: Int) -> Data { data.subdata(in: data.startIndex + max(0, from)..<data.startIndex + max(from, min(to, data.count))) }
}

private struct Box {
  let type: String, start: Int, body: Int, end: Int
}

private extension Data {
  mutating func add8(_ v: Int) { append(UInt8(truncatingIfNeeded: v)) }
  mutating func add16(_ v: Int) { add8(v >> 8); add8(v) }
  mutating func add32(_ v: Int) { add16(v >> 16); add16(v) }
  mutating func add64(_ v: Int) { add32(v >> 32); add32(v) }
  mutating func put32(_ v: Int, at i: Int) { for k in 0..<4 { self[startIndex + i + k] = UInt8(truncatingIfNeeded: v >> (24 - 8 * k)) } }
  mutating func put64(_ v: Int, at i: Int) { put32(v >> 32, at: i); put32(v, at: i + 4) }
}

private func box(_ type: String, _ body: Data) -> Data {
  var d = Data()
  d.add32(body.count + 8)
  d.append(type.data(using: .macOSRoman) ?? Data([0, 0, 0, 0]))
  d.append(body)
  return d
}

final class ProBoxes {
  enum Trouble: Error { case unknown(String) }

  /// One picture or sound track.
  private final class Track {
    let kind: String, box: Box, media: [Box], tables: [String: Box], scale: Int, heads: Data
    /// One entry for each sample, unless all of them have the same size (plain sound).
    private(set) var sizes = [Int32](), fixed = 0, count = 0
    private var firsts = [Int](), places = [Int](), kinds = [Int](), inner = [Int32]()
    private(set) var starts = [Int](), step = 0, shifts = [Int32](), syncs: [Int]?
    /// (length, beginning in the track or -1 for nothing), in the units of the track.
    private(set) var edits = [(length: Int, from: Int)]()
    private(set) var rolls = false
    private var numbered = false
    private let r: Reader
    /// The pictures in the order in which they are seen.
    private(set) lazy var seen: [Int] = shifts.isEmpty ? [] : (0..<count).sorted { (pts($0), $0) < (pts($1), $1) }

    init(_ r: Reader, _ box: Box, movie: Int) throws {
      self.box = box
      self.r = r
      let mdia = try ProBoxes.child(r, box, "mdia")
      media = ProBoxes.children(r, mdia.body, mdia.end)
      let hdlr = try ProBoxes.child(r, mdia, "hdlr"), mdhd = try ProBoxes.child(r, mdia, "mdhd")
      kind = String(decoding: r.bytes(hdlr.body + 8, hdlr.body + 12), as: UTF8.self)
      scale = r.u32(mdhd.body + (r.u8(mdhd.body) == 1 ? 20 : 12))
      guard scale > 0 else { throw Trouble.unknown("mdhd") }
      let minf = try ProBoxes.child(r, mdia, "minf"), stbl = try ProBoxes.child(r, minf, "stbl")
      // The data has to be in this very file.
      if let dinf = try? ProBoxes.child(r, minf, "dinf"), let dref = try? ProBoxes.child(r, dinf, "dref") {
        for one in ProBoxes.children(r, dref.body + 8, dref.end) where r.u8(one.body + 3) & 1 == 0 { throw Trouble.unknown("dref") }
      }
      tables = Dictionary(ProBoxes.children(r, stbl.body, stbl.end).filter { !["sgpd", "sbgp"].contains($0.type) }.map { ($0.type, $0) }, uniquingKeysWith: { a, _ in a })
      guard let stsd = tables["stsd"], let stts = tables["stts"], let stsc = tables["stsc"] else { throw Trouble.unknown("stbl") }
      heads = r.bytes(stsd.start, stsd.end)
      for one in ProBoxes.children(r, stsd.body + 8, stsd.end) where ["encv", "enca", "drmi", "drms"].contains(one.type) { throw Trouble.unknown(one.type) }
      try readSizes(r)
      guard count > 0 else { throw Trouble.unknown("empty") }

      // Where the samples are.
      let long = tables["co64"], short = tables["stco"]
      guard let chunks = long ?? short else { throw Trouble.unknown("stco") }
      let chunkCount = min(r.u32(chunks.body + 4), (chunks.end - chunks.body - 8) / (long == nil ? 4 : 8)), rows = min(r.u32(stsc.body + 4), (stsc.end - stsc.body - 8) / 12)
      var sample = 0, row = 0
      places.reserveCapacity(chunkCount)
      for c in 0..<max(0, chunkCount) where sample < count {
        while row + 1 < rows, r.u32(stsc.body + 8 + 12 * (row + 1)) <= c + 1 { row += 1 }
        let many = r.u32(stsc.body + 8 + 12 * row + 4)
        guard rows > 0, many > 0 else { throw Trouble.unknown("stsc") }
        firsts.append(sample)
        places.append(long == nil ? r.u32(chunks.body + 8 + 4 * c) : r.u64(chunks.body + 8 + 8 * c))
        kinds.append(r.u32(stsc.body + 8 + 12 * row + 8))
        sample += many
      }
      guard sample >= count else { throw Trouble.unknown("chunks") }
      if fixed == 0 {
        inner = [Int32](repeating: 0, count: count)
        for c in firsts.indices {
          var at = 0
          for i in firsts[c]..<min(count, c + 1 < firsts.count ? firsts[c + 1] : count) { inner[i] = Int32(truncatingIfNeeded: at); at += Int(sizes[i]) }
        }
      }

      // When they are.
      let times = min(r.u32(stts.body + 4), (stts.end - stts.body - 8) / 8)
      if times == 1 { step = r.u32(stts.body + 12) } else {
        starts.reserveCapacity(count + 1)
        var at = 0
        for n in 0..<max(0, times) {
          let delta = r.i32(stts.body + 8 + 8 * n + 4)
          for _ in 0..<r.u32(stts.body + 8 + 8 * n) where starts.count < count { starts.append(at); at += max(0, delta) }
        }
        guard starts.count == count else { throw Trouble.unknown("stts") }
        starts.append(at)
      }
      guard step > 0 || !starts.isEmpty else { throw Trouble.unknown("stts") }
      if let ctts = tables["ctts"] {
        shifts.reserveCapacity(count)
        for n in 0..<min(r.u32(ctts.body + 4), (ctts.end - ctts.body - 8) / 8) {
          let v = Int32(truncatingIfNeeded: r.u32(ctts.body + 8 + 8 * n + 4))
          for _ in 0..<r.u32(ctts.body + 8 + 8 * n) where shifts.count < count { shifts.append(v) }
        }
        while shifts.count < count { shifts.append(0) }
      }
      if let stss = tables["stss"] { syncs = (0..<min(r.u32(stss.body + 4), (stss.end - stss.body - 8) / 4)).map { r.u32(stss.body + 8 + 4 * $0) - 1 } }
      if let entry = ProBoxes.children(r, stsd.body + 8, stsd.end).first, ["hvc1", "hev1", "dvh1", "dvhe"].contains(entry.type),
         let setup = ProBoxes.children(r, entry.body + 78, entry.end).first(where: { $0.type == "hvcC" }), r.u8(setup.body + 21) & 3 == 3 { numbered = true }
      rolls = String(decoding: r.bytes(stsd.body + 12, stsd.body + 16), as: UTF8.self) == "mp4a"

      // What of it is shown.
      let whole = dts(count)
      if let edts = try? ProBoxes.child(r, box, "edts"), let elst = try? ProBoxes.child(r, edts, "elst") {
        let wide = r.u8(elst.body) == 1, size = wide ? 20 : 12
        for n in 0..<min(r.u32(elst.body + 4), (elst.end - elst.body - 8) / size) {
          let at = elst.body + 8 + size * n, length = wide ? r.u64(at) : r.u32(at), from = wide ? r.u64(at + 8) : r.i32(at + 4)
          guard r.u16(at + size - 4) == 1, r.u16(at + size - 2) == 0 else { throw Trouble.unknown("rate") }
          let own = Int((Double(length) * Double(scale) / Double(max(1, movie))).rounded())
          // Nothing said about the length: until the end.
          edits.append((length == 0 && from >= 0 ? max(0, last() - from) : own, from))
        }
      }
      if edits.allSatisfy({ $0.from < 0 }) { edits.append((whole, 0)) }
    }

    private func last() -> Int { shifts.isEmpty ? dts(count) : (0..<count).map { pts($0) + length($0) }.max() ?? 0 }

    private func readSizes(_ r: Reader) throws {
      if let stsz = tables["stsz"] {
        fixed = r.u32(stsz.body + 4)
        count = r.u32(stsz.body + 8)
        if fixed == 0 {
          guard count <= (stsz.end - stsz.body - 12) / 4 else { throw Trouble.unknown("stsz") }
          sizes = (0..<count).map { Int32(truncatingIfNeeded: r.u32(stsz.body + 12 + 4 * $0)) }
        } else if kind == "soun", let stsd = tables["stsd"] {
          // Old QuickTime files count plain sound in bytes and not in whole samples.
          let entry = stsd.body + 8, version = r.u16(entry + 16)
          let real = version == 0 ? r.u16(entry + 24) * r.u16(entry + 26) / 8 : version == 1 ? r.u32(entry + 44) : r.u32(entry + 64)
          if fixed == 1, real > 1 { fixed = real }
        }
      } else if let stz2 = tables["stz2"] {
        let bits = r.u8(stz2.body + 7)
        count = r.u32(stz2.body + 8)
        guard [4, 8, 16].contains(bits), count * bits / 8 <= stz2.end - stz2.body - 12 else { throw Trouble.unknown("stz2") }
        sizes = (0..<count).map { i -> Int32 in
          let at = stz2.body + 12
          return Int32(bits == 16 ? r.u16(at + 2 * i) : bits == 8 ? r.u8(at + i) : i % 2 == 0 ? r.u8(at + i / 2) >> 4 : r.u8(at + i / 2) & 15)
        }
      } else { throw Trouble.unknown("stsz") }
    }

    func dts(_ i: Int) -> Int { step > 0 ? i * step : starts[min(i, count)] }
    func length(_ i: Int) -> Int { step > 0 ? step : starts[i + 1] - starts[i] }
    func pts(_ i: Int) -> Int { dts(i) + (shifts.isEmpty ? 0 : Int(shifts[i])) }
    func size(_ i: Int) -> Int { fixed > 0 ? fixed : Int(sizes[i]) }
    private func chunk(_ i: Int) -> Int {
      var low = 0, high = firsts.count
      while high - low > 1 { let m = (low + high) / 2; if firsts[m] <= i { low = m } else { high = m } }
      return low
    }
    func place(_ i: Int) -> (at: Int, kind: Int, chunkEnd: Int) {
      let c = chunk(i)
      return (places[c] + (fixed > 0 ? (i - firsts[c]) * fixed : Int(inner[i])), kinds[c], c + 1 < firsts.count ? firsts[c + 1] : count)
    }
    func isFull(_ i: Int) -> Bool {
      guard let s = syncs else { return true }
      var low = 0, high = s.count
      while low < high { let m = (low + high) / 2; if s[m] < i { low = m + 1 } else { high = m } }
      return low < s.count && s[low] == i
    }

    /// HEVC may go on counting its pictures over a full one. Such a picture has to say that a new film begins with it when there is a cut before it,
    /// otherwise some players mix up both sides. This is the place of the bytes with its kind, the picture itself stays as it is.
    func marks(_ i: Int) -> [Int] {
      guard numbered else { return [] }
      let (at, _, _) = place(i), end = at + size(i)
      var out = [Int](), p = at
      while p + 5 < end {
        if r.u8(p + 4) >> 1 & 63 == 21 { out.append(p + 4 - at) }
        p += 4 + r.u32(p)
      }
      return out
    }

    /// The place in `seen` of the sample that is shown at this time.
    func shown(_ t: Int) -> Int {
      var low = 0, high = count
      while high - low > 1 { let m = (low + high) / 2; if pts(seen.isEmpty ? m : seen[m]) <= t { low = m } else { high = m } }
      return low
    }
    func at(_ place: Int) -> Int { seen.isEmpty ? place : seen[place] }
    /// A picture stays until the next one comes.
    func end(_ place: Int) -> Int { place + 1 < count ? max(pts(at(place)), pts(at(place + 1))) : pts(at(place)) + length(at(place)) }

    /// The full picture that everything begins with for the picture at this time.
    func root(_ sample: Int) -> Int {
      guard let s = syncs else { return sample }
      let t = pts(sample)
      return s.last { $0 <= sample && pts($0) <= t } ?? 0
    }
  }

  /// What of a track is copied, and what of that is shown.
  private final class Plan {
    let track: Track
    /// Samples from the source, without holes inside one entry.
    var runs = [(from: Int, to: Int)]()
    /// In the units of the track. `from` is a time in the new track, -1 for nothing.
    var edits = [(length: Int, from: Int)]()
    /// The time in the new track where the last run begins.
    private var base = 0
    init(_ track: Track) { self.track = track }

    /// Takes the samples `from` to `to`. Parts that need the same samples share them.
    func show(_ from: Int, _ to: Int, _ start: Int, _ length: Int) {
      if let last = runs.last, from >= last.from, from <= last.to + 1, track.marks(from).isEmpty {
        runs[runs.count - 1].to = max(last.to, to)
      } else {
        if let last = runs.last { base += track.dts(last.to + 1) - track.dts(last.from) }
        runs.append((from, to))
      }
      let place = base + start - track.dts(runs[runs.count - 1].from)
      if let last = edits.last, last.from >= 0, last.from + last.length == place { edits[edits.count - 1].length += length } else { edits.append((length, place)) }
    }
    func nothing(_ length: Int) {
      guard length > 0 else { return }
      if let last = edits.last, last.from < 0 { edits[edits.count - 1].length += length } else { edits.append((length, -1)) }
    }
    var count: Int { runs.reduce(0) { $0 + $1.to - $1.from + 1 } }
    var length: Int { runs.reduce(0) { $0 + track.dts($1.to + 1) - track.dts($1.from) } }
  }

  private let r: Reader, moov: Box, ftyp: Data, tracks: [Track], scale: Int
  let hasPicture: Bool

  init(_ url: URL) throws {
    r = Reader(data: try Data(contentsOf: url, options: .alwaysMapped))
    let top = Self.children(r, 0, r.data.count)
    guard let first = top.first, ["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot"].contains(first.type), let moov = top.first(where: { $0.type == "moov" }) else { throw Trouble.unknown("moov") }
    // Films in many small pieces, as from the internet, are repacked before.
    guard !top.contains(where: { $0.type == "moof" }), !Self.children(r, moov.body, moov.end).contains(where: { ["mvex", "cmov"].contains($0.type) }) else { throw Trouble.unknown("moof") }
    self.moov = moov
    ftyp = top.first { $0.type == "ftyp" }.map { [r] in r.bytes($0.start, $0.end) } ?? box("ftyp", Data([0x71, 0x74, 0x20, 0x20, 0, 0, 2, 0, 0x71, 0x74, 0x20, 0x20]))
    let mvhd = try Self.child(r, moov, "mvhd")
    let movie = r.u32(mvhd.body + (r.u8(mvhd.body) == 1 ? 20 : 12))
    var pictures = [Track](), sounds = [Track]()
    for trak in Self.children(r, moov.body, moov.end) where trak.type == "trak" {
      guard let mdia = try? Self.child(r, trak, "mdia"), let hdlr = try? Self.child(r, mdia, "hdlr") else { continue }
      let kind = String(decoding: r.bytes(hdlr.body + 8, hdlr.body + 12), as: UTF8.self)
      if kind == "vide", pictures.isEmpty {
        let one = try Track(r, trak, movie: movie)
        // A cover is a film with one picture.
        if one.count > 1 || !Self.children(r, moov.body, moov.end).dropFirst().contains(where: { $0.type == "trak" && $0.start != trak.start }) { pictures.append(one) }
      } else if kind == "soun" { do { sounds.append(try Track(r, trak, movie: movie)) } catch Trouble.unknown("empty") {} }
    }
    tracks = pictures + sounds
    hasPicture = !pictures.isEmpty
    guard let lead = tracks.first else { throw Trouble.unknown("tracks") }
    scale = max(lead.scale, 600)
  }

  private static func children(_ r: Reader, _ from: Int, _ to: Int) -> [Box] {
    var out = [Box](), at = from
    while at + 8 <= to {
      var size = r.u32(at), head = 8
      if size == 1 { size = r.u64(at + 8); head = 16 } else if size == 0 { size = to - at }
      guard size >= head, at + size <= to else { break }
      out.append(Box(type: String(data: r.bytes(at + 4, at + 8), encoding: .macOSRoman) ?? "", start: at, body: at + head, end: at + size))
      at += size
    }
    return out
  }
  private static func child(_ r: Reader, _ parent: Box, _ type: String) throws -> Box {
    guard let one = children(r, parent.body, parent.end).first(where: { $0.type == type }) else { throw Trouble.unknown(type) }
    return one
  }

  // MARK: Choosing

  /// The wanted parts in whole pictures. Seconds on the time line of the film and the same place in the track.
  private func pieces(_ lead: Track, _ parts: [ProScene], near: Bool) -> [(line: ProScene, from: Int, to: Int, start: Int, length: Int)] {
    var out = [(line: ProScene, from: Int, to: Int, start: Int, length: Int)]()
    let unit = Double(lead.scale)
    for part in parts {
      var at = 0
      for edit in lead.edits {
        defer { at += edit.length }
        let a = max(Int((part.a * unit).rounded()), at), b = min(Int((part.b * unit).rounded()), at + edit.length)
        guard edit.from >= 0, b > a else { continue }
        var start = edit.from + a - at, end = edit.from + b - at
        var from: Int, to: Int
        if hasPicture {
          var first = lead.shown(start), last = lead.shown(max(start, end - max(1, lead.scale / 1000)))
          // A full picture right next to it is taken instead, then nothing hidden is needed.
          if near, !lead.isFull(lead.at(first)) {
            for d in [-1, 1, -2, 2, -3, 3] where first + d >= 0 && first + d <= last && lead.isFull(lead.at(first + d)) && lead.pts(lead.at(first + d)) >= edit.from { first += d; break }
          }
          last = max(first, last)
          start = max(edit.from, lead.pts(lead.at(first)))
          end = min(edit.from + edit.length, lead.end(last))
          if end <= start { end = lead.end(last) }
          from = lead.root(lead.at(first))
          to = lead.at(last)
          for p in first...last { to = max(to, lead.at(p)) }
        } else {
          from = max(0, lead.shown(start) - (lead.rolls ? 1 : 0))
          to = lead.shown(end - 1)
        }
        let line = ProScene(a: Double(at + start - edit.from) / unit, b: Double(at + end - edit.from) / unit)
        // Two parts that meet in the same picture don't show it twice.
        if let old = out.last, line.a < old.line.b - 0.000001 {
          let cut = Int(((old.line.b - line.a) * unit).rounded())
          guard end - start > cut else { continue }
          out.append((ProScene(a: old.line.b, b: line.b), from, to, start + cut, end - start - cut))
        } else { out.append((line, from, to, start, end - start)) }
      }
    }
    return out
  }

  /// The sound to these parts, exact to the sample.
  private func follow(_ track: Track, _ lines: [ProScene]) -> Plan {
    let plan = Plan(track), unit = Double(track.scale)
    // Rounded from the beginning, so that nothing adds up.
    var sum = 0.0, used = 0
    for line in lines {
      sum += line.length
      var left = Int((sum * unit).rounded()) - used
      used += left
      var at = 0, now = Int((line.a * unit).rounded())
      for edit in track.edits where left > 0 {
        defer { at += edit.length }
        guard now < at + edit.length else { continue }
        let many = min(left, at + edit.length - now)
        if edit.from < 0 { plan.nothing(many) } else {
          let start = edit.from + now - at, whole = track.dts(track.count), good = min(many, whole - start)
          if good > 0 { plan.show(max(0, track.shown(start) - (track.rolls ? 1 : 0)), track.shown(start + good - 1), start, good) }
          plan.nothing(many - max(0, good))
        }
        now += many
        left -= many
      }
      plan.nothing(left)
    }
    return plan
  }

  // MARK: Writing

  /// The new file lies next to `temp` and has the right ending. `goes` hears the progress and says false to stop.
  /// `near`: a few pictures more or less don't matter if nothing has to be hidden then.
  func cut(_ parts: [ProScene], near: Bool, _ temp: URL, _ goes: (Double) -> Bool) throws -> URL {
    let lead = tracks[0], pieces = self.pieces(lead, parts, near: near)
    guard !pieces.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    let first = Plan(lead)
    for p in pieces { first.show(p.from, p.to, p.start, p.length) }
    let plans = [first] + tracks.dropFirst().map { follow($0, pieces.map { $0.line }) }.filter { !$0.runs.isEmpty }

    // Pictures and sounds lie next to each other, about half a second at a time.
    var chunks = [(plan: Int, time: Double, from: Int, to: Int, place: Int, kind: Int, size: Int, marks: [Int])]()
    for (n, plan) in plans.enumerated() {
      let t = plan.track, some = max(1, t.scale / 2)
      var base = 0
      for (number, run) in plan.runs.enumerated() {
        var i = run.from
        while i <= run.to {
          let (at, kind, limit) = t.place(i)
          var j = i, size = 0
          if t.fixed > 0 {
            j = min(run.to + 1, limit, i + max(1, some / max(1, t.step)))
            size = (j - i) * t.fixed
          } else { while j <= run.to, j < limit, j == i || t.dts(j) - t.dts(i) < some { size += t.size(j); j += 1 } }
          guard at >= 0, at + size <= r.data.count else { throw CocoaError(.fileReadCorruptFile) }
          chunks.append((n, Double(base + t.dts(i) - t.dts(run.from)) / Double(t.scale), i, j - 1, at, kind, size, number > 0 && i == run.from ? t.marks(i) : []))
          i = j
        }
        base += t.dts(run.to + 1) - t.dts(run.from)
      }
    }
    chunks.sort { ($0.time, $0.plan, $0.from) < ($1.time, $1.plan, $1.from) }
    let payload = chunks.reduce(0) { $0 + $1.size }, wide = payload > 0xF000_0000
    let head = moovBox(plans, chunks.map { ($0.plan, $0.from, $0.to, $0.kind) }, [Int](repeating: 0, count: chunks.count), wide)
    var at = ftyp.count + head.count + 16, places = [Int]()
    for c in chunks { places.append(at); at += c.size }

    let brand = String(decoding: ftyp.dropFirst(8).prefix(4), as: UTF8.self)
    let file = temp.appendingPathExtension(brand == "qt  " ? "mov" : hasPicture ? "mp4" : "m4a")
    try? FileManager.default.removeItem(at: file)
    guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    do {
      let out = try FileHandle(forWritingTo: file)
      defer { try? out.close() }
      var front = ftyp
      front.append(moovBox(plans, chunks.map { ($0.plan, $0.from, $0.to, $0.kind) }, places, wide))
      front.add32(1)
      front.append("mdat".data(using: .ascii)!)
      front.add64(payload + 16)
      try out.write(contentsOf: front)
      var done = 0, pile = Data()
      for c in chunks {
        let old = pile.count
        pile.append(r.bytes(c.place, c.place + c.size))
        for m in c.marks { pile[old + m] = pile[old + m] & 0x81 | 16 << 1 }
        done += c.size
        if pile.count > 4 << 20 {
          guard goes(Double(done) / Double(max(1, payload))) else { throw CocoaError(.userCancelled) }
          try out.write(contentsOf: pile)
          pile.removeAll(keepingCapacity: true)
        }
      }
      try out.write(contentsOf: pile)
      _ = goes(1)
      return file
    } catch {
      try? FileManager.default.removeItem(at: file)
      throw error
    }
  }

  private func moovBox(_ plans: [Plan], _ chunks: [(plan: Int, from: Int, to: Int, kind: Int)], _ places: [Int], _ wide: Bool) -> Data {
    func movie(_ plan: Plan) -> [Int] {
      // Rounded from the beginning again.
      var sum = 0, used = 0
      return plan.edits.map { sum += $0.length; let v = Int((Double(sum) * Double(scale) / Double(plan.track.scale)).rounded()) - used; used += v; return v }
    }
    let whole = plans.map { movie($0).reduce(0, +) }.max() ?? 0
    var body = Data()
    for one in Self.children(r, moov.body, moov.end) {
      switch one.type {
      case "mvhd":
        var d = r.bytes(one.start, one.end)
        let base = one.body - one.start
        if r.u8(one.body) == 1 { d.put32(scale, at: base + 20); d.put64(whole, at: base + 24) } else { d.put32(scale, at: base + 12); d.put32(whole, at: base + 16) }
        body.append(d)
      case "trak":
        guard let n = plans.firstIndex(where: { $0.track.box.start == one.start }) else { continue }
        body.append(trakBox(plans[n], movie(plans[n]), zip(chunks, places).filter { $0.0.plan == n }.map { ($0.0.from, $0.0.to, $0.0.kind, $0.1) }, wide))
      case "udta":
        // Chapters have other times now.
        let rest = Self.children(r, one.body, one.end).filter { $0.type != "chpl" }
        body.append(box("udta", rest.reduce(into: Data()) { $0.append(r.bytes($1.start, $1.end)) }))
      case "meta": body.append(r.bytes(one.start, one.end))
      default: continue
      }
    }
    return box("moov", body)
  }

  private func trakBox(_ plan: Plan, _ lengths: [Int], _ chunks: [(from: Int, to: Int, kind: Int, place: Int)], _ wide: Bool) -> Data {
    let t = plan.track
    var body = Data()
    for one in Self.children(r, t.box.body, t.box.end) {
      switch one.type {
      case "tkhd":
        var d = r.bytes(one.start, one.end)
        let base = one.body - one.start, total = lengths.reduce(0, +)
        if r.u8(one.body) == 1 { d.put64(total, at: base + 28) } else { d.put32(total, at: base + 20) }
        body.append(d)
        var list = Data()
        list.add32(0)
        list.add32(plan.edits.count)
        for (edit, length) in zip(plan.edits, lengths) { list.add32(length); list.add32(edit.from); list.add16(1); list.add16(0) }
        body.append(box("edts", box("elst", list)))
      case "edts", "tref": continue
      case "mdia":
        var inside = Data()
        for part in t.media {
          switch part.type {
          case "mdhd":
            var d = r.bytes(part.start, part.end)
            let base = part.body - part.start
            if r.u8(part.body) == 1 { d.put64(plan.length, at: base + 24) } else { d.put32(plan.length, at: base + 16) }
            inside.append(d)
          case "minf":
            var info = Data()
            for x in Self.children(r, part.body, part.end) { info.append(x.type == "stbl" ? tableBox(plan, x, chunks, wide) : r.bytes(x.start, x.end)) }
            inside.append(box("minf", info))
          default: inside.append(r.bytes(part.start, part.end))
          }
        }
        body.append(box("mdia", inside))
      default: body.append(r.bytes(one.start, one.end))
      }
    }
    return box("trak", body)
  }

  private func tableBox(_ plan: Plan, _ stbl: Box, _ chunks: [(from: Int, to: Int, kind: Int, place: Int)], _ wide: Bool) -> Data {
    let t = plan.track
    /// Equal values behind each other become one line.
    func lines(_ value: (Int) -> Int) -> [(Int, Int)] {
      var out = [(Int, Int)]()
      for run in plan.runs {
        for i in run.from...run.to { let v = value(i); if out.last?.1 == v { out[out.count - 1].0 += 1 } else { out.append((1, v)) } }
      }
      return out
    }
    func list(_ type: String, _ version: Int, _ rows: [(Int, Int)]) -> Data {
      var d = Data()
      d.add32(version << 24)
      d.add32(rows.count)
      for row in rows { d.add32(row.0); d.add32(row.1) }
      return box(type, d)
    }
    var body = t.heads
    body.append(list("stts", 0, t.step > 0 ? [(plan.count, t.step)] : lines { t.length($0) }))
    if !t.shifts.isEmpty { body.append(list("ctts", t.tables["ctts"].map { r.u8($0.body) } ?? 0, lines { Int(t.shifts[$0]) })) }
    if t.syncs != nil {
      var full = [Int](), n = 1
      for run in plan.runs { for i in run.from...run.to { if t.isFull(i) { full.append(n) }; n += 1 } }
      var d = Data()
      d.add32(0)
      d.add32(full.count)
      for i in full { d.add32(i) }
      body.append(box("stss", d))
    }
    var where_ = Data(), rows = [(Int, Int, Int)]()
    where_.add32(0)
    where_.add32(chunks.count)
    for (n, c) in chunks.enumerated() {
      if wide { where_.add64(c.place) } else { where_.add32(c.place) }
      let many = c.to - c.from + 1
      if rows.last.map({ $0.1 == many && $0.2 == c.kind }) != true { rows.append((n + 1, many, c.kind)) }
    }
    var stsc = Data()
    stsc.add32(0)
    stsc.add32(rows.count)
    for row in rows { stsc.add32(row.0); stsc.add32(row.1); stsc.add32(row.2) }
    body.append(box("stsc", stsc))
    var stsz = Data()
    stsz.add32(0)
    stsz.add32(t.fixed)
    stsz.add32(plan.count)
    if t.fixed == 0 { for run in plan.runs { for i in run.from...run.to { stsz.add32(t.size(i)) } } }
    body.append(box("stsz", stsz))
    body.append(box(wide ? "co64" : "stco", where_))
    // Compressed sound needs the piece before it, that stays written down if it was.
    let groups = Self.children(r, stbl.body, stbl.end)
    if let roll = groups.first(where: { $0.type == "sgpd" && String(decoding: r.bytes($0.body + 4, $0.body + 8), as: UTF8.self) == "roll" }), t.kind == "soun" {
      body.append(r.bytes(roll.start, roll.end))
      var d = Data()
      d.add32(0)
      d.append("roll".data(using: .ascii)!)
      d.add32(1)
      d.add32(plan.count)
      d.add32(1)
      body.append(box("sbgp", d))
    }
    return box("stbl", body)
  }
}
