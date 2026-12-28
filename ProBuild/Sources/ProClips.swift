//
//  ProClips.swift
//  IINA Pro
//
//  Finds things in films: the best place for an endless loop, the way of a person, and clips that look alike.
//

import Accelerate
import AVFoundation
import Cocoa
import Vision

// MARK: - Small pictures of a film

/// A film as very small pictures, enough to compare them.
struct ProTiny {
  static let width = 64, height = 36
  let time: Double
  /// Brightness, 64 x 36, and the same again as 16 x 9 for a first look.
  let light: [UInt8], rough: [UInt8]
  /// Two colour values for each of the 16 x 9 places.
  let colour: [Int8]

  init?(_ buffer: CVPixelBuffer, _ time: Double) {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let w = Self.width, h = Self.height
    guard CVPixelBufferGetWidth(buffer) >= w, CVPixelBufferGetHeight(buffer) >= h, let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
    let row = CVPixelBufferGetBytesPerRow(buffer)
    var light = [UInt8](repeating: 0, count: w * h), rough = [UInt8](repeating: 0, count: 144), colour = [Int8](repeating: 0, count: 288)
    var sums = [Int](repeating: 0, count: 144), blue = sums, red = sums
    for y in 0..<h {
      for x in 0..<w {
        let p = base + y * row + x * 4, b = Int(p[0]), g = Int(p[1]), r = Int(p[2]), l = (b * 29 + g * 150 + r * 77) >> 8, k = y / 4 * 16 + x / 4
        light[y * w + x] = UInt8(l)
        sums[k] += l
        blue[k] += b - l
        red[k] += r - l
      }
    }
    for k in 0..<144 { rough[k] = UInt8(sums[k] / 16); colour[k * 2] = Int8(max(-127, min(127, blue[k] / 24))); colour[k * 2 + 1] = Int8(max(-127, min(127, red[k] / 24))) }
    (self.time, self.light, self.rough, self.colour) = (time, light, rough, colour)
  }

  /// The mean difference of two pictures, 0 to 255.
  static func gap(_ a: ProTiny, _ b: ProTiny, fine: Bool) -> Double {
    var sum = 0
    if fine {
      a.light.withUnsafeBufferPointer { x in b.light.withUnsafeBufferPointer { y in for i in 0..<x.count { sum += abs(Int(x[i]) - Int(y[i])) } } }
    } else {
      a.rough.withUnsafeBufferPointer { x in b.rough.withUnsafeBufferPointer { y in for i in 0..<x.count { sum += abs(Int(x[i]) - Int(y[i])) } } }
    }
    var tint = 0
    a.colour.withUnsafeBufferPointer { x in b.colour.withUnsafeBufferPointer { y in for i in 0..<x.count { tint += abs(Int(x[i]) - Int(y[i])) } } }
    return Double(sum) / Double(fine ? a.light.count : a.rough.count) + 0.6 * Double(tint) / 288
  }

  /// Reads a part of a film. `every`: seconds between two pictures, 0 takes all of them. `use` may stop by answering false.
  static func read(_ asset: AVAsset, _ track: AVAssetTrack, from a: Double, to b: Double, width: Int = width, height: Int = height, every: Double = 0, _ use: (CVPixelBuffer, Double) throws -> Bool) throws {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
                                                                         kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
    reader.add(output)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, a), preferredTimescale: 60000), end: CMTime(seconds: b, preferredTimescale: 60000))
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    var next = -1.0, going = true
    while going {
      try autoreleasepool {
        guard let piece = output.copyNextSampleBuffer() else {
          if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
          going = false
          return
        }
        let time = CMSampleBufferGetOutputPresentationTimeStamp(piece).seconds
        guard time >= next - 0.0005, let buffer = CMSampleBufferGetImageBuffer(piece) else { return }
        next = every > 0 ? max(next + every, time + every * 0.5) : -1
        going = try use(buffer, time)
      }
    }
    reader.cancelReading()
  }
}

// MARK: - Nahtlose Schleife

/// Looks for two moments that look the same and also move the same way. From the second one the film can go on at the first one, and nobody sees it.
enum ProLoopFinder {
  struct Loop: Equatable {
    let from: Double, to: Double
    /// The jump compared with the usual difference between two pictures. Up to about 2 nobody sees it.
    let jump: Double
  }

  static func find(_ film: [ProTiny], least: Double) -> Loop? {
    let n = film.count
    guard n > 8 else { return nil }
    // The usual difference between neighbours, without the scene changes.
    let steps = (1..<n).map { ProTiny.gap(film[$0 - 1], film[$0], fine: true) }.sorted(), usual = max(0.35, steps[steps.count / 2])
    var some = [(Double, Int, Int)]()
    // At first only the rough pictures, and in long parts not every one.
    let hop = max(1, n / 900)
    for i in stride(from: 1, to: n - 2, by: hop) {
      for j in stride(from: i + 1, to: n - 1, by: hop) where film[j].time - film[i].time >= least {
        some.append((ProTiny.gap(film[i], film[j], fine: false), i, j))
      }
    }
    guard !some.isEmpty else { return nil }
    some.sort { $0.0 < $1.0 }
    var good = [(Double, Int, Int)](), seen = Set<Int>()
    for (_, a, b) in some.prefix(400) {
      for i in max(1, a - hop + 1)...min(n - 3, a + hop - 1) {
        for j in max(i + 1, b - hop + 1)...min(n - 2, b + hop - 1) where film[j].time - film[i].time >= least && seen.insert(i * n + j).inserted {
          // The pictures before and after have to fit as well, otherwise the movement would turn round.
          let cost = 0.5 * ProTiny.gap(film[i], film[j], fine: true) + 0.25 * ProTiny.gap(film[i - 1], film[j - 1], fine: true) + 0.25 * ProTiny.gap(film[i + 1], film[j + 1], fine: true)
          good.append((cost, i, j))
        }
      }
    }
    guard let best = good.min(by: { $0.0 < $1.0 }) else { return nil }
    // Among the ones that are nearly as good the longest wins.
    let room = best.0 * 1.2 + usual * 0.12
    guard let pick = good.filter({ $0.0 <= room }).max(by: { film[$0.2].time - film[$0.1].time < film[$1.2].time - film[$1.1].time }) else { return nil }
    return Loop(from: film[pick.1].time, to: film[pick.2].time, jump: pick.0 / usual)
  }
}

// MARK: - Folgen

/// The way of a picture that follows somebody: where its middle is, several times a second.
struct ProTrail: Codable, Equatable {
  /// Width by height of the new picture.
  var shape = 9.0 / 16
  var step = 0.1
  /// 0 is the left edge, 1 the right one.
  var places = [Float]()

  /// What is seen of the upright picture. `ratio`: its width by its height.
  func part(_ time: Double, _ ratio: Double) -> CGRect {
    let w = min(1, shape / max(0.01, ratio)), h = min(1, max(0.01, ratio) / shape)
    guard !places.isEmpty else { return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h) }
    let t = max(0, time / step), i = min(places.count - 1, Int(t)), j = min(places.count - 1, i + 1), f = min(1, max(0, t - Double(i)))
    let x = Double(places[i]) * (1 - f) + Double(places[j]) * f
    return CGRect(x: max(0, min(1 - w, x - w / 2)), y: (1 - h) / 2, width: w, height: h)
  }
}

enum ProTracker {
  struct Box: Equatable { var x: Double, y: Double, w: Double, h: Double, face: Bool }
  /// Everybody that was seen at one moment. `cut`: a new scene begins here.
  struct Moment { let time: Double; let boxes: [Box]; let cut: Bool }
  /// One person through the film, by the number of the moment.
  struct Person { var boxes: [Int: Box]; var weight = 0.0 }

  static func people(_ film: [Moment]) -> [Person] {
    var all = [Person](), last = [Int](), pace = [Double]()
    for (n, moment) in film.enumerated() {
      var free = moment.boxes
      if moment.cut { last = last.map { _ in -1000 } }
      // The ones that were seen a moment ago choose first.
      for p in all.indices.sorted(by: { last[$0] > last[$1] }) where n - last[p] <= 15 {
        guard let old = all[p].boxes[last[p]] else { continue }
        // Whoever walks goes on walking. So two people who cross keep their names.
        let gone = Double(n - last[p]), room = 0.55 + 0.08 * gone, goal = old.x + pace[p] * min(gone, 6)
        var hit = -1, least = Double.infinity
        for (i, one) in free.enumerated() {
          let dx = abs(one.x - goal) / max(old.w, one.w), dy = abs(one.y - old.y) / max(old.h, one.h)
          let grown = max(old.h, one.h) / max(0.001, min(old.h, one.h)), cost = dx + dy + 0.6 * (grown - 1)
          if dx < room, dy < room, grown < 1.9, cost < least { (hit, least) = (i, cost) }
        }
        guard hit >= 0 else { continue }
        pace[p] = 0.7 * pace[p] + 0.3 * (free[hit].x - old.x) / gone
        all[p].boxes[n] = free[hit]
        last[p] = n
        free.remove(at: hit)
      }
      for box in free { all.append(Person(boxes: [n: box])); last.append(n); pace.append(0) }
    }
    for p in all.indices {
      // Large, in the middle and long is important.
      all[p].weight = all[p].boxes.values.reduce(0) { $0 + ($1.w * $1.h).squareRoot() * (1 - 0.5 * abs($1.x - 0.5) * 2) } / Double(max(1, film.count))
    }
    return all.sorted { $0.weight > $1.weight }
  }

  /// A calm way that never leaves the person. After somebody has left, the next important one takes over.
  static func way(_ film: [Moment], _ person: Person, _ others: [Person], step: Double, width: Double) -> [Float] {
    guard !film.isEmpty else { return [] }
    var x = [Double?](repeating: nil, count: film.count)
    for (n, box) in person.boxes where x.indices.contains(n) { x[n] = box.x }
    var begin = 0
    var out = [Double](repeating: 0.5, count: film.count)
    while begin < film.count {
      var end = begin + 1
      while end < film.count, !film[end].cut { end += 1 }
      // In a scene without this person somebody else counts.
      if !(begin..<end).contains(where: { x[$0] != nil }), let next = others.max(by: { a, b in a.boxes.keys.filter { $0 >= begin && $0 < end }.count < b.boxes.keys.filter { $0 >= begin && $0 < end }.count }) {
        for (n, box) in next.boxes where n >= begin && n < end { x[n] = box.x }
      }
      let known = (begin..<end).filter { x[$0] != nil }
      if let first = known.first, let last = known.last {
        var line = [Double](repeating: 0, count: end - begin), k = 0
        for n in begin..<end {
          if n <= first { line[n - begin] = x[first]! } else if n >= last { line[n - begin] = x[last]! } else {
            while known[k + 1] < n { k += 1 }
            let a = known[k], b = known[k + 1], t = Double(n - a) / Double(b - a)
            line[n - begin] = x[a]! * (1 - t) + x[b]! * t
          }
        }
        let soft = calm(line, step: step, width: width)
        for n in begin..<end { out[n] = soft[n - begin] }
      }
      begin = end
    }
    return out.map { Float(max(width / 2, min(1 - width / 2, $0))) }
  }

  private static func calm(_ line: [Double], step: Double, width: Double) -> [Double] {
    // Single wrong places go first, then small steps to the side don't move the camera, then everything becomes round.
    let r = 2
    var clean = line
    for i in line.indices { let part = line[max(0, i - r)...min(line.count - 1, i + r)].sorted(); clean[i] = part[part.count / 2] }
    let slack = width * 0.10
    var held = clean, now = clean.isEmpty ? 0.5 : clean.prefix(5).reduce(0, +) / Double(min(5, clean.count))
    for i in clean.indices {
      if clean[i] > now + slack { now = clean[i] - slack } else if clean[i] < now - slack { now = clean[i] + slack }
      held[i] = now
    }
    var way = soft(held, 0.45 / step)
    // Somebody fast would leave the picture. There the camera goes along more quickly, and in the end nobody is ever cut off.
    for (s, room) in [(0.3, 0.26), (0.2, 0.26), (0.12, 0.28)] {
      let rest = clean.indices.map { i -> Double in let gap = clean[i] - way[i]; return gap - max(-room * width, min(room * width, gap)) }
      guard rest.contains(where: { $0 != 0 }) else { break }
      let more = soft(rest, s / step)
      for i in way.indices { way[i] += more[i] * 1.25 }
    }
    let most = 0.4 * width
    return way.indices.map { max(clean[$0] - most, min(clean[$0] + most, way[$0])) }
  }

  private static func soft(_ line: [Double], _ s: Double) -> [Double] {
    let w = max(1, Int((s * 3).rounded(.up))), kernel = (-w...w).map { exp(-0.5 * Double($0 * $0) / (s * s)) }, all = kernel.reduce(0, +)
    return line.indices.map { i in
      var sum = 0.0
      for k in -w...w { sum += kernel[k + w] * line[max(0, min(line.count - 1, i + k))] }
      return sum / all
    }
  }

  /// Looks through a film for people.
  static func look(_ asset: AVAsset, _ track: AVAssetTrack, turn: Int, step: Double, _ progress: (Double) -> Bool) throws -> [Moment] {
    var film = [Moment](), old: [UInt8]?
    let length = max(0.1, asset.duration.seconds), size = track.naturalSize, k = min(1, 720 / max(size.width, size.height))
    let direction: CGImagePropertyOrientation = turn == 90 ? .right : turn == 180 ? .down : turn == 270 ? .left : .up
    func even(_ v: CGFloat) -> Int { max(64, Int((v * k / 2).rounded()) * 2) }
    try ProTiny.read(asset, track, from: 0, to: length, width: even(size.width), height: even(size.height), every: step) { buffer, time in
      let bodies = VNDetectHumanRectanglesRequest(), faces = VNDetectFaceRectanglesRequest()
      if #available(macOS 12.0, *) { bodies.upperBodyOnly = false }
      try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: direction, options: [:]).perform([bodies, faces])
      func box(_ r: CGRect, _ face: Bool) -> Box { Box(x: Double(r.midX), y: Double(1 - r.midY), w: Double(r.width), h: Double(r.height), face: face) }
      var found = (bodies.results ?? []).filter { $0.confidence > 0.4 }.map { box($0.boundingBox, false) }
      // A face says better where somebody looks at, and close faces have no body in the picture.
      for one in (faces.results ?? []).filter({ $0.confidence > 0.5 }) {
        let f = box(one.boundingBox, true)
        if let i = found.firstIndex(where: { abs($0.x - f.x) < $0.w * 0.5 && f.y > $0.y - $0.h * 0.6 && f.y < $0.y + $0.h * 0.1 }) { found[i].x = found[i].x * 0.35 + f.x * 0.65 }
        else { found.append(Box(x: f.x, y: f.y + f.h * 1.5, w: f.w * 2.4, h: f.h * 5, face: true)) }
      }
      let tiny = ProSmooth.tiny(buffer), cut = old.map { ProSmooth.other($0, tiny) } ?? true
      old = tiny
      // Always at the same distance in time, whatever the film has.
      let n = Int((time / step).rounded())
      while film.count < n, let last = film.last { film.append(Moment(time: Double(film.count) * step, boxes: last.boxes, cut: false)) }
      if film.count <= n { film.append(Moment(time: Double(film.count) * step, boxes: found, cut: cut)) }
      return progress(time / length)
    }
    return film
  }
}

// MARK: - Mehr davon

/// What a clip or a picture looks like, as numbers of a network that is part of macOS. Everything stays on this Mac.
final class ProPrint {
  private static let cache = NSCache<NSString, ProPrint>()
  private let prints: [VNFeaturePrintObservation]

  private init(_ prints: [VNFeaturePrintObservation]) { self.prints = prints }

  static func of(_ url: URL) -> ProPrint? {
    let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0, key = "\(url.path)|\(date)" as NSString
    if let old = cache.object(forKey: key) { return old }
    var pictures = [CGImage]()
    if ProKind.of(url) == .image {
      if let image = ProThumb.small(url, 360) { pictures = [image] }
    } else {
      let asset = AVURLAsset(url: url), maker = AVAssetImageGenerator(asset: asset), length = asset.duration.seconds
      maker.appliesPreferredTrackTransform = true
      maker.maximumSize = CGSize(width: 360, height: 360)
      guard length.isFinite, length > 0 else { return nil }
      // Any picture near by will do, that is much faster.
      let loose = CMTime(seconds: length / 8, preferredTimescale: 600)
      (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (loose, loose)
      for part in [0.2, 0.5, 0.8] { if let image = try? maker.copyCGImage(at: CMTime(seconds: length * part, preferredTimescale: 600), actualTime: nil) { pictures.append(image) } }
    }
    let prints = pictures.compactMap { image -> VNFeaturePrintObservation? in
      let order = VNGenerateImageFeaturePrintRequest()
      try? VNImageRequestHandler(cgImage: image, options: [:]).perform([order])
      return order.results?.first as? VNFeaturePrintObservation
    }
    guard !prints.isEmpty else { return nil }
    let new = ProPrint(prints)
    cache.setObject(new, forKey: key)
    return new
  }

  /// 0 is the same. Every picture of one looks for its best partner in the other.
  func far(_ other: ProPrint) -> Double {
    func way(_ a: [VNFeaturePrintObservation], _ b: [VNFeaturePrintObservation]) -> Double {
      let best = a.map { one in b.map { two -> Double in var d: Float = 0; return (try? one.computeDistance(&d, to: two)) == nil ? 99 : Double(d) }.min() ?? 99 }
      return best.reduce(0, +) / Double(max(1, best.count))
    }
    return (way(prints, other.prints) + way(other.prints, prints)) / 2
  }
}

// MARK: - Last frame

/// The very last picture of a film as a PNG, so that the next clip can go on from there.
enum ProLast {
  private static var busy = Set<URL>()

  /// I learns the intro that has just ended. 0 goes back to the start and waits there. S keeps the picture that is seen, together with Shift it is the last one of the film. The command key may be held down as well.
  /// What somebody has put on these keys himself stays.
  static func keys(_ all: inout [KeyMapping]) {
    for (key, action, own) in [("s", "screenshot", false), ("Meta+s", "screenshot", false), ("S", IINACommand.saveLastFrame.rawValue, true), ("Meta+S", IINACommand.saveLastFrame.rawValue, true),
                               ("0", IINACommand.backToStart.rawValue, true), ("KP0", IINACommand.backToStart.rawValue, true),
                               ("i", IINACommand.learnIntro.rawValue, true)] {
      let new = KeyMapping(rawKey: key, rawAction: action, isIINACommand: own, comment: "IINA Pro")
      if own { all.removeAll { $0.normalizedMpvKey == new.normalizedMpvKey && $0.action.first == "screenshot" } }
      if !all.contains(where: { $0.normalizedMpvKey == new.normalizedMpvKey }) { all.append(new) }
    }
  }

  /// "Last frame – titanic – 24.12.26-05.06h". A name may have 255 bytes.
  static func name(_ stem: String, _ date: Date = Date()) -> String {
    var short = stem
    while short.utf8.count > 190 { short.removeLast() }
    return "Last frame – " + short + " – " + ProMerge.stamp(date)
  }

  static func save(_ p: PlayerCore) {
    guard p.info.state.loaded, p.info.vid != 0, let url = p.info.currentURL, url.isFileURL else {
      p.sendOSD(.custom("There is no last frame here"))
      return
    }
    guard busy.insert(url).inserted else { return }
    let folder = URL(fileURLWithPath: NSString(string: Preference.string(for: .screenshotFolder) ?? "~/Desktop").expandingTildeInPath, isDirectory: true)
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { () -> (URL, CGImage) in
        let picture = try image(url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let title = name(url.deletingPathExtension().lastPathComponent)
        var target = folder.appendingPathComponent(title + ".png"), number = 2
        while FileManager.default.fileExists(atPath: target.path) { target = folder.appendingPathComponent("\(title) \(number).png"); number += 1 }
        guard let out = CGImageDestinationCreateWithURL(target as CFURL, "public.png" as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, picture, nil)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        return (target, picture)
      }
      DispatchQueue.main.async {
        busy.remove(url)
        guard case .success(let (file, picture)) = result else {
          p.sendOSD(.custom("The last frame could not be saved"))
          return
        }
        guard Preference.bool(for: .screenshotShowPreview) else { p.sendOSD(.custom("Last frame saved")); return }
        let small = NSImage(cgImage: picture, size: .zero), view = ScreenshootOSDView()
        view.setImage(small, size: small.size.shrink(toSize: NSSize(width: 300, height: 200)), fileURL: file)
        p.sendOSD(.custom("Last frame saved"), forcedTimeout: 5, accessoryView: view.view, context: view)
      }
    }
  }

  static func image(_ url: URL) throws -> CGImage {
    if let picture = try? apple(url) { return picture }
    // Everything else the way mpv reads it.
    var bytes: UnsafeMutablePointer<UInt8>?, width: Int32 = 0, height: Int32 = 0
    guard pro_last_picture(url.path, &bytes, &width, &height) == 0, let start = bytes else { throw CocoaError(.fileReadCorruptFile) }
    defer { free(start) }
    let w = Int(width), h = Int(height)
    guard let data = CFDataCreate(nil, start, w * h * 4), let source = CGDataProvider(data: data), let space = CGColorSpace(name: CGColorSpace.itur_709),
          let picture = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw CocoaError(.fileReadCorruptFile) }
    return picture
  }

  /// The length of a film says little about its last picture, so the end is read to see when it really comes.
  private static func apple(_ url: URL) throws -> CGImage {
    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard let track = asset.tracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
    let end = track.timeRange.end.seconds
    var last = -1.0
    for back in [1.0, 8.0, end + 1] where last < 0 {
      try ProTiny.read(asset, track, from: max(0, end - back), to: end + 0.1) { _, time in
        last = max(last, time)
        return true
      }
    }
    guard last >= 0 else { throw CocoaError(.fileReadCorruptFile) }
    let maker = AVAssetImageGenerator(asset: asset)
    maker.appliesPreferredTrackTransform = true
    maker.requestedTimeToleranceBefore = .zero
    maker.requestedTimeToleranceAfter = .zero
    for time in [last + 0.0005, last, last + 0.003] {
      var real = CMTime.zero
      if let picture = try? maker.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 60000), actualTime: &real), real.seconds > last - 0.002 { return picture }
    }
    throw CocoaError(.fileReadCorruptFile)
  }
}
