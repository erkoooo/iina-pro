//
//  ProIntro.swift
//  IINA Pro
//
//  Where the intro of a film ends: black, a logo or a card with writing at the very beginning, or an opening that several films have in common.
//  When it is not sure, there is none.
//

import Foundation

/// The beginning of a film as small pictures.
final class ProPrelude {
  /// The size in which the pictures are wanted, and how many of their points make one small one.
  static let wide = (width: 576, height: 324), block = 6
  /// So much of a film is looked at, and an intro is never longer than this.
  static let window = 60.0, longest = 45.0

  let width: Int, height: Int
  private(set) var times = [Double](), light = [[UInt8]]()
  /// Blue and red compared with the brightness, halved.
  private(set) var blue = [[Int8]](), red = [[Int8]]()
  /// Nothing to see at all: black, white or one colour.
  private(set) var blank = [Bool]()
  /// Four times a second the picture as it was read, only its brightness: for somebody who can read.
  private(set) var stills = [(time: Double, light: [UInt8])]()
  static let pause = 0.25

  init(upright: Bool = false) {
    let w = Self.wide.width / Self.block, h = Self.wide.height / Self.block
    (width, height) = upright ? (h, w) : (w, h)
  }

  /// One picture of the size `wide` (or lying on its side), four bytes a point: blue, green, red.
  func add(_ base: UnsafePointer<UInt8>, row: Int, time: Double) {
    let n = width * height
    var l = [UInt8](repeating: 0, count: n), b = [Int8](repeating: 0, count: n), r = b
    var least = 255, most = 0, bs = 0, rs = 0
    for y in 0..<height {
      for x in 0..<width {
        var sb = 0, sg = 0, sr = 0
        for dy in stride(from: 1, to: Self.block, by: 2) {
          var p = base + (y * Self.block + dy) * row + (x * Self.block + 1) * 4
          for _ in 0..<3 { sb += Int(p[0]); sg += Int(p[1]); sr += Int(p[2]); p += 8 }
        }
        let value = (sb * 29 + sg * 150 + sr * 77) / 2304, i = y * width + x
        let cb = (sb / 9 - value) / 2, cr = (sr / 9 - value) / 2
        l[i] = UInt8(value)
        b[i] = Int8(cb)
        r[i] = Int8(cr)
        least = min(least, value)
        most = max(most, value)
        bs += abs(cb)
        rs += abs(cr)
      }
    }
    times.append(time)
    light.append(l)
    blue.append(b)
    red.append(r)
    blank.append(most - least <= 12)
    guard time >= (stills.last?.time ?? -1) + Self.pause - 0.001 else { return }
    let w = width * Self.block, h = height * Self.block
    var still = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h {
      var p = base + y * row
      for k in y * w..<(y + 1) * w { still[k] = UInt8((Int(p[0]) * 29 + Int(p[1]) * 150 + Int(p[2]) * 77) >> 8); p += 4 }
    }
    stills.append((time, still))
  }

  /// The still that belongs to this picture, never a later one.
  func still(_ i: Int) -> [UInt8]? { stills.last { $0.time <= times[i] + 0.001 }?.light }

  var count: Int { times.count }

  /// The mean difference of two pictures, 0 to 255.
  static func gap(_ a: ProPrelude, _ i: Int, _ b: ProPrelude, _ j: Int) -> Double {
    var sum = 0, tint = 0
    let n = a.light[i].count
    guard b.light[j].count == n else { return 255 }
    a.light[i].withUnsafeBufferPointer { x in b.light[j].withUnsafeBufferPointer { y in for k in 0..<n { sum += abs(Int(x[k]) - Int(y[k])) } } }
    a.blue[i].withUnsafeBufferPointer { x in b.blue[j].withUnsafeBufferPointer { y in for k in stride(from: 0, to: n, by: 3) { tint += abs(Int(x[k]) - Int(y[k])) } } }
    a.red[i].withUnsafeBufferPointer { x in b.red[j].withUnsafeBufferPointer { y in for k in stride(from: 0, to: n, by: 3) { tint += abs(Int(x[k]) - Int(y[k])) } } }
    return Double(sum) / Double(n) + 3 * Double(tint) / Double(n)
  }

  /// The number of the picture that is seen at this moment.
  func index(_ time: Double) -> Int {
    var a = 0, b = count
    while a < b { let m = (a + b) / 2; if times[m] <= time + 0.0005 { a = m + 1 } else { b = m } }
    return max(0, a - 1)
  }

  // MARK: What a picture is like

  /// The part that is not a black bar in the film itself: left, top, right, bottom.
  typealias Area = (x0: Int, y0: Int, x1: Int, y1: Int)

  func area(from: Int) -> Area {
    var most = [UInt8](repeating: 0, count: width * height)
    for i in stride(from: from, to: count, by: max(1, (count - from) / 40)) { for k in most.indices where light[i][k] > most[k] { most[k] = light[i][k] } }
    func row(_ y: Int) -> Bool { (0..<width).contains { most[y * width + $0] > 24 } }
    func column(_ x: Int) -> Bool { (0..<height).contains { most[$0 * width + x] > 24 } }
    let ys = (0..<height).filter(row), xs = (0..<width).filter(column)
    guard let y0 = ys.first, let y1 = ys.last, let x0 = xs.first, let x1 = xs.last, x1 - x0 > width / 5, y1 - y0 > height / 5 else { return (0, 0, width, height) }
    return (x0, y0, x1 + 1, y1 + 1)
  }

  struct Kind {
    /// How much of the picture has one and the same colour, and how much is a hard edge.
    var flat = 0.0, edge = 0.0
    /// A card: writing or a logo in front of something empty.
    var card: Bool { flat >= 0.6 }
  }

  func kind(_ i: Int, _ a: Area) -> Kind {
    let l = light[i], b = blue[i], r = red[i]
    var many = [Int](repeating: 0, count: 256), all = 0
    for y in a.y0..<a.y1 { for x in a.x0..<a.x1 { many[Int(l[y * width + x])] += 1; all += 1 } }
    guard all > 0 else { return Kind() }
    // The most common brightness, give or take 4.
    var top = 0, best = -1
    for v in 0..<256 {
      let sum = many[max(0, v - 4)...min(255, v + 4)].reduce(0, +)
      if sum > best { (best, top) = (sum, v) }
    }
    var tb = 0, tr = 0
    for y in a.y0..<a.y1 { for x in a.x0..<a.x1 { let k = y * width + x; if abs(Int(l[k]) - top) <= 4 { tb += Int(b[k]); tr += Int(r[k]) } } }
    tb /= max(1, best)
    tr /= max(1, best)
    var flat = 0, edge = 0
    for y in a.y0..<a.y1 {
      for x in a.x0..<a.x1 {
        let k = y * width + x, v = Int(l[k])
        let dx = x + 1 < a.x1 ? abs(v - Int(l[k + 1])) : 0, dy = y + 1 < a.y1 ? abs(v - Int(l[k + width])) : 0, step = max(dx, dy)
        if step >= 30 { edge += 1 }
        if step <= 6, abs(v - top) <= 5, abs(Int(b[k]) - tb) <= 5, abs(Int(r[k]) - tr) <= 5 { flat += 1 }
      }
    }
    return Kind(flat: Double(flat) / Double(all), edge: Double(edge) / Double(all))
  }

  // MARK: Has enough been seen?

  /// While reading: after three seconds of plain film nothing can come any more. Looks at the last picture only, so it costs little.
  private var calm: Double?
  func isEnough(_ time: Double) -> Bool {
    guard let last = light.indices.last else { return false }
    if blank[last] || kind(last, (0, 0, width, height)).card { calm = nil; return false }
    let since = calm ?? time
    calm = since
    // The first seconds are read in any case, a known name can stand in front of anything.
    return time - since > 3.2 && time >= 9
  }
}

/// Finds the end of the intro.
enum ProIntroFinder {
  /// What somebody sees who can read and knows people.
  /// `brand`: the name of a large video site, big and in the middle, not a small sign in the corner.
  enum Sight { case brand, writing, person, nothing }

  /// The names of such sites as checksums.
  private static let names: Set<UInt64> = [
    0x275d0b75bd956312, 0x341605b02928e574, 0x34be948e5844ec1c, 0x481a74cf3f94d01e, 0x48adfbae3a29c0e9, 0x4ff57772b23d56ad, 0x6295c283dec09d6b,
    0x6c401040334690f5, 0x76034551f705dc81, 0x7af9d16592bab4cc, 0x92f8bb9911bc6160, 0x9bb1065459609243, 0xb1eed7f7d3425817, 0xc11dc9f059b9e880,
    0xd63bd81a0d96b155, 0xec5eaad3bc294d53, 0xf53c50d06e68b385, 0xfd7300b4e8a081e1
  ]

  static func isBrand(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    for i in words.indices {
      var all = ""
      for word in words[i..<min(words.count, i + 3)] {
        all += word
        if names.contains(all.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }) { return true }
      }
    }
    return false
  }

  /// Looks at the picture with this number. The second value says how carefully: people only, a quick look at the letters, or everything.
  enum Care { case people, glance, all }
  typealias Look = (Int, Care) -> Sight

  /// The number of the first picture of the film itself, 0 without an intro.
  /// `start`: everything before it is known to be intro already.
  static func end(_ film: ProPrelude, start: Int = 0, _ look: Look) -> Int {
    let n = film.count
    guard n > 12 else { return start }
    // Twice, because the black bars are known only when the film has been found.
    var area: ProPrelude.Area = (0, 0, film.width, film.height), first = start, kinds = [ProPrelude.Kind](), empty = [Bool]()
    for turn in 0..<3 {
      kinds = (0..<n).map { film.kind($0, area) }
      empty = (0..<n).map { film.blank[$0] || kinds[$0].card }
      guard let f = beginning(film, empty, start) else {
        // With wide bars at its sides the whole film looks like a card.
        guard turn == 0 else { return start }
        area = film.area(from: n / 2)
        continue
      }
      first = f
      area = film.area(from: f)
      if area.x0 == 0, area.y0 == 0, area.x1 == film.width, area.y1 == film.height { break }
    }
    guard first > start else { return start }
    // A film that comes out of the dark begins there and not when it is bright.
    if let dark = (start..<first).last(where: { film.blank[$0] }), film.times[first] - film.times[dark] < 1.5 { first = dark + 1 }
    // Is there something on the cards? The ones with the most to see tell it best.
    let cards = (start..<first).filter { !film.blank[$0] && kinds[$0].card }
    func plain() -> Int {
      // Only black in front of the film goes in any case.
      var i = start
      while i < n, film.blank[i] { i += 1 }
      return i < n && film.times[i] - film.times[start] >= 1 ? i : start
    }
    guard !cards.isEmpty else { return film.times[first] - film.times[start] >= 1 ? first : start }
    guard film.times[first] - film.times[start] >= 1.2 else { return start }
    var some = [Int]()
    let parts = min(6, cards.count)
    for part in 0..<parts {
      let low: Int = cards.count * part / parts, high: Int = cards.count * (part + 1) / parts
      if let best = cards[low..<high].max(by: { kinds[$0].edge < kinds[$1].edge }) { some.append(best) }
    }
    // A small sign in front of nothing at all is never a person, even if it has a face.
    if some.allSatisfy({ kinds[$0].flat >= 0.94 }) { return first }
    // A logo without letters counts only in front of a perfectly even background.
    let clean = some.allSatisfy { kinds[$0].flat >= 0.9 }
    var writing = false, person = false
    for one in some {
      let sight = look(one, clean || writing ? .people : .all)
      if sight == .brand { return first }
      if sight == .writing { writing = true }
      if sight == .person { person = true }
    }
    return !person && (writing || clean) ? first : plain()
  }

  /// A known name at the very beginning, whatever is behind it. The film begins at the next cut.
  static func brand(_ film: ProPrelude, _ look: Look) -> Int {
    guard film.count > 12, let last = film.times.last else { return 0 }
    var seen: Int?, missed = 0
    for time in stride(from: 0.0, to: min(9, last), by: 0.5) {
      let i = film.index(time)
      if !film.blank[i], look(i, .glance) == .brand { (seen, missed) = (i, 0) } else if seen != nil { missed += 1 }
      if missed > 1 { break }
    }
    guard let from = seen else { return 0 }
    let to = min(film.count - 1, film.index(film.times[from] + 8))
    guard from + 1 < to else { return 0 }
    var steps = [Double]()
    for i in from + 1...to { steps.append(step(film, i)) }
    let usual: Double = steps.sorted()[steps.count / 2]
    for (n, size) in steps.enumerated() {
      let i = from + 1 + n
      if film.blank[i] {
        guard let next = (i..<film.count).first(where: { !film.blank[$0] }) else { return 0 }
        return end(film, start: next, look)
      }
      if size > 12, size > 4 * usual { return end(film, start: i, look) }
    }
    return 0
  }

  /// The first picture after which the film goes on without cards.
  private static func beginning(_ film: ProPrelude, _ empty: [Bool], _ start: Int) -> Int? {
    let n = film.count, t = film.times
    guard empty[start] || empty[min(n - 1, film.index(t[start] + 0.4))] else { return start }
    var i = start, filled = 0.0
    while i < n {
      if empty[i] { i += 1; continue }
      // Between two cards something may fly through the picture for a moment.
      var j = i
      while j < n, !empty[j] { j += 1 }
      let long = t[min(j, n - 1)] - t[i]
      if long >= 2.4 || (j == n && long >= 1.5) {
        guard t[i] - t[start] <= ProPrelude.longest, filled <= 0.35 * (t[i] - t[start]) else { return nil }
        return settled(film, i)
      }
      // Single pictures in between that look like a card by chance, and then the film goes on.
      var stray = j
      while stray < n, empty[stray] { stray += 1 }
      if long >= 0.8, stray < n, t[stray] - t[j] < 0.35 {
        var more = stray, seen = 0.0
        while more < n, t[more] - t[i] < 4 { if !empty[more] { seen += 1 }; more += 1 }
        if t[more - 1] - t[i] > 3, seen > 0.85 * Double(more - stray) { return t[i] - t[start] <= ProPrelude.longest && filled <= 0.35 * (t[i] - t[start]) ? settled(film, i) : nil }
      }
      if long > 1.6 { return nil }
      filled += long
      i = j
    }
    return nil
  }

  /// How much a picture differs from the one before.
  private static func step(_ film: ProPrelude, _ i: Int) -> Double { ProPrelude.gap(film, i - 1, film, i) }

  private static func sharpest(_ film: ProPrelude, _ from: Int, _ to: Int) -> (at: Int, size: Double) {
    var best = (at: from, size: -1.0)
    for i in from...to {
      let size = step(film, i)
      if size > best.size { best = (i, size) }
    }
    return best
  }

  /// The exact picture: behind a cut, or when the card has faded away.
  private static func settled(_ film: ProPrelude, _ i: Int) -> Int {
    let n = film.count, t = film.times
    guard i > 0 else { return i }
    if film.blank[i - 1] { return i }
    let after: Int = min(n, film.index(t[i] + 3))
    var steps = [Double]()
    if i + 1 < after { for k in i + 1..<after { steps.append(step(film, k)) } }
    steps.sort()
    let usual = max(1, steps.isEmpty ? 1 : steps[steps.count / 2])
    // A cut close by?
    let from = max(1, film.index(t[i] - 0.4)), to = min(n - 1, film.index(t[i] + 0.6))
    let best = sharpest(film, from, max(from, to))
    if best.size > 12, best.size > 4 * usual { return best.at }
    // One melts into the other: go on until the picture changes only as much as it does later.
    var k = i
    while k < n - 1, t[k] - t[i] < 1.5 {
      let next = min(n - 1, film.index(t[k] + 0.2))
      var later = [Double]()
      for part in 0..<4 {
        let at: Int = film.index(t[k] + 1.6 + 0.35 * Double(part))
        guard at < n - 1 else { continue }
        later.append(ProPrelude.gap(film, at, film, min(n - 1, film.index(t[at] + 0.2))))
      }
      later.sort()
      let calm: Double = later.isEmpty ? usual : later[later.count / 2]
      if ProPrelude.gap(film, k, film, next) <= 1.6 * calm + 1 { break }
      k += 1
    }
    return k
  }

  // MARK: The same opening in two films

  private static func head(_ film: ProPrelude) -> Int { film.blank.firstIndex(of: false) ?? film.count }

  private static func length(_ film: ProPrelude, _ from: Int) -> Double { film.times[film.count - 1] - film.times[from] }

  /// Is it worth reading on? Compares the first two and a half seconds behind the black.
  static func isAlike(_ a: ProPrelude, _ b: ProPrelude) -> Bool {
    let i = head(a), j = head(b)
    guard i < a.count, j < b.count, a.width == b.width else { return false }
    let ends: Double = min(length(a, i), length(b, j), 2.4)
    guard ends >= 1.5 else { return false }
    return stride(from: 0, to: ends, by: 0.2).allSatisfy { pair(a, i, b, j, $0) < 11 }
  }

  /// Still the same at the end of what has been read?
  static func isSame(_ a: ProPrelude, _ b: ProPrelude) -> Bool {
    let i = head(a), j = head(b)
    guard isAlike(a, b) else { return false }
    let both: Double = min(length(a, i), length(b, j)), late = [2.0, 1.5, 1.0, 0.5].filter { pair(a, i, b, j, max(0, both - $0)) < 11 }
    return late.count >= 2
  }

  private static func pair(_ a: ProPrelude, _ i: Int, _ b: ProPrelude, _ j: Int, _ after: Double) -> Double {
    let x = a.index(a.times[i] + after)
    var least = 255.0
    for shift in [-0.08, -0.04, 0.0, 0.04, 0.08] {
      let time: Double = b.times[j] + max(0, after + shift)
      least = min(least, ProPrelude.gap(a, x, b, b.index(time)))
    }
    return least
  }

  /// Both begin with the same pictures and then become different films. The number of the first own picture of `a`, 0 without such an opening.
  static func common(_ a: ProPrelude, _ b: ProPrelude, _ look: Look) -> Int {
    let i = head(a), j = head(b)
    guard isAlike(a, b) else { return 0 }
    let both: Double = min(length(a, i), length(b, j)), tenth = 0.1
    var gaps = [Double](), at = 0.0
    while at < both { gaps.append(pair(a, i, b, j, at)); at += tenth }
    // The first moment from which on nothing fits any more.
    var split = -1
    for n in gaps.indices where n + 20 < gaps.count && gaps[n] > 11 {
      let apart: Int = gaps[n..<n + 20].filter { $0 > 14 }.count
      if apart >= 17 { split = n; break }
    }
    guard split >= 0 else { return 0 }
    let time: Double = Double(split) * tenth
    guard time >= 2, time <= ProPrelude.longest else { return 0 }
    // The same picture in the beginning and then another way is what two versions of one clip look like. An intro ends with a cut, in both films.
    guard let end = splice(a, a.times[i] + time), splice(b, b.times[j] + time) != nil else { return 0 }
    return isSigned(a, from: a.times[i], long: time, look) ? end : 0
  }

  /// Does it say somewhere whose intro it is?
  static func isSigned(_ film: ProPrelude, from: Double, long: Double, _ look: Look) -> Bool {
    for part in 0..<8 {
      let at: Int = film.index(from + long * (Double(part) + 0.6) / 8)
      if film.blank[at] { continue }
      let sight = look(at, .all)
      if sight == .writing || sight == .brand { return true }
    }
    return false
  }

  /// The first picture behind a cut or behind the dark, close to this time.
  static func splice(_ film: ProPrelude, _ at: Double, before: Double = 0.35, after: Double = 0.35) -> Int? {
    guard film.count > 2 else { return nil }
    let from = max(1, film.index(at - before)), to = min(film.count - 1, film.index(at + after))
    guard from <= to else { return nil }
    if let dark = (from...to).last(where: { film.blank[$0 - 1] && !film.blank[$0] }) { return dark }
    var near = [Double]()
    for i in max(1, film.index(at - 2))..<max(from, 2) { near.append(step(film, i)) }
    near.sort()
    let usual: Double = near.isEmpty ? 1 : near[near.count / 2], best = sharpest(film, from, to)
    return best.size > 10 && best.size > 3.5 * usual ? best.at : nil
  }
}

// MARK: - What is remembered

/// How a film begins, so small that hundreds of them can be kept: ten tiny pictures a second, counted from the first moment with something to see.
struct ProTrace: Codable {
  static let beat = 0.1, side = 16, other = 9
  let upright: Bool
  /// When there is something to see for the first time.
  let head: Double
  /// The brightness of 144 fields for each picture, then its blue and its red.
  private(set) var data = Data()
  /// Three pictures with all points, for an intro that somebody has shown. Small signs on black look alike otherwise.
  private(set) var fine = [Data]()

  private static let size = side * other + 2
  var count: Int { data.count / Self.size }
  var seconds: Double { Double(count) * Self.beat }

  /// `length`: only so many seconds from the head on.
  init?(_ film: ProPrelude, length: Double = .infinity, fine wanted: Bool = false) {
    guard let first = film.blank.firstIndex(of: false), let last = film.times.last else { return nil }
    upright = film.height > film.width
    head = film.times[first]
    let w = film.width, h = film.height, cells = upright ? (x: Self.other, y: Self.side) : (x: Self.side, y: Self.other), a = w / cells.x, b = h / cells.y
    let long = min(length, last - head), many = max(0, Int(long / Self.beat + 0.001))
    guard many >= 5 else { return nil }
    var all = [UInt8]()
    all.reserveCapacity(many * Self.size)
    for n in 0..<many {
      let i = film.index(head + Double(n) * Self.beat), l = film.light[i]
      for cy in 0..<cells.y {
        for cx in 0..<cells.x {
          var sum = 0
          for y in cy * b..<(cy + 1) * b { for x in cx * a..<(cx + 1) * a { sum += Int(l[y * w + x]) } }
          all.append(UInt8(sum / (a * b)))
        }
      }
      for tint in [film.blue[i], film.red[i]] { all.append(UInt8(clamping: tint.reduce(0) { $0 + Int($1) } / tint.count + 128)) }
    }
    data = Data(all)
    if wanted { fine = Self.places.map { Data(film.light[film.index(head + long * $0)]) } }
  }

  private static let places = [0.3, 0.55, 0.8]

  /// Two pictures: 0 is the same, 1 has nothing to do with each other. Measured by how much there is to see at all, so a small sign on black counts as much as a full picture.
  private static func ratio(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> Double {
    func usual(_ v: UnsafeBufferPointer<UInt8>) -> Int {
      var many = [Int](repeating: 0, count: 32)
      for x in v { many[Int(x) >> 3] += 1 }
      return (many.indices.max { many[$0] < many[$1] } ?? 0) * 8 + 4
    }
    let ua = usual(a), ub = usual(b)
    var off = 0, all = 0
    for k in a.indices {
      let x = Int(a[k]), y = Int(b[k]), d = abs(x - y)
      off += max(0, d - 3)
      all += max(abs(x - ua), abs(y - ub), abs(x - ub), 2)
    }
    return min(1, Double(off) / Double(max(1, all)))
  }

  /// How different these two moments are. Below 0.3 they are the same, from 0.45 on they are not.
  private static func gap(_ a: ProTrace, _ i: Int, _ b: ProTrace, _ j: Int) -> Double {
    a.data.withUnsafeBytes { x in b.data.withUnsafeBytes { y in
      let n = size - 2, p = x.bindMemory(to: UInt8.self), q = y.bindMemory(to: UInt8.self)
      let one = UnsafeBufferPointer(rebasing: p[i * size..<i * size + n]), two = UnsafeBufferPointer(rebasing: q[j * size..<j * size + n])
      let tint = abs(Int(p[i * size + n]) - Int(q[j * size + n])) + abs(Int(p[i * size + n + 1]) - Int(q[j * size + n + 1]))
      return ratio(one, two) + Double(max(0, tint - 4)) / 40
    } }
  }

  /// The same moment, a tenth of a second earlier or later doesn't matter.
  private func gap(_ other: ProTrace, _ k: Int) -> Double {
    var least = 9.0
    for shift in [0, -1, 1] where k + shift >= 0 && k + shift < other.count {
      least = min(least, Self.gap(self, k, other, k + shift))
      if least < 0.12 { break }
    }
    return least
  }

  enum Way { case other, same(Double), apart(Double) }

  /// Do both begin the same, and when do they part?
  func follow(_ other: ProTrace) -> Way {
    let n = min(count, other.count), first = 24
    guard upright == other.upright, n >= first else { return .other }
    var gaps = [Double](), wrong = 0
    for k in 0..<n {
      gaps.append(gap(other, k))
      if k < first, gaps[k] > 0.3 { wrong += 1; if wrong > 2 { return .other } }
    }
    for k in gaps.indices where k + 20 <= gaps.count && gaps[k] > 0.35 {
      if gaps[k..<k + 20].filter({ $0 > 0.45 }).count >= 17 { return .apart(Double(k) * Self.beat) }
    }
    return .same(Double(n) * Self.beat)
  }

  /// Is this film cut at that place?
  func isCut(_ at: Double) -> Bool {
    let k = Int((at / Self.beat).rounded()), from = max(1, k - 4), to = min(count - 1, k + 4)
    guard from <= to else { return false }
    let near = (max(1, k - 24)..<max(from, 2)).map { Self.gap(self, $0 - 1, self, $0) }.sorted(), usual = near.isEmpty ? 0.05 : near[near.count / 2]
    let most = (from...to).map { Self.gap(self, $0 - 1, self, $0) }.max() ?? 0
    return most > 0.3 && most > 2.5 * usual
  }

  enum Fit { case no, short, yes }

  /// Is this intro, that somebody has shown, the beginning of the film? `short`: so far it is, but more of the film has to be read.
  func fits(_ film: ProTrace, _ whole: ProPrelude) -> Fit {
    guard upright == film.upright else { return .no }
    let n = min(count, film.count)
    guard n >= 5 else { return .no }
    var wrong = 0
    for k in 0..<n where gap(film, k) > 0.3 { wrong += 1; if Double(wrong) > 0.08 * Double(n) + 1 { return .no } }
    guard film.count >= count else { return .short }
    let long = Double(count) * Self.beat
    let same = zip(Self.places, fine).filter { place, mine in
      let at = whole.index(film.head + long * place)
      return mine.withUnsafeBytes { a in [at, max(0, at - 1), min(whole.count - 1, at + 1)].contains { i in whole.light[i].withUnsafeBufferPointer { Self.ratio(a.bindMemory(to: UInt8.self), $0) < 0.2 } } }
    }.count
    return same >= 2 || fine.isEmpty ? .yes : .no
  }
}
