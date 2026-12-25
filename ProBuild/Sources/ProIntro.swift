//
//  ProIntro.swift
//  IINA Pro
//
//  Where the intro of a film ends: black, a logo or a card with writing at the very beginning, or an opening that several films have in common.
//  When it is not sure, there is none.
//

import Foundation

/// The beginning of a film as small pictures.
final class ProOpening {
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
  static func gap(_ a: ProOpening, _ i: Int, _ b: ProOpening, _ j: Int) -> Double {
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

  /// The number of the first picture of the film itself, 0 without an intro.
  /// `start`: everything before it is known to be intro already.
  static func end(_ film: ProOpening, start: Int = 0, _ look: (Int) -> Sight) -> Int {
    let n = film.count
    guard n > 12 else { return start }
    // Twice, because the black bars are known only when the film has been found.
    var area: ProOpening.Area = (0, 0, film.width, film.height), first = start, kinds = [ProOpening.Kind](), empty = [Bool]()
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
    var writing = 0, clean = true, person = false
    let parts = min(6, cards.count)
    for part in 0..<parts {
      let some = cards[cards.count * part / parts..<cards.count * (part + 1) / parts]
      guard let best = some.max(by: { kinds[$0].edge < kinds[$1].edge }) else { continue }
      switch look(best) {
      case .brand: return first
      case .person: person = true
      case .writing: writing += 1
      case .nothing: break
      }
      if kinds[best].flat < 0.9 { clean = false }
    }
    if person { return plain() }
    // A logo without letters counts only in front of a perfectly even background.
    return writing > 0 || clean ? first : plain()
  }

  /// A known name at the very beginning, whatever is behind it. The film begins at the next cut.
  static func brand(_ film: ProOpening, _ look: (Int) -> Sight) -> Int {
    guard film.count > 12, let last = film.times.last else { return 0 }
    var seen: Int?, missed = 0
    for time in stride(from: 0.0, to: min(9, last), by: 0.5) {
      let i = film.index(time)
      if !film.blank[i], look(i) == .brand { (seen, missed) = (i, 0) } else if seen != nil { missed += 1 }
      if missed > 1 { break }
    }
    guard let from = seen else { return 0 }
    let to = min(film.count - 1, film.index(film.times[from] + 8))
    guard from + 1 < to else { return 0 }
    let steps = (from + 1...to).map { ProOpening.gap(film, $0 - 1, film, $0) }, usual = steps.sorted()[steps.count / 2]
    for (n, step) in steps.enumerated() {
      let i = from + 1 + n
      if film.blank[i] {
        guard let next = (i..<film.count).first(where: { !film.blank[$0] }) else { return 0 }
        return end(film, start: next, look)
      }
      if step > 12, step > 4 * usual { return end(film, start: i, look) }
    }
    return 0
  }

  /// The first picture after which the film goes on without cards.
  private static func beginning(_ film: ProOpening, _ empty: [Bool], _ start: Int) -> Int? {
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
        guard t[i] - t[start] <= ProOpening.longest, filled <= 0.35 * (t[i] - t[start]) else { return nil }
        return settled(film, i)
      }
      // Single pictures in between that look like a card by chance, and then the film goes on.
      var stray = j
      while stray < n, empty[stray] { stray += 1 }
      if long >= 0.8, stray < n, t[stray] - t[j] < 0.35 {
        var more = stray, seen = 0.0
        while more < n, t[more] - t[i] < 4 { if !empty[more] { seen += 1 }; more += 1 }
        if t[more - 1] - t[i] > 3, seen > 0.85 * Double(more - stray) { return t[i] - t[start] <= ProOpening.longest && filled <= 0.35 * (t[i] - t[start]) ? settled(film, i) : nil }
      }
      if long > 1.6 { return nil }
      filled += long
      i = j
    }
    return nil
  }

  /// The exact picture: behind a cut, or when the card has faded away.
  private static func settled(_ film: ProOpening, _ i: Int) -> Int {
    let n = film.count, t = film.times
    guard i > 0 else { return i }
    if film.blank[i - 1] { return i }
    let steps = (i + 1..<max(i + 2, min(n, film.index(t[i] + 3)))).filter { $0 < n }.map { ProOpening.gap(film, $0 - 1, film, $0) }.sorted()
    let usual = max(1, steps.isEmpty ? 1 : steps[steps.count / 2])
    // A cut close by?
    let from = max(1, film.index(t[i] - 0.4)), to = min(n - 1, film.index(t[i] + 0.6))
    let cuts = (from...max(from, to)).map { ($0, ProOpening.gap(film, $0 - 1, film, $0)) }
    if let best = cuts.max(by: { $0.1 < $1.1 }), best.1 > 12, best.1 > 4 * usual { return best.0 }
    // One melts into the other: go on until the picture changes only as much as it does later.
    var k = i
    while k < n - 1, t[k] - t[i] < 1.5 {
      let next = min(n - 1, film.index(t[k] + 0.2))
      let after = (0..<4).map { film.index(t[k] + 1.6 + 0.35 * Double($0)) }.filter { $0 < n - 1 }.map { ProOpening.gap(film, $0, film, min(n - 1, film.index(t[$0] + 0.2))) }.sorted()
      if ProOpening.gap(film, k, film, next) <= 1.6 * (after.isEmpty ? usual : after[after.count / 2]) + 1 { break }
      k += 1
    }
    return k
  }

  // MARK: The same opening in two films

  private static func head(_ film: ProOpening) -> Int { film.blank.firstIndex(of: false) ?? film.count }

  /// Is it worth reading on? Compares the first two and a half seconds behind the black.
  static func isAlike(_ a: ProOpening, _ b: ProOpening) -> Bool {
    let i = head(a), j = head(b)
    guard i < a.count, j < b.count, a.width == b.width else { return false }
    let ends = min(a.times[a.count - 1] - a.times[i], b.times[b.count - 1] - b.times[j], 2.4)
    guard ends >= 1.5 else { return false }
    return stride(from: 0, to: ends, by: 0.2).allSatisfy { pair(a, i, b, j, $0) < 11 }
  }

  private static func pair(_ a: ProOpening, _ i: Int, _ b: ProOpening, _ j: Int, _ after: Double) -> Double {
    let x = a.index(a.times[i] + after)
    return [-0.08, -0.04, 0, 0.04, 0.08].map { ProOpening.gap(a, x, b, b.index(b.times[j] + max(0, after + $0))) }.min()!
  }

  /// Both begin with the same pictures and then become different films. The number of the first own picture of `a`, 0 without such an opening.
  static func common(_ a: ProOpening, _ b: ProOpening, _ look: (Int) -> Sight) -> Int {
    let i = head(a), j = head(b)
    guard isAlike(a, b) else { return 0 }
    let length = min(a.times[a.count - 1] - a.times[i], b.times[b.count - 1] - b.times[j])
    let step = 0.1, gaps = stride(from: 0, to: length, by: step).map { pair(a, i, b, j, $0) }
    // The first moment from which on nothing fits any more.
    guard let k = gaps.indices.first(where: { at in at + 20 < gaps.count && gaps[at] > 11 && gaps[at..<at + 20].filter { $0 > 14 }.count >= 17 }) else { return 0 }
    let time = Double(k) * step
    guard time >= 2, time <= ProOpening.longest else { return 0 }
    // The same picture in the beginning and then another way is what two versions of one clip look like. An intro ends with a cut, in both films.
    func splice(_ film: ProOpening, _ at: Double) -> Int? {
      let from = max(1, film.index(at - 0.35)), to = min(film.count - 1, film.index(at + 0.35))
      guard from <= to else { return nil }
      if let dark = (from...to).last(where: { film.blank[$0 - 1] && !film.blank[$0] }) { return dark }
      let near = (max(1, film.index(at - 2))..<from).map { ProOpening.gap(film, $0 - 1, film, $0) }.sorted(), usual = near.isEmpty ? 1 : near[near.count / 2]
      guard let best = (from...to).map({ ($0, ProOpening.gap(film, $0 - 1, film, $0)) }).max(by: { $0.1 < $1.1 }), best.1 > 10, best.1 > 3.5 * usual else { return nil }
      return best.0
    }
    guard let end = splice(a, a.times[i] + time), splice(b, b.times[j] + time) != nil else { return 0 }
    // And somewhere it says whose intro it is.
    let some = (0..<8).map { a.index(a.times[i] + time * (Double($0) + 0.6) / 8) }.filter { !a.blank[$0] }
    return some.contains { look($0) == .writing } ? end : 0
  }
}
