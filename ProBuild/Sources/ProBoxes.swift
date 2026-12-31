//
//  ProBoxes.swift
//  IINA Pro
//
//  Cuts MP4 and MOV files. The pictures and sounds are copied byte by byte, only the lists that say where they are get written anew.
//  In a recording of the screen one picture can stay for minutes. Such a picture is cut in the middle, only its time changes.
//  A picture can only be read with all the pictures since the last full one. Those are copied too, and the list of edits says that they are not shown.
//

import Foundation

/// From a to b, in seconds.
struct ProScene: Equatable {
  var a: Double, b: Double
  var length: Double { b - a }
}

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
    /// A picture that stays longer than this is cut in the middle, all others stay whole.
    var long: Int { max(1, scale / 10) }
    /// (length, beginning in the track or -1 for nothing), in the units of the track.
    private(set) var edits = [(length: Int, from: Int)]()
    private(set) var rolls = false
    private(set) var format = ""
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
      format = String(data: r.bytes(stsd.body + 12, stsd.body + 16), encoding: .macOSRoman) ?? ""
      rolls = format == "mp4a"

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

    /// How long it is on the time line of the film.
    var total: Int { edits.reduce(0) { $0 + $1.length } }

    /// Until when the last picture stays. The lists only know when pictures are read, which says nothing about the last one if they are read in another order.
    private lazy var finish: Int = max(pts(at(count - 1)) + length(at(count - 1)), edits.last.map { $0.from < 0 ? 0 : $0.from + $0.length } ?? 0)

    /// The sound goes on after the last change of the picture: that one stays until the end.
    func hold(_ more: Int) {
      guard more > 0, let last = edits.last, last.from >= 0, last.from + last.length > pts(at(count - 1)) else { return }
      edits[edits.count - 1].length += more
      finish = max(finish, last.from + last.length + more)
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
    func end(_ place: Int) -> Int { place + 1 < count ? max(pts(at(place)), pts(at(place + 1))) : finish }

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
    /// What is shown of every run, in the times of the source.
    private var shows = [(run: Int, start: Int, end: Int)]()
    /// New times for every sample, only if pictures stay long.
    private(set) var times: (steps: [Int], shifts: [Int])?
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
      shows.append((runs.count - 1, start, start + length))
      let place = base + start - track.dts(runs[runs.count - 1].from)
      if let last = edits.last, last.from >= 0, last.from + last.length == place { edits[edits.count - 1].length += length } else { edits.append((length, place)) }
    }
    func nothing(_ length: Int) {
      guard length > 0 else { return }
      if let last = edits.last, last.from < 0 { edits[edits.count - 1].length += length } else { edits.append((length, -1)) }
    }
    var count: Int { runs.reduce(0) { $0 + $1.to - $1.from + 1 } }
    var length: Int { times?.steps.reduce(0, +) ?? runs.reduce(0) { $0 + track.dts($1.to + 1) - track.dts($1.from) } }

    /// For pictures that stay long. Whatever is not shown gets short, and a picture that was already there when a part begins starts with that part.
    /// So a player that doesn't care about the list of edits shows nearly the same. Films with an even pace never come here.
    func settle() {
      // `ahead`: how long before its time a picture is read, if they lie in another order. The same for every part, other players count on that.
      let t = track, brief = max(1, t.scale / 3000), ahead = t.shifts.isEmpty ? 0 : max(20, t.scale / 30)
      guard t.kind == "vide", runs.enumerated().contains(where: { n, r in
        let stamps = (r.from...r.to).map { t.pts($0) }.sorted(), end = shows.filter { $0.run == n }.map { $0.end }.max() ?? 0
        return zip(stamps, stamps.dropFirst() + [max(end, stamps[stamps.count - 1])]).contains { $1 - $0 > t.long }
      }) else { return }
      var seen = [Int](), read = [Int](), list = [(length: Int, from: Int)](), base = 0
      for (n, run) in runs.enumerated() {
        let order = (run.from...run.to).sorted { (t.pts($0), $0) < (t.pts($1), $1) }, stamps = order.map { t.pts($0) }
        // Parts of the same run, those that touch are one.
        var zones = [(start: Int, end: Int)]()
        for s in shows where s.run == n { if let z = zones.last, s.start <= z.end { zones[zones.count - 1].end = max(z.end, s.end) } else { zones.append((s.start, s.end)) } }
        // The picture that is there when a part begins, and until when the last one stays.
        func there(_ time: Int) -> Int { max(0, (stamps.firstIndex { $0 > time } ?? stamps.count) - 1) }
        let final = max(zones.last?.end ?? 0, (stamps.last ?? 0) + min(t.length(order[order.count - 1]), brief))
        let marks = Array(Set(stamps + zones.flatMap { [$0.start, $0.end] } + [final])).sorted()
        var new = [Int: Int](), at = base
        for (k, m) in marks.enumerated() {
          new[m] = at
          guard k + 1 < marks.count else { break }
          let gap = marks[k + 1] - m
          if zones.contains(where: { $0.start <= m && m < $0.end }) { at += gap } else if let z = zones.lastIndex(where: { $0.end <= m }), there(m) == there(zones[z].end - 1), z + 1 < zones.count, there(zones[z + 1].start) == there(m) {
            // The same picture on both sides of what is left out.
          } else { at += min(gap, brief) }
        }
        var places = [Int: Int]()
        for (k, i) in order.enumerated() { places[i] = new[stamps[k]] }
        for (z, zone) in zones.enumerated() {
          let k = there(zone.start)
          if stamps[k] < zone.start, z == 0 || there(zones[z - 1].end - 1) != k { places[order[k]] = new[zone.start] }
          let start = new[zone.start] ?? base, length = zone.end - zone.start
          if let last = list.last, last.from + last.length == start { list[list.count - 1].length += length } else { list.append((length, start)) }
        }
        for i in run.from...run.to { seen.append(places[i] ?? base); read.append(max(1, min(t.length(i), t.scale / 30))) }
        base = at
      }
      // Every picture is read before it is seen, as late as possible and one after the other.
      var pins = [Int: Int]()
      if ahead > 0 { for one in list { if let i = seen.firstIndex(where: { $0 >= one.from && $0 < one.from + one.length }) { pins[i] = one.from - ahead } } }
      var floor = [Int](repeating: Int.min, count: seen.count), low = Int.min
      for i in seen.indices { low = pins[i] ?? (low == Int.min ? low : low + 1); floor[i] = low }
      for i in read.indices.reversed() {
        let next = i + 1 < read.count ? read[i + 1] : base
        read[i] = pins[i] ?? (ahead == 0 ? min(seen[i], next - 1) : max(min(seen[i], next - read[i]), min(floor[i], next - 1)))
      }
      // Too many pictures for the little time before a part: then they are only read as late as possible.
      if read.indices.contains(where: { $0 > 0 && read[$0] <= read[$0 - 1] || read[$0] > seen[$0] }) {
        for i in read.indices.reversed() { read[i] = min(seen[i], (i + 1 < read.count ? read[i + 1] : base) - 1) }
      }
      let zero = read.first ?? 0
      edits = list.map { ($0.length, $0.from - zero) }
      times = (read.indices.map { ($0 + 1 < read.count ? read[$0 + 1] : base) - read[$0] }, read.indices.map { seen[$0] - read[$0] })
    }  }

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
        // A cover is a film with one photo. One picture of a real film is a recording in which nothing moved.
        if one.count > 1 || !["jpeg", "png ", "mjpa", "mjpb", "tiff", "gif ", "BMP "].contains(one.format) || !Self.children(r, moov.body, moov.end).dropFirst().contains(where: { $0.type == "trak" && $0.start != trak.start }) { pictures.append(one) }
      } else if kind == "soun" { do { sounds.append(try Track(r, trak, movie: movie)) } catch Trouble.unknown("empty") {} }
    }
    tracks = pictures + sounds
    hasPicture = !pictures.isEmpty
    guard let lead = tracks.first else { throw Trouble.unknown("tracks") }
    let sound = sounds.map { Double($0.total) / Double($0.scale) }.max() ?? 0, more = Int(((sound - Double(lead.total) / Double(lead.scale)) * Double(lead.scale)).rounded())
    if hasPicture, more > lead.long { lead.hold(more) }
    scale = max(lead.scale, 600)
  }

  /// What a player shows of the picture and of every sound, in seconds.
  var lengths: [Double] { tracks.map { t in t.edits.reduce(0) { $0 + Double($1.length) } / Double(t.scale) } }
  /// Everything the lists speak of is really in the file.
  var isWhole: Bool { tracks.allSatisfy { t in (0..<t.count).allSatisfy { let at = t.place($0).at; return at > 0 && at + t.size($0) <= r.data.count } } }

  /// How many pictures are seen between two moments of the film.
  func pictures(_ a: Double, _ b: Double) -> Int {
    guard hasPicture, let t = tracks.first else { return 0 }
    var at = 0, out = 0
    for edit in t.edits {
      defer { at += edit.length }
      let from = edit.from + max(0, Int(a * Double(t.scale)) - at), to = edit.from + min(edit.length, Int(b * Double(t.scale)) - at)
      if edit.from >= 0, to > from { out += (0..<t.count).reduce(0) { $0 + (t.pts($1) >= from && t.pts($1) < to ? 1 : 0) } }
    }
    return out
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
            for d in [-1, 1, -2, 2, -3, 3] where first + d >= 0 && first + d <= last && abs(lead.pts(lead.at(first + d)) - start) <= lead.long && lead.isFull(lead.at(first + d)) && lead.pts(lead.at(first + d)) >= edit.from { first += d; break }
          }
          last = max(first, last)
          // Whole pictures, except for one that stays long.
          let a = lead.pts(lead.at(first)), b = lead.end(last)
          if lead.end(first) - a <= lead.long || start < a { start = max(edit.from, a) }
          if b - lead.pts(lead.at(last)) <= lead.long { end = min(edit.from + edit.length, b) }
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
    first.settle()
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
    if let times = plan.times {
      func rows(_ values: [Int]) -> [(Int, Int)] { values.reduce(into: []) { if $0.last?.1 == $1 { $0[$0.count - 1].0 += 1 } else { $0.append((1, $1)) } } }
      body.append(list("stts", 0, rows(times.steps)))
      if times.shifts.contains(where: { $0 != 0 }) { body.append(list("ctts", 0, rows(times.shifts))) }
    } else { body.append(list("stts", 0, t.step > 0 ? [(plan.count, t.step)] : lines { t.length($0) })) }
    if plan.times == nil, !t.shifts.isEmpty { body.append(list("ctts", t.tables["ctts"].map { r.u8($0.body) } ?? 0, lines { Int(t.shifts[$0]) })) }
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

// MARK: - Several films as one

extension ProBoxes {
  /// Everything of one kind, one film after another.
  private final class Lane {
    let first: Track, home: Reader, scale: Int
    var entries = [Data](), steps = [(Int, Int)](), shifts = [(Int, Int)](), sizes = [Int32](), fixed: Int, count = 0, full = [Int](), partly = false
    var edits = [(length: Int, from: Int)](), base = 0, latest = 0.0
    init(_ track: Track, _ home: Reader, _ scale: Int, fixed: Int) { (first, self.home, self.scale, self.fixed) = (track, home, scale, fixed) }

    func step(_ many: Int, _ v: Int) { if steps.last?.1 == v { steps[steps.count - 1].0 += many } else { steps.append((many, v)) } }
    func shift(_ many: Int, _ v: Int) { if shifts.last?.1 == v { shifts[shifts.count - 1].0 += many } else { shifts.append((many, v)) } }
    func show(_ length: Int, _ from: Int) {
      guard length > 0 else { return }
      if let last = edits.last, last.from < 0 ? from < 0 : last.from + last.length == from { edits[edits.count - 1].length += length } else { edits.append((length, from)) }
    }
  }

  private struct Bit { let lane: Int, time: Double, home: Reader, place: Int, size: Int, many: Int, kind: Int, marks: [Int] }

  private static func entries(_ t: Track) -> [(type: String, data: Data)] {
    let r = Reader(data: t.heads)
    return children(r, 16, t.heads.count).map { ($0.type, r.bytes($0.start, $0.end)) }
  }

  /// Everything about a picture that must not change inside a film.
  private static func look(_ t: Track, _ r: Reader) -> [Data]? {
    var out = [Data]()
    guard let tkhd = children(r, t.box.body, t.box.end).first(where: { $0.type == "tkhd" }) else { return nil }
    // Turned or not, and how large it is shown.
    out.append(r.bytes(tkhd.end - 44, tkhd.end))
    var kinds = Set<Data>()
    for (type, data) in entries(t) {
      let e = Reader(data: data)
      var one = Data((type == "hev1" ? "hvc1" : type).utf8)
      one.append(e.bytes(32, 36))
      for part in children(e, 86, data.count) {
        switch part.type {
        case "avcC": one.append(e.bytes(part.body + 1, part.body + 2))
        case "hvcC": one.append(e.bytes(part.body + 1, part.body + 2)); one.append(e.bytes(part.body + 16, part.body + 19))
        case "colr", "pasp", "clap", "dvcC", "dvvC", "mdcv", "clli": one.append(e.bytes(part.start, part.end))
        default: break
        }
      }
      kinds.insert(one)
    }
    guard kinds.count == 1, let one = kinds.first, ["avc1", "avc3", "hvc1", "hev1"].contains(String(decoding: one.prefix(4), as: UTF8.self)) else { return nil }
    out.append(one)
    return out
  }

  /// Whether the pictures of all these films can follow each other in one film as they are.
  static func fit(_ films: [ProBoxes]) -> Bool {
    let looks = films.map { $0.hasPicture ? look($0.tracks[0], $0.r) : nil }
    guard let first = looks.first, let one = first else { return false }
    return looks.allSatisfy { $0 == one }
  }

  private var sounds: [Track] { Array(tracks.dropFirst(hasPicture ? 1 : 0)) }

  private static func alike(_ sounds: [Track]) -> Bool {
    let looks = sounds.map { t -> Set<Data> in
      Set(entries(t).map { type, data in
        let e = Reader(data: data)
        var one = Data(type.utf8)
        // Version, channels, bits and rate. For everything but AAC all the rest as well.
        one.append(e.bytes(16, 36))
        if type != "mp4a" { one.append(e.bytes(36, data.count)) }
        return one
      })
    }
    guard let first = sounds.first else { return true }
    return looks.allSatisfy { $0.count == 1 && $0 == looks[0] } && sounds.allSatisfy { $0.scale == first.scale && $0.fixed == first.fixed }
  }

  /// Whether all sounds can be copied. Films without any are no problem, it is silent there.
  static func soundsFit(_ films: [ProBoxes]) -> Bool { alike(films.compactMap { $0.sounds.first }) }

  /// How long a film is with everything that is seen and heard.
  var whole: Double { lengths.max() ?? 0 }

  /// `films`: the pictures. `heard`: where the sound comes from, with the time each of them gets. Nothing is encoded.
  static func join(_ films: [ProBoxes], heard: [(film: ProBoxes, time: Double)]? = nil, _ temp: URL, _ goes: (Double) -> Bool) throws -> URL {
    guard let lead = films.first, lead.hasPicture else { throw Trouble.unknown("tracks") }
    let long = films.reduce(0) { $0 + $1.whole }
    // One scale for all, exact if there is one.
    func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
    let common = films.reduce(1) { $0 > 1_000_000 ? $0 : $0 / gcd($0, $1.tracks[0].scale) * $1.tracks[0].scale }
    let exact = common < 600 ? common * ((599 + common) / common) : common
    guard let scale = [exact, 240_000, 120_000, 60_000, 30_000, 12_000].first(where: { $0 <= 1_000_000 && Double($0) * (long + 10) < 2_000_000_000 }) else { throw Trouble.unknown("length") }

    var bits = [Bit](), times = [Double]()
    /// Adds the samples of a track to a lane.
    func add(_ t: Track, _ home: Reader, _ lane: Lane, _ number: Int, _ start: Double, _ later: Bool) throws {
      let own = entries(t).map { one -> Int in
        if let old = lane.entries.firstIndex(of: one.data) { return old + 1 }
        lane.entries.append(one.data)
        return lane.entries.count
      }
      let some = max(1, t.scale / 2)
      var i = 0
      while i < t.count {
        let (at, kind, limit) = t.place(i)
        var j = i, size = 0
        if t.fixed > 0 {
          j = min(t.count, limit, i + max(1, some / max(1, t.step)))
          size = (j - i) * t.fixed
        } else { while j < t.count, j < limit, j == i || t.dts(j) - t.dts(i) < some { size += t.size(j); j += 1 } }
        guard at > 0, at + size <= home.data.count, own.indices.contains(kind - 1) else { throw CocoaError(.fileReadCorruptFile) }
        // Hidden pictures make a film longer than it is seen. The order of the samples has to stay.
        lane.latest = max(lane.latest, start + Double(t.dts(i)) / Double(t.scale))
        bits.append(Bit(lane: number, time: lane.latest, home: home, place: at, size: size, many: j - i, kind: own[kind - 1], marks: later && i == 0 ? t.marks(0) : []))
        i = j
      }
      if lane.fixed == 0 { for i in 0..<t.count { lane.sizes.append(Int32(truncatingIfNeeded: t.size(i))) } }
      if let s = t.syncs { lane.partly = true; lane.full += s.map { $0 + lane.count + 1 } } else { lane.full += t.kind == "vide" ? (1...t.count).map { $0 + lane.count } : [] }
      lane.count += t.count
    }

    // The pictures.
    let film = Lane(lead.tracks[0], lead.r, scale, fixed: 0)
    var at = 0
    for (n, one) in films.enumerated() {
      let t = one.tracks[0]
      func own(_ v: Int) -> Int { t.scale == scale ? v : Int((Double(v) * Double(scale) / Double(t.scale)).rounded()) }
      let start = Double(at) / Double(scale)
      try add(t, one.r, film, 0, start, n > 0)
      var end = own(t.dts(t.count)), latest = 0
      for i in 0..<t.count { latest = max(latest, t.pts(i)); end = max(end, own(t.pts(i) + t.length(i))) }
      // What it shows, up to the end of its sound. The last picture waits for that.
      var sum = 0, used = 0, list = [(length: Int, from: Int)]()
      for edit in t.edits { sum += edit.length; let v = own(sum) - used; used += v; list.append((v, edit.from < 0 ? -1 : own(edit.from))) }
      let slot = Int((one.whole * Double(scale)).rounded()), rest = heard == nil ? slot - used : 0
      if rest > scale / 2000 {
        if let last = list.last, last.from >= 0, last.from + last.length > own(latest) { list[list.count - 1].length += rest } else { list.append((rest, -1)) }
      }
      for edit in list { film.show(edit.length, edit.from < 0 ? -1 : film.base + edit.from) }
      if let last = list.last, last.from >= 0, last.from + last.length > own(latest) { end = max(end, last.from + last.length) }
      for i in 0..<t.count {
        let now = own(t.dts(i)), next = i + 1 < t.count ? own(t.dts(i + 1)) : end
        film.step(1, max(0, next - now))
        film.shift(1, own(t.pts(i)) - now)
      }
      film.base += end
      times.append(start)
      at += list.reduce(0) { $0 + $1.length }
    }

    // The sounds. All languages if every film has the same, otherwise only the first.
    var lanes = [film]
    let source: [(film: ProBoxes, begin: Double, end: Double)]
    if let heard = heard {
      var sum = 0.0
      source = heard.map { one in sum += one.time; return (one.film, sum - one.time, sum) }
    } else { source = films.indices.map { (films[$0], times[$0], $0 + 1 < times.count ? times[$0 + 1] : Double(at) / Double(scale)) } }
    for k in 0..<(source.map { $0.film.sounds.count }.max() ?? 0) {
      let all = source.compactMap { $0.film.sounds.indices.contains(k) ? $0.film.sounds[k] : nil }
      guard alike(all), k == 0 || all.count == source.count else { if k == 0 { throw Trouble.unknown("sound") }; continue }
      guard let head = source.first(where: { $0.film.sounds.indices.contains(k) })?.film else { continue }
      let t0 = head.sounds[k], lane = Lane(t0, head.r, t0.scale, fixed: t0.fixed)
      var used = 0
      for part in source {
        // Rounded from the beginning, so that nothing adds up.
        var left = Int((part.end * Double(lane.scale)).rounded()) - used
        used += left
        if part.film.sounds.indices.contains(k) {
          let t = part.film.sounds[k]
          try add(t, part.film.r, lane, lanes.count, part.begin, false)
          for edit in t.edits where left > 0 {
            let many = min(left, edit.length), good = edit.from < 0 ? 0 : max(0, min(many, t.dts(t.count) - edit.from))
            if good > 0 { lane.show(good, lane.base + edit.from) }
            lane.show(many - good, -1)
            left -= many
          }
          // The last piece of a compressed sound is often noted shorter than it is. In the middle of a film it has to be whole.
          let last = t.step > 0 || t.count < 2 ? t.length(t.count - 1) : max(t.length(t.count - 1), t.length(t.count - 2))
          if t.step > 0 { lane.step(t.count, t.step) } else { for i in 0..<t.count { lane.step(1, i + 1 < t.count ? t.length(i) : last) } }
          if !t.shifts.isEmpty { throw Trouble.unknown("ctts") }
          lane.base += t.dts(t.count - 1) + last
        }
        lane.show(left, -1)
      }
      lanes.append(lane)
    }
    bits = bits.enumerated().sorted { ($0.element.time, $0.element.lane, $0.offset) < ($1.element.time, $1.element.lane, $1.offset) }.map { $0.element }

    // Plain sound only lives in MOV.
    let plain = lanes.dropFirst().contains { !["mp4a", "ac-3", "ec-3", "alac"].contains($0.first.format) }, mov = plain || String(decoding: lead.ftyp.dropFirst(8).prefix(4), as: UTF8.self) == "qt  "
    let ftyp = mov ? box("ftyp", Data([0x71, 0x74, 0x20, 0x20, 0, 0, 2, 0, 0x71, 0x74, 0x20, 0x20])) : lead.ftyp
    let payload = bits.reduce(0) { $0 + $1.size }, wide = payload > 0xF000_0000
    func head(_ places: [Int]) -> Data { joined(lead, lanes, bits, places, scale, wide) }
    var place = ftyp.count + head([Int](repeating: 0, count: bits.count)).count + 16, places = [Int]()
    for b in bits { places.append(place); place += b.size }
    let file = temp.appendingPathExtension(mov ? "mov" : "mp4")
    try? FileManager.default.removeItem(at: file)
    guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    do {
      let out = try FileHandle(forWritingTo: file)
      defer { try? out.close() }
      var front = ftyp
      front.append(head(places))
      front.add32(1)
      front.append("mdat".data(using: .ascii)!)
      front.add64(payload + 16)
      try out.write(contentsOf: front)
      var done = 0, pile = Data()
      for b in bits {
        let old = pile.count
        pile.append(b.home.bytes(b.place, b.place + b.size))
        for m in b.marks { pile[old + m] = pile[old + m] & 0x81 | 16 << 1 }
        done += b.size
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

  private static func joined(_ lead: ProBoxes, _ lanes: [Lane], _ bits: [Bit], _ places: [Int], _ scale: Int, _ wide: Bool) -> Data {
    func movie(_ lane: Lane) -> [Int] {
      var sum = 0, used = 0
      return lane.edits.map { sum += $0.length; let v = Int((Double(sum) * Double(scale) / Double(lane.scale)).rounded()) - used; used += v; return v }
    }
    let lengths = lanes.map(movie), r = lead.r
    var body = Data()
    if let one = children(r, lead.moov.body, lead.moov.end).first(where: { $0.type == "mvhd" }) {
      var d = r.bytes(one.start, one.end)
      let base = one.body - one.start, whole = lengths.map { $0.reduce(0, +) }.max() ?? 0
      if r.u8(one.body) == 1 { d.put32(scale, at: base + 20); d.put64(whole, at: base + 24) } else { d.put32(scale, at: base + 12); d.put32(whole, at: base + 16) }
      d.put32(lanes.count + 1, at: d.count - 4)
      body.append(d)
    }
    for (n, lane) in lanes.enumerated() {
      let r = lane.home, t = lane.first
      var trak = Data()
      for one in children(r, t.box.body, t.box.end) {
        switch one.type {
        case "tkhd":
          var d = r.bytes(one.start, one.end)
          let base = one.body - one.start, total = lengths[n].reduce(0, +)
          if r.u8(one.body) == 1 { d.put32(n + 1, at: base + 20); d.put64(total, at: base + 28) } else { d.put32(n + 1, at: base + 12); d.put32(total, at: base + 20) }
          trak.append(d)
          var list = Data()
          list.add32(0)
          list.add32(lane.edits.count)
          for (edit, length) in zip(lane.edits, lengths[n]) { list.add32(length); list.add32(edit.from); list.add16(1); list.add16(0) }
          trak.append(box("edts", box("elst", list)))
        case "mdia":
          var inside = Data()
          for part in t.media {
            switch part.type {
            case "mdhd":
              var d = r.bytes(part.start, part.end)
              let base = part.body - part.start
              if r.u8(part.body) == 1 { d.put32(lane.scale, at: base + 20); d.put64(lane.base, at: base + 24) } else { d.put32(lane.scale, at: base + 12); d.put32(lane.base, at: base + 16) }
              inside.append(d)
            case "minf":
              var info = Data()
              for x in children(r, part.body, part.end) { info.append(x.type == "stbl" ? table(lane, x, zip(bits, places).filter { $0.0.lane == n }.map { ($0.0.many, $0.0.kind, $0.1) }, wide) : r.bytes(x.start, x.end)) }
              inside.append(box("minf", info))
            case "hdlr": inside.append(r.bytes(part.start, part.end))
            default: continue
            }
          }
          trak.append(box("mdia", inside))
        case "tapt": trak.append(r.bytes(one.start, one.end))
        default: continue
        }
      }
      body.append(box("trak", trak))
    }
    return box("moov", body)
  }

  private static func table(_ lane: Lane, _ stbl: Box, _ chunks: [(many: Int, kind: Int, place: Int)], _ wide: Bool) -> Data {
    func list(_ type: String, _ version: Int, _ rows: [[Int]]) -> Data {
      var d = Data()
      d.add32(version << 24)
      d.add32(rows.count)
      for row in rows { for v in row { d.add32(v) } }
      return box(type, d)
    }
    var heads = Data()
    heads.add32(0)
    heads.add32(lane.entries.count)
    for one in lane.entries { heads.append(one) }
    var body = box("stsd", heads)
    body.append(list("stts", 0, lane.steps.map { [$0.0, $0.1] }))
    if lane.shifts.contains(where: { $0.1 != 0 }) { body.append(list("ctts", lane.shifts.contains { $0.1 < 0 } ? 1 : 0, lane.shifts.map { [$0.0, $0.1] })) }
    if lane.partly { body.append(list("stss", 0, lane.full.map { [$0] })) }
    var rows = [[Int]](), spots = Data()
    spots.add32(0)
    spots.add32(chunks.count)
    for (n, c) in chunks.enumerated() {
      if wide { spots.add64(c.place) } else { spots.add32(c.place) }
      if rows.last.map({ $0[1] == c.many && $0[2] == c.kind }) != true { rows.append([n + 1, c.many, c.kind]) }
    }
    body.append(list("stsc", 0, rows))
    var sizes = Data()
    sizes.add32(0)
    sizes.add32(lane.fixed)
    sizes.add32(lane.count)
    if lane.fixed == 0 { for v in lane.sizes { sizes.add32(Int(v)) } }
    body.append(box("stsz", sizes))
    body.append(box(wide ? "co64" : "stco", spots))
    let r = lane.home
    if lane.first.kind == "soun", let roll = children(r, stbl.body, stbl.end).first(where: { $0.type == "sgpd" && String(decoding: r.bytes($0.body + 4, $0.body + 8), as: UTF8.self) == "roll" }) {
      body.append(r.bytes(roll.start, roll.end))
      var d = Data()
      d.add32(0)
      d.append("roll".data(using: .ascii)!)
      for v in [1, lane.count, 1] { d.add32(v) }
      body.append(box("sbgp", d))
    }
    return box("stbl", body)
  }
}
