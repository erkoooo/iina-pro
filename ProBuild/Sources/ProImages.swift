//
//  ProImages.swift
//  IINA Pro
//
//  Looking at pictures, zoom, and the slide show with music.
//

import AVFoundation
import Cocoa
import ImageIO

// MARK: - Loading

final class ProPicture {
  let image: CGImage
  let source: CGImageSource?
  /// Seconds per frame, empty for a still picture.
  let delays: [Double]
  var size: CGSize { CGSize(width: image.width, height: image.height) }
  static let limit = 8192

  private static let cache: NSCache<NSString, ProPicture> = {
    let cache = NSCache<NSString, ProPicture>()
    cache.totalCostLimit = 600 * 1024 * 1024
    return cache
  }()

  private init(_ image: CGImage, _ source: CGImageSource?, _ delays: [Double]) {
    self.image = image
    self.source = source
    self.delays = delays
  }

  private static func key(_ url: URL) -> NSString {
    let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    return "\(url.path)|\(date?.timeIntervalSince1970 ?? 0)" as NSString
  }

  static func cached(_ url: URL) -> ProPicture? { cache.object(forKey: key(url)) }

  /// May take a moment, call it in the background.
  static func load(_ url: URL) -> ProPicture? {
    let name = key(url)
    if let done = cache.object(forKey: name) { return done }
    guard let picture = read(url) else { return nil }
    cache.setObject(picture, forKey: name, cost: picture.image.bytesPerRow * picture.image.height)
    return picture
  }

  private static func read(_ url: URL) -> ProPicture? {
    let now = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    if let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 {
      let count = CGImageSourceGetCount(source)
      let type = CGImageSourceGetType(source) as String? ?? ""
      let moving = ["com.compuserve.gif", "org.webmproject.webp", "public.png", "public.heics", "public.avis"].contains(type)
      if count > 1, moving, let first = CGImageSourceCreateImageAtIndex(source, 0, now) {
        return ProPicture(first, source, (0..<count).map { delay(source, $0) })
      }
      // Icon files contain the same picture in several sizes.
      var best = 0, most = 0.0, turned = false
      for i in 0..<(type.contains("ico") || type.contains("icns") ? count : 1) {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any] else { continue }
        let w = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let h = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        if i == 0 || w * h > most { best = i; most = w * h; turned = ((info[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) != 1 || max(w, h) > Double(limit) }
      }
      if !turned, let image = CGImageSourceCreateImageAtIndex(source, best, now) { return ProPicture(image, nil, []) }
      let fit = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                 kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: limit] as CFDictionary
      if let image = CGImageSourceCreateThumbnailAtIndex(source, best, fit) { return ProPicture(image, nil, []) }
    }
    return drawn(url, 2048, larger: true).map { ProPicture($0, nil, []) }
  }

  /// Drawings such as SVG have no fixed size.
  static func drawn(_ url: URL, _ pixels: CGFloat, larger: Bool = false) -> CGImage? {
    guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
    let wanted = pixels / max(image.size.width, image.size.height), scale = larger ? max(1, wanted) : wanted
    var rect = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
    guard let context = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let flat = image.cgImage(forProposedRect: &rect, context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else { return nil }
    context.draw(flat, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
    return context.makeImage()
  }

  private static func delay(_ source: CGImageSource, _ i: Int) -> Double {
    guard let info = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [String: Any] else { return 0.1 }
    for value in info.values {
      guard let part = value as? [String: Any] else { continue }
      for name in ["UnclampedDelayTime", "DelayTime"] {
        if let t = (part[name] as? NSNumber)?.doubleValue, t > 0 { return t < 0.011 ? 0.1 : t }
      }
    }
    return 0.1
  }

  func frame(_ i: Int) -> CGImage? {
    source.flatMap { CGImageSourceCreateImageAtIndex($0, i, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
  }
}

// MARK: - Transitions

/// What the Movie Maker of the 2000s could do and everybody used: straight, even, with hard edges.
enum ProEffect: String, CaseIterable {
  case blend, page, shatter, pixel, dissolve, spin, flip, heart, star, circle, board, blinds

  var title: String {
    switch self {
    case .blend: return "Crossfade"
    case .page: return "Page Curl"
    case .shatter: return "Shatter"
    case .pixel: return "Pixelate"
    case .dissolve: return "Dissolve"
    case .spin: return "Spin"
    case .flip: return "Flip"
    case .heart: return "Heart"
    case .star: return "Star"
    case .circle: return "Circle"
    case .board: return "Checkerboard"
    case .blinds: return "Blinds"
    }
  }

  /// Everything that needs calculation before the animation can start.
  func prepare(_ a: CGImage, _ b: CGImage) -> [CGImage] {
    switch self {
    case .pixel:
      let steps = [128, 80, 52, 34, 22, 14]
      return [a] + steps.compactMap { Self.coarse(a, $0) } + steps.reversed().compactMap { Self.coarse(b, $0) } + [b]
    case .dissolve: return Self.grains(Double(a.height) / Double(a.width))
    case .shatter: return Self.shards(Double(a.height) / Double(a.width)).compactMap { Self.piece(a, $0) }
    default: return []
    }
  }

  private static func coarse(_ image: CGImage, _ columns: Int) -> CGImage? {
    let rows = max(1, Int((Double(columns) * Double(image.height) / Double(image.width)).rounded()))
    guard let c = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    c.interpolationQuality = .medium
    c.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
    return c.makeImage()
  }

  /// Masks in which more and more small blocks are filled, in an order that looks like chance.
  private static func grains(_ ratio: Double) -> [CGImage] {
    let columns = 80, rows = max(8, Int((80 * ratio).rounded())), count = columns * rows, steps = 24
    var order = Array(0..<count), seed: UInt64 = 2006
    for i in stride(from: count - 1, to: 0, by: -1) {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      order.swapAt(i, Int((seed >> 33) % UInt64(i + 1)))
    }
    var dots = [UInt8](repeating: 0, count: count * 4), filled = 0
    var list = [CGImage]()
    for step in 1...steps {
      while filled < count * step / steps { dots[order[filled] * 4 + 3] = 255; filled += 1 }
      guard let data = CGDataProvider(data: Data(dots) as CFData),
            let image = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return [] }
      list.append(image)
    }
    return list
  }

  /// Crooked triangles that fill the picture. Everything between 0 and 1, always the same ones.
  private static func shards(_ ratio: Double) -> [[CGPoint]] {
    let columns = 8, rows = max(3, min(12, Int((8 * ratio).rounded())))
    var seed: UInt64 = 7
    func chance() -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Double(seed >> 33) / Double(UInt64(1) << 31) - 0.5
    }
    var points = [[CGPoint]]()
    for y in 0...rows {
      var line = [CGPoint]()
      for x in 0...columns {
        let dx = x == 0 || x == columns ? 0 : chance() * 0.7, dy = y == 0 || y == rows ? 0 : chance() * 0.7
        line.append(CGPoint(x: (Double(x) + dx) / Double(columns), y: (Double(y) + dy) / Double(rows)))
      }
      points.append(line)
    }
    var list = [[CGPoint]]()
    for y in 0..<rows {
      for x in 0..<columns {
        let p = points[y][x], q = points[y][x + 1], r = points[y + 1][x + 1], s = points[y + 1][x]
        if (x + y) % 2 == 0 { list.append([p, q, r]); list.append([p, r, s]) } else { list.append([p, q, s]); list.append([q, r, s]) }
      }
    }
    return list
  }

  private static func frame(_ shard: [CGPoint]) -> CGRect {
    let xs = shard.map { $0.x }, ys = shard.map { $0.y }
    return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
  }

  private static func piece(_ image: CGImage, _ shard: [CGPoint]) -> CGImage? {
    let w = CGFloat(image.width), h = CGFloat(image.height), f = frame(shard)
    guard let c = CGContext(data: nil, width: max(1, Int((f.width * w).rounded(.up))), height: max(1, Int((f.height * h).rounded(.up))), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.translateBy(x: -f.minX * w, y: -f.minY * h)
    c.beginPath()
    c.addLines(between: shard.map { CGPoint(x: $0.x * w, y: $0.y * h) })
    c.closePath()
    c.clip()
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return c.makeImage()
  }

  /// Builds the moving layers inside `stage`. The caller removes them afterwards.
  func run(_ stage: CALayer, _ from: CGImage, _ to: CGImage, _ extra: [CGImage], _ time: Double, done: @escaping () -> Void) {
    let box = stage.bounds, w = box.width, h = box.height, diagonal = hypot(w, h)
    let middle = CGPoint(x: box.midX, y: box.midY)
    func sheet(_ image: CGImage) -> CALayer {
      let layer = CALayer()
      layer.frame = box
      layer.contents = image
      layer.contentsGravity = .resize
      return layer
    }
    func move(_ layer: CALayer, _ path: String, _ values: [Any], delay: Double = 0, length: Double? = nil, times: [NSNumber]? = nil, steps: Bool = false) {
      let m = CAKeyframeAnimation(keyPath: path)
      m.values = values.map { value in (value as? CATransform3D).map { NSValue(caTransform3D: $0) } ?? value }
      m.keyTimes = times
      m.duration = length ?? time
      m.beginTime = CACurrentMediaTime() + delay
      m.timingFunction = CAMediaTimingFunction(name: .linear)
      if steps { m.calculationMode = .discrete }
      m.fillMode = .both
      m.isRemovedOnCompletion = false
      layer.add(m, forKey: path)
    }
    func even(_ count: Int) -> [NSNumber] { (0...count).map { NSNumber(value: Double($0) / Double(count)) } }
    let a = sheet(from), b = sheet(to)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock(done)

    func opening(_ path: CGPath, _ size: CGFloat) {
      let mask = CAShapeLayer()
      mask.path = path
      mask.position = middle
      b.mask = mask
      stage.addSublayer(a)
      stage.addSublayer(b)
      move(mask, "transform.scale", [0.001, size])
    }

    switch self {
    case .blend:
      stage.addSublayer(a)
      stage.addSublayer(b)
      move(b, "opacity", [0, 1])

    case .page:
      // The lower right corner is taken and pulled to the upper left.
      let lean = atan2(h, w) * 0.9, roll = max(40, diagonal * 0.09), long = diagonal * 3
      let mask = CALayer(), shade = CAGradientLayer(), tube = CAGradientLayer()
      mask.backgroundColor = CGColor(gray: 0, alpha: 1)
      mask.bounds = CGRect(x: 0, y: 0, width: diagonal * 2, height: long)
      mask.anchorPoint = CGPoint(x: 1, y: 0.5)
      mask.transform = CATransform3DMakeRotation(-lean, 0, 0, 1)
      a.mask = mask
      for layer in [shade, tube] {
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer.transform = mask.transform
      }
      shade.bounds = CGRect(x: 0, y: 0, width: roll * 2, height: long)
      shade.colors = [CGColor(gray: 0, alpha: 0.5), CGColor(gray: 0, alpha: 0)]
      tube.bounds = CGRect(x: 0, y: 0, width: roll, height: long)
      tube.colors = [0.5, 0.75, 1, 0.95, 0.7, 0.45].map { CGColor(gray: $0, alpha: 1) }
      let way = w * cos(lean) + h * sin(lean) + roll * 3
      let start = CGPoint(x: w + 1, y: 0), stop = CGPoint(x: w - cos(lean) * way, y: sin(lean) * way)
      [b, a, shade, tube].forEach { stage.addSublayer($0) }
      for layer in [mask, shade, tube] { move(layer, "position", [NSValue(point: start), NSValue(point: stop)]) }

    case .shatter:
      let shards = Self.shards(Double(from.height) / Double(from.width))
      stage.addSublayer(b)
      guard extra.count == shards.count else { stage.addSublayer(a); move(a, "opacity", [1, 0]); break }
      var view = CATransform3DIdentity
      view.m34 = -1 / (diagonal * 1.4)
      stage.sublayerTransform = view
      for (i, shard) in shards.enumerated() {
        let f = Self.frame(shard), part = CALayer()
        part.contents = extra[i]
        part.frame = CGRect(x: f.minX * w, y: f.minY * h, width: f.width * w, height: f.height * h)
        // In front of the new picture, also while it turns.
        part.zPosition = 1
        stage.addSublayer(part)
        let out = CGPoint(x: f.midX - 0.5, y: f.midY - 0.5), wild: CGFloat = CGFloat((i * 37) % 17) / 17 - 0.5, turn: CGFloat = 2.4 + CGFloat((i * 53) % 13) / 5
        let side: CGFloat = (out.x * 1.5 + wild * 0.5) * w, up: CGFloat = (out.y * 0.9 + 0.25) * h, fall: CGFloat = 1.7 * h, near: CGFloat = diagonal * 0.35
        let steps = (0...16).map { k -> CATransform3D in
          let t = CGFloat(k) / 16
          let y: CGFloat = up * t - fall * t * t
          let shift = CATransform3DMakeTranslation(side * t, y, near * t)
          return CATransform3DRotate(shift, turn * t, wild, out.x + 0.3, wild * 0.6 + 0.2)
        }
        move(part, "transform", steps)
      }

    case .pixel:
      a.magnificationFilter = .nearest
      stage.addSublayer(a)
      let frames = extra.count > 2 ? extra : [from, to]
      move(a, "contents", frames, times: even(frames.count), steps: true)

    case .dissolve:
      stage.addSublayer(a)
      stage.addSublayer(b)
      guard !extra.isEmpty else { move(b, "opacity", [0, 1]); break }
      let mask = CALayer()
      mask.frame = box
      mask.contentsGravity = .resize
      mask.magnificationFilter = .nearest
      b.mask = mask
      move(mask, "contents", extra, times: even(extra.count), steps: true)

    case .spin:
      stage.addSublayer(a)
      stage.addSublayer(b)
      move(b, "transform", (0...32).map { i -> CATransform3D in
        let t = CGFloat(i) / 32, s = max(0.001, t)
        return CATransform3DRotate(CATransform3DMakeScale(s, s, 1), -2 * .pi * (1 - t), 0, 0, 1)
      })

    case .flip:
      var view = CATransform3DIdentity
      view.m34 = -1 / (w * 2.5)
      stage.sublayerTransform = view
      for (layer, begin) in [(a, CGFloat(0)), (b, -CGFloat.pi)] {
        layer.isDoubleSided = false
        stage.addSublayer(layer)
        // Half a picture must not come out of the screen, so it goes back a little in the middle.
        move(layer, "transform", (0...32).map { i -> CATransform3D in
          let t = CGFloat(i) / 32
          return CATransform3DRotate(CATransform3DMakeTranslation(0, 0, -sin(t * .pi) * w * 0.5), begin + .pi * t, 0, 1, 0)
        })
      }

    case .heart:
      let path = CGMutablePath()
      path.move(to: CGPoint(x: 0, y: -1))
      path.addCurve(to: CGPoint(x: 0, y: 0.55), control1: CGPoint(x: -1.9, y: 0.35), control2: CGPoint(x: -0.75, y: 1.5))
      path.addCurve(to: CGPoint(x: 0, y: -1), control1: CGPoint(x: 0.75, y: 1.5), control2: CGPoint(x: 1.9, y: 0.35))
      path.closeSubpath()
      opening(path, diagonal / 2 / 0.4)

    case .star:
      let path = CGMutablePath()
      for i in 0..<10 {
        let r: CGFloat = i % 2 == 0 ? 1 : 0.4, t = CGFloat(i) * .pi / 5 + .pi / 2
        let p = CGPoint(x: cos(t) * r, y: sin(t) * r)
        i == 0 ? path.move(to: p) : path.addLine(to: p)
      }
      path.closeSubpath()
      opening(path, diagonal / 2 / 0.31)

    case .circle: opening(CGPath(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2), transform: nil), diagonal / 2)

    case .board:
      // First one half of the squares, then the other, each of them from left to right.
      let columns = 8, rows = max(3, Int((8 * h / w).rounded())), mask = CALayer()
      mask.frame = box
      let cw = w / CGFloat(columns), ch = h / CGFloat(rows)
      for y in 0..<rows {
        for x in 0..<columns {
          let cell = CALayer()
          cell.backgroundColor = CGColor(gray: 0, alpha: 1)
          cell.anchorPoint = CGPoint(x: 0, y: 0.5)
          cell.bounds = CGRect(x: 0, y: 0, width: cw + 1, height: ch + 1)
          cell.position = CGPoint(x: CGFloat(x) * cw - 0.5, y: (CGFloat(y) + 0.5) * ch)
          mask.addSublayer(cell)
          move(cell, "transform.scale.x", [0.001, 1], delay: (x + y) % 2 == 0 ? 0 : time / 2, length: time / 2)
        }
      }
      b.mask = mask
      stage.addSublayer(a)
      stage.addSublayer(b)

    case .blinds:
      let count = 8, step = h / CGFloat(count), mask = CALayer()
      mask.frame = box
      for i in 0..<count {
        let bar = CALayer()
        bar.backgroundColor = CGColor(gray: 0, alpha: 1)
        bar.anchorPoint = CGPoint(x: 0.5, y: 1)
        bar.bounds = CGRect(x: 0, y: 0, width: w, height: step + 1)
        bar.position = CGPoint(x: middle.x, y: h - CGFloat(i) * step + 0.5)
        mask.addSublayer(bar)
        move(bar, "transform.scale.y", [0.001, 1])
      }
      b.mask = mask
      stage.addSublayer(a)
      stage.addSublayer(b)
    }
    CATransaction.commit()
  }
}

// MARK: - Choices for the slide show

struct ProSong: Codable, Equatable {
  var path: String
  var on: Bool
  var url: URL { URL(fileURLWithPath: path) }
  var exists: Bool { FileManager.default.isReadableFile(atPath: path) }
}

enum ProShow {
  static let playable: Set<String> = ["mp3", "wav", "m4a", "aac", "aif", "aiff", "flac", "caf"]
  static let times: [Double] = [2, 3, 4, 6, 8, 10, 15]
  private static let store = UserDefaults.standard

  /// Empty means: any of them, by chance.
  static var effects: [ProEffect] {
    get { (store.stringArray(forKey: "ProShowEffects") ?? []).compactMap { ProEffect(rawValue: $0) } }
    set { store.set(newValue.map { $0.rawValue }, forKey: "ProShowEffects") }
  }
  /// 0 means: as long as the music.
  static var seconds: Double {
    get { store.object(forKey: "ProShowSeconds") as? Double ?? 4 }
    set { store.set(newValue, forKey: "ProShowSeconds") }
  }
  static var volume: Double {
    get { store.object(forKey: "ProShowVolume") as? Double ?? 0.8 }
    set { store.set(max(0, min(1, newValue)), forKey: "ProShowVolume") }
  }
  static var songs: [ProSong] {
    get { store.data(forKey: "ProShowSongs").flatMap { try? JSONDecoder().decode([ProSong].self, from: $0) } ?? [] }
    set {
      store.set(try? JSONEncoder().encode(newValue), forKey: "ProShowSongs")
      NotificationCenter.default.post(name: .proSongsChanged, object: nil)
    }
  }
  static var active: [ProSong] { songs.filter { $0.on && $0.exists } }

  static func add(_ urls: [URL]) {
    var list = songs
    for url in urls {
      if let i = list.firstIndex(where: { $0.path == url.path }) { list[i].on = true } else { list.append(ProSong(path: url.path, on: true)) }
    }
    songs = list
  }

  static func next(after last: ProEffect?) -> ProEffect {
    let pool = effects.isEmpty ? ProEffect.allCases : effects
    let fresh = pool.filter { $0 != last }
    return fresh.randomElement() ?? pool[0]
  }
}

extension Notification.Name {
  static let proSongsChanged = Notification.Name("ProSongsChanged")
}

/// Plays the chosen songs one after another and starts again after the last one.
final class ProMusic: NSObject, AVAudioPlayerDelegate {
  private var player: AVAudioPlayer?
  private var queue = [ProSong]()
  private var index = 0
  private var fading: AVAudioPlayer?

  static func length(_ songs: [ProSong]) -> Double {
    songs.reduce(0) { sum, song in sum + ((try? AVAudioPlayer(contentsOf: song.url))?.duration ?? 0) }
  }

  func play() {
    let wanted = ProShow.active
    if wanted == queue, let p = player { p.volume = 0; p.play(); p.setVolume(Float(ProShow.volume), fadeDuration: 0.4); return }
    let current = queue.indices.contains(index) ? queue[index].path : nil
    queue = wanted
    index = wanted.firstIndex { $0.path == current } ?? 0
    if current != nil, wanted.contains(where: { $0.path == current }), let p = player { if !p.isPlaying { p.play() }; return }
    leave()
    start(tries: queue.count)
  }

  private func start(tries: Int) {
    guard tries > 0, queue.indices.contains(index) else { return }
    if let p = try? AVAudioPlayer(contentsOf: queue[index].url) {
      p.delegate = self
      p.volume = Float(ProShow.volume)
      p.play()
      player = p
    } else {
      index = (index + 1) % queue.count
      start(tries: tries - 1)
    }
  }

  private func leave() {
    guard let p = player else { return }
    player = nil
    p.delegate = nil
    p.setVolume(0, fadeDuration: 0.6)
    fading = p
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
      p.stop()
      if self?.fading === p { self?.fading = nil }
    }
  }

  func pause() {
    guard let p = player, p.isPlaying else { return }
    p.setVolume(0, fadeDuration: 0.3)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
      // Started again in the meantime.
      if self?.player === p, p.volume == 0 { p.pause() }
    }
  }

  func stop() {
    leave()
    queue = []
    index = 0
  }

  func applyVolume() { player?.volume = Float(ProShow.volume) }

  func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
    guard p === player, !queue.isEmpty else { return }
    player = nil
    index = (index + 1) % queue.count
    start(tries: queue.count)
  }
}

// MARK: - The picture area

/// Holds only the moving layers and never takes the mouse.
private final class ProArt: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ProCanvas: NSView {
  weak var owner: ProImageWindow?
  private let art = ProArt()
  private let base = CALayer()
  private let picture = CALayer()
  private(set) var shown: ProPicture?
  private var frames: DispatchWorkItem?
  private let decoder = DispatchQueue(label: "local.iinapro.frames", qos: .userInitiated)
  private(set) var zoom: CGFloat = 1
  private var pan = CGPoint.zero
  private var grab: CGPoint?
  private var dragging = false
  private var area: NSTrackingArea?
  private var stage: CALayer?
  /// Free space at the bottom for the bar in full screen.
  var reserved: CGFloat = 0 {
    didSet {
      guard reserved != oldValue else { return }
      CATransaction.begin()
      CATransaction.setAnimationDuration(0.16)
      place()
      CATransaction.commit()
    }
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    base.backgroundColor = CGColor(gray: 0, alpha: 1)
    base.masksToBounds = true
    art.layer = base
    art.wantsLayer = true
    art.frame = bounds
    art.autoresizingMask = [.width, .height]
    addSubview(art)
    picture.contentsGravity = .resize
    picture.minificationFilter = .trilinear
    base.addSublayer(picture)
    registerForDraggedTypes([.fileURL])
  }
  required init?(coder: NSCoder) { return nil }

  override var acceptsFirstResponder: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func quiet(_ work: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    work()
    CATransaction.commit()
  }

  func show(_ next: ProPicture?) {
    frames?.cancel()
    frames = nil
    endTransition()
    dropView()
    shown = next
    zoom = 1
    pan = .zero
    quiet {
      picture.contents = next?.image
      place()
    }
    zoomed()
    if let next = next, next.delays.count > 1 { animate(next, 1) }
  }

  private func animate(_ p: ProPicture, _ i: Int) {
    let started = CACurrentMediaTime(), wait = p.delays[(i + p.delays.count - 1) % p.delays.count]
    let item = DispatchWorkItem { [weak self] in
      let image = p.frame(i % p.delays.count)
      let rest = max(0, wait - (CACurrentMediaTime() - started))
      DispatchQueue.main.asyncAfter(deadline: .now() + rest) {
        guard let self = self, self.shown === p, self.window?.isVisible == true else { return }
        if let image = image { self.quiet { self.picture.contents = image } }
        self.animate(p, (i + 1) % p.delays.count)
      }
    }
    frames = item
    decoder.async(execute: item)
  }

  /// The place of a picture at normal size.
  func fitted(_ size: CGSize) -> CGRect {
    let free = CGRect(x: 0, y: reserved, width: bounds.width, height: max(1, bounds.height - reserved))
    guard size.width > 0, size.height > 0 else { return free }
    let s = min(free.width / size.width, free.height / size.height)
    return CGRect(x: free.midX - size.width * s / 2, y: free.midY - size.height * s / 2, width: size.width * s, height: size.height * s)
  }

  private func place() {
    guard let shown = shown else { return }
    let fit = fitted(shown.size), w = fit.width * zoom, h = fit.height * zoom
    let mx = max(0, (w - bounds.width) / 2), my = max(0, (h - bounds.height) / 2)
    pan = CGPoint(x: max(-mx, min(mx, pan.x)), y: max(-my, min(my, pan.y)))
    picture.frame = CGRect(x: fit.midX - w / 2 + pan.x, y: fit.midY - h / 2 + pan.y, width: w, height: h)
    let pixel = w * (window?.backingScaleFactor ?? 2) / shown.size.width
    picture.magnificationFilter = pixel > 6 ? .nearest : .linear
    if let relief = relief {
      relief.layer.frame = picture.frame
      relief.resize(picture.frame.size, window?.backingScaleFactor ?? 2)
    }
  }

  // MARK: 3D-Blick

  private var relief: ProRelief?, watcher: Timer?, viewing = 0
  private(set) var hasView = false

  /// `done` tells whether it works. It belongs to this picture, the next one starts without it.
  func startView(_ done: @escaping (Bool) -> Void) {
    guard let shown = shown, !hasView else { return }
    hasView = true
    viewing += 1
    let mine = viewing
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let made = ProGPU.shared.flatMap { ProRelief(shown.image, $0) }
      DispatchQueue.main.async {
        guard let self = self, self.hasView, mine == self.viewing else { return }
        guard let made = made else { self.hasView = false; done(false); return }
        self.relief = made
        self.quiet { self.base.addSublayer(made.layer); self.place() }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
          guard let self = self, let window = self.window, window.isVisible else { return }
          self.relief?.look(NSEvent.mouseLocation, window.convertToScreen(self.convert(self.bounds, to: nil)))
        }
        RunLoop.main.add(timer, forMode: .common)
        self.watcher = timer
        done(true)
      }
    }
  }

  func dropView() {
    hasView = false
    watcher?.invalidate()
    watcher = nil
    guard let old = relief else { return }
    relief = nil
    quiet { old.layer.removeFromSuperlayer() }
  }

  override func layout() {
    super.layout()
    endTransition()
    quiet { place() }
  }

  /// Zooms so that the point under the mouse stays where it is.
  func zoom(to value: CGFloat, at point: CGPoint) {
    guard let shown = shown, stage == nil else { return }
    let next = max(1, min(40, value))
    let fit = fitted(shown.size), from = CGPoint(x: point.x - fit.midX, y: point.y - fit.midY), k = next / zoom
    pan = CGPoint(x: from.x - (from.x - pan.x) * k, y: from.y - (from.y - pan.y) * k)
    zoom = next
    if zoom < 1.001 { zoom = 1; pan = .zero }
    quiet { place() }
    zoomed()
  }

  func resetZoom() {
    zoom = 1
    pan = .zero
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.18)
    place()
    CATransaction.commit()
    zoomed()
  }

  private func zoomed() {
    window?.invalidateCursorRects(for: self)
    owner?.zoomed()
  }

  /// The upper edge. A zoomed picture moves with the mouse, the window moves when it is held here.
  static let edge: CGFloat = 46
  private var top: NSRect {
    guard zoom > 1, window?.styleMask.contains(.fullScreen) == false else { return .zero }
    let h = min(Self.edge, bounds.height * 0.3)
    return NSRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
  }

  override func resetCursorRects() {
    guard zoom > 1 else { return }
    addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - top.height), cursor: .openHand)
    if top.height > 0 { addCursorRect(top, cursor: .arrow) }
  }

  // MARK: Slide show

  /// Everything as it looks now, black border included.
  func compose(_ image: CGImage, _ size: CGSize, _ fit: CGRect) -> CGImage? {
    let scale = min(2, 2560 / max(1, size.width), 2560 / max(1, size.height))
    let w = Int(size.width * scale), h = Int(size.height * scale)
    guard w > 1, h > 1, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    c.setFillColor(gray: 0, alpha: 1)
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: fit.minX * scale, y: fit.minY * scale, width: fit.width * scale, height: fit.height * scale))
    return c.makeImage()
  }

  func transition(to next: ProPicture, _ effect: ProEffect, _ time: Double, done: @escaping () -> Void) {
    guard let old = shown, bounds.width > 1 else { show(next); done(); return }
    if zoom != 1 { resetZoom() }
    dropView()
    let size = bounds.size, a = fitted(old.size), b = fitted(next.size)
    let now = picture.contents
    let first = now.map { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : old.image } ?? old.image
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self else { return }
      let from = self.compose(first, size, a), to = self.compose(next.image, size, b)
      let extra = from.flatMap { f in to.map { effect.prepare(f, $0) } } ?? []
      DispatchQueue.main.async {
        guard self.shown === old else { return }
        guard let from = from, let to = to, self.bounds.size == size else { self.show(next); done(); return }
        // A slow machine may still be busy with the last change.
        self.endTransition()
        let stage = CALayer()
        stage.frame = self.bounds
        stage.backgroundColor = CGColor(gray: 0, alpha: 1)
        stage.masksToBounds = true
        self.stage = stage
        self.quiet { self.base.addSublayer(stage) }
        effect.run(stage, from, to, extra, time) { [weak self] in
          guard let self = self, self.stage === stage else { stage.removeFromSuperlayer(); return }
          self.stage = nil
          self.show(next)
          self.quiet { stage.removeFromSuperlayer() }
          done()
        }
      }
    }
  }

  func endTransition() {
    guard let old = stage else { return }
    stage = nil
    quiet { old.removeFromSuperlayer() }
  }
  var inTransition: Bool { stage != nil }

  // MARK: Mouse

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }
  override func mouseMoved(with event: NSEvent) { owner?.mouse(convert(event.locationInWindow, from: nil)) }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseExited(with event: NSEvent) { owner?.mouse(nil) }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 {
      if zoom > 1 { resetZoom() } else { owner?.toggleFull() }
      return
    }
    if top.contains(convert(event.locationInWindow, from: nil)) {
      grab = nil
      window?.performDrag(with: event)
      return
    }
    grab = convert(event.locationInWindow, from: nil)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start = grab else { return }
    let p = convert(event.locationInWindow, from: nil)
    if zoom > 1 {
      pan = CGPoint(x: pan.x + p.x - start.x, y: pan.y + p.y - start.y)
      grab = p
      quiet { place() }
    } else if hypot(p.x - start.x, p.y - start.y) > 3, window?.styleMask.contains(.fullScreen) == false {
      grab = nil
      window?.performDrag(with: event)
    }
  }
  override func mouseUp(with event: NSEvent) { grab = nil }

  override func scrollWheel(with event: NSEvent) {
    guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
    var d = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.006 : 0.12)
    if event.isDirectionInvertedFromDevice { d = -d }
    zoom(to: zoom * exp(max(-0.5, min(0.5, d))), at: convert(event.locationInWindow, from: nil))
  }
  override func magnify(with event: NSEvent) { zoom(to: zoom * (1 + event.magnification), at: convert(event.locationInWindow, from: nil)) }
  override func menu(for event: NSEvent) -> NSMenu? { owner?.context() }

  // MARK: Dropping files

  private func files(_ info: NSDraggingInfo) -> [URL] {
    info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let urls = files(sender)
    if ProDrop.pages(urls) != nil { ProDropHint.show(self, "Assign Prompt"); return .copy }
    let songs = urls.filter { ProKind.of($0) == .audio }
    if !songs.isEmpty { ProDropHint.show(self, songs.count == 1 ? "Music for the slide show" : "\(songs.count) songs for the slide show"); return .copy }
    return urls.contains { ProKind.of($0) != nil } ? .copy : []
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { ProDropHint.hide(self) }
  override func draggingEnded(_ sender: NSDraggingInfo) { ProDropHint.hide(self) }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    ProDropHint.hide(self)
    return owner?.dropped(files(sender)) ?? false
  }
}

// MARK: - Window

/// The strip at the upper edge of a zoomed picture, to hold and move the window.
private final class ProPictureEdge: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    NSGradient(colors: [NSColor(pro: 0x151937, 0.72), NSColor(pro: 0x2A3252, 0.86)])?.draw(in: bounds, angle: 90)
    NSColor(white: 1, alpha: 0.22).setFill()
    NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
  }
}

private final class ProPictureFrame: NSWindow {
  weak var owner: ProImageWindow?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.type == .keyDown, attachedSheet == nil, owner?.key(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }
  override func keyDown(with event: NSEvent) { if owner?.key(event) != true { super.keyDown(with: event) } }
  /// AppKit only closes a window whose red button can be seen, and here it is hidden most of the time.
  override func performClose(_ sender: Any?) {
    guard attachedSheet == nil else { return }
    // The way back from the full screen would show the window once more.
    if owner?.moving == true { leaving = true } else if styleMask.contains(.fullScreen) { leaving = true; toggleFullScreen(nil) } else { close() }
  }
  /// Closed in full screen: it goes as soon as the full screen is left.
  var leaving = false
  override func validateMenuItem(_ item: NSMenuItem) -> Bool {
    item.action == #selector(performClose(_:)) ? attachedSheet == nil : super.validateMenuItem(item)
  }
}

/// The name of the picture, only visible with the mouse at the upper edge.
private final class ProNameTag: NSView {
  var name = "" { didSet { needsDisplay = true } }
  static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
  func width(_ most: CGFloat) -> CGFloat { min(most, ceil((name as NSString).size(withAttributes: [.font: Self.font]).width) + 34) }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    let pill = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    NSColor(pro: 0x2A3252, 0.82).setFill()
    pill.fill()
    ProGlass.text(name, bounds.insetBy(dx: 14, dy: 0), Self.font, .white, .center)
  }
}

final class ProImageWindow: NSObject, NSWindowDelegate {
  private(set) static var all = [ProImageWindow]()
  static var active: ProImageWindow? { all.first { $0.window.isKeyWindow } }

  let window: NSWindow
  private let canvas = ProCanvas(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  private let tag = ProNameTag(), edge = ProPictureEdge()
  private let trouble = NSTextField(labelWithString: "")
  private var bar: ProBarHost!
  private var list: [URL]
  private var index = 0
  /// Several pictures chosen together stay among themselves, a single one brings its folder along.
  private var chosen: Bool
  private var request = 0
  private var reference: NSSize?
  private var first = true
  private var tagShown = false
  private var watch: DispatchSourceFileSystemObject?
  private var refreshing = 0
  // Slide show
  private(set) var playing = false
  private var timer: Timer?
  private var effect: ProEffect?
  private let music = ProMusic()
  private var stay = 4.0
  private var awake: NSObjectProtocol?
  private var observers = [NSObjectProtocol]()

  var current: URL? { list.indices.contains(index) ? list[index] : nil }

  /// `alone`: chosen together with other files, so the folder does not count.
  static func open(_ urls: [URL], alone: Bool = false) {
    let files = urls.map { $0.resolvingSymlinksInPath() }.filter { FileManager.default.isReadableFile(atPath: $0.path) }
    guard !files.isEmpty else { return }
    PlayerCore.playerCores.forEach { if $0.initialWindow?.loaded == true { $0.initialWindow.close() } }
    let chosen = alone || files.count > 1
    if !Preference.bool(for: .alwaysOpenInNewWindow), let old = all.last { old.replace(files, chosen); return }
    let item = ProImageWindow(files, chosen)
    all.append(item)
    item.begin()
  }

  private init(_ files: [URL], _ together: Bool) {
    list = files
    chosen = together
    let frame = ProPictureFrame(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window = frame
    super.init()
    frame.owner = self
    frame.delegate = self
    frame.isReleasedWhenClosed = false
    frame.titlebarAppearsTransparent = true
    frame.titleVisibility = .hidden
    frame.backgroundColor = .black
    frame.appearance = NSAppearance(named: .darkAqua)
    frame.collectionBehavior = [.managed, .fullScreenPrimary]
    frame.minSize = NSSize(width: 285, height: 160)
    frame.contentView = canvas
    canvas.owner = self
    edge.alphaValue = 0
    canvas.addSubview(edge)
    canvas.addSubview(tag)
    tag.isHidden = true
    trouble.textColor = NSColor(white: 1, alpha: 0.7)
    trouble.alignment = .center
    trouble.isHidden = true
    canvas.addSubview(trouble)
    buttons(false, animated: false)
    let host = ProBarHost(frame, images: true)
    bar = host
    host.fullscreen = { [weak frame] in frame?.styleMask.contains(.fullScreen) ?? false }
    host.ready = { [weak self] in self?.settled ?? false }
    host.border = { [weak self] in
      guard let c = self?.canvas, let p = c.shown, c.zoom == 1 else { return 0 }
      let size = p.size, s = min(c.bounds.width / size.width, c.bounds.height / size.height)
      return (c.bounds.height - size.height * s) / 2
    }
    host.reserve = { [weak self] height in self?.canvas.reserved = height }
    host.update = { [weak self] in self?.updateBar() }
    host.bar.act = { [weak self] part in self?.act(part) }
    host.bar.volume = { [weak self] value in self?.setVolume(value) }
    host.bar.context = {
      let menu = NSMenu()
      ProSkin.menu(menu)
      return menu
    }
    observers.append(NotificationCenter.default.addObserver(forName: .proSongsChanged, object: nil, queue: .main) { [weak self] _ in self?.songsChanged() })
  }

  private var settled = true
  /// On the way into the full screen or out of it. AppKit does nothing else until that is over.
  fileprivate var moving: Bool { !settled }
  private var leaving: Bool { (window as? ProPictureFrame)?.leaving == true }

  private func begin() {
    load(index, resize: true)
    readFolder()
  }

  private func replace(_ files: [URL], _ together: Bool) {
    stopShow()
    list = files
    chosen = together
    index = 0
    refreshing += 1
    watch?.cancel()
    watch = nil
    load(0, resize: true)
    readFolder()
    window.makeKeyAndOrderFront(nil)
  }

  // MARK: Folder

  private func readFolder() {
    guard !chosen, let url = current else { return }
    let root = url.deletingLastPathComponent()
    refreshing += 1
    let serial = refreshing
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let files = try? ProFolder.files(root, .image, check: {}), let sorted = try? ProFolder.ordered(files, in: root, check: {}) else { return }
      DispatchQueue.main.async {
        guard let self = self, serial == self.refreshing, !sorted.isEmpty else { return }
        let here = self.current?.path
        // The same file can be written in two ways, such as /tmp and /private/tmp.
        if let place = sorted.firstIndex(where: { $0.path == here }) ?? sorted.firstIndex(where: { $0.resolvingSymlinksInPath().path == here }) {
          self.list = sorted
          self.index = place
        } else {
          // The picture on screen was moved away or deleted.
          self.list = sorted
          self.index = min(self.index, sorted.count - 1)
          self.load(self.index)
        }
        self.preload()
      }
    }
    guard watch == nil else { return }
    let fd = Darwin.open(root.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
    source.setCancelHandler { Darwin.close(fd) }
    source.setEventHandler { [weak self] in
      guard let self = self else { return }
      self.refreshing += 1
      let serial = self.refreshing
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if serial == self.refreshing { self.readFolder() } }
    }
    watch = source
    source.resume()
  }

  func resort() { readFolder() }

  // MARK: Showing

  private func load(_ i: Int, resize: Bool = false, effect wanted: ProEffect? = nil, time: Double = 0, done: (() -> Void)? = nil) {
    guard list.indices.contains(i) else { return }
    index = i
    request += 1
    let serial = request, url = list[i]
    func finish(_ picture: ProPicture?) {
      guard serial == request else { return }
      trouble.isHidden = picture != nil
      trouble.stringValue = "“\(url.lastPathComponent)” can’t be opened."
      nameChanged()
      if let picture = picture, let wanted = wanted {
        canvas.transition(to: picture, wanted, time) { done?() }
      } else {
        canvas.show(picture)
        if let picture = picture, resize || !playing { fit(picture.size) }
        done?()
      }
      if first {
        first = false
        if picture == nil { window.center() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)
      }
      layoutTexts()
      preload()
    }
    if let ready = ProPicture.cached(url) { finish(ready); return }
    DispatchQueue.global(qos: .userInitiated).async {
      let picture = ProPicture.load(url)
      DispatchQueue.main.async { finish(picture) }
    }
  }

  private func preload() {
    let near = [index + 1, index - 1].map { ($0 + list.count) % max(1, list.count) }.filter { list.indices.contains($0) && $0 != index }.map { list[$0] }
    DispatchQueue.global(qos: .utility).async { near.forEach { _ = ProPicture.load($0) } }
  }

  private func nameChanged() {
    guard let url = current else { return }
    window.title = url.lastPathComponent
    window.representedURL = url
    window.standardWindowButton(.documentIconButton)?.isHidden = true
    tag.name = url.lastPathComponent
  }

  /// The window takes the shape of the picture and keeps its size as far as possible.
  private func fit(_ size: CGSize) {
    guard !window.styleMask.contains(.fullScreen), size.width > 0, size.height > 0 else { return }
    guard let area = (window.isVisible ? window.screen : nil)?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
    let ratio = size.width / size.height
    var next: NSSize
    if let ref = reference {
      let h = CGFloat(pro_height(Double(ref.width), Double(ref.height), Double(ratio)))
      next = NSSize(width: h * ratio, height: h)
    } else {
      let scale = NSScreen.main?.backingScaleFactor ?? 2
      next = NSSize(width: size.width / scale, height: size.height / scale)
      if max(next.width, next.height) < 480 { let k = 480 / max(next.width, next.height); next = NSSize(width: next.width * k, height: next.height * k) }
    }
    let k = min(1, area.width * 0.96 / next.width, (area.height - ProBarHost.need) / next.height)
    next = NSSize(width: max(285, (next.width * k).rounded()), height: max(160, (next.height * k).rounded()))
    if reference == nil { reference = next }
    let old = bar.home ?? window.frame
    var frame = NSRect(x: old.midX - next.width / 2, y: old.midY - next.height / 2, width: next.width, height: next.height)
    if !window.isVisible {
      frame.origin = NSPoint(x: area.midX - next.width / 2, y: area.minY + ProBarHost.need + (area.height - ProBarHost.need - next.height) / 2)
      let shift = CGFloat((Self.all.count - 1) % 6) * 24
      frame.origin.x += shift
      frame.origin.y -= shift
    }
    window.setFrame(frame.constrain(in: area), display: true)
  }

  private func layoutTexts() {
    let w = canvas.bounds.width, h = canvas.bounds.height
    let width = tag.width(max(80, w - 180))
    tag.frame = NSRect(x: (w - width) / 2, y: h - 38, width: width, height: 27)
    edge.frame = NSRect(x: 0, y: h - ProCanvas.edge, width: w, height: ProCanvas.edge)
    trouble.frame = NSRect(x: 10, y: h / 2 - 12, width: w - 20, height: 22)
  }

  private func buttons(_ on: Bool, animated: Bool = true) {
    let views = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = animated ? 0.15 : 0
      views.forEach { $0.animator().alphaValue = on ? 1 : 0 }
    }
  }

  private var edgeShown = false
  fileprivate func zoomed() {
    let on = tagShown && canvas.zoom > 1 && !window.styleMask.contains(.fullScreen)
    guard on != edgeShown else { return }
    edgeShown = on
    layoutTexts()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      edge.animator().alphaValue = on ? 1 : 0
    }
  }

  fileprivate func mouse(_ point: NSPoint?) {
    let on = point.map { $0.y > canvas.bounds.height - min(60, canvas.bounds.height * 0.3) } ?? false
    if on != tagShown {
      tagShown = on
      layoutTexts()
      tag.isHidden = false
      tag.alphaValue = on ? 0 : 1
      buttons(on)
      NSAnimationContext.runAnimationGroup({ context in
        context.duration = 0.15
        tag.animator().alphaValue = on ? 1 : 0
      }) { [weak self] in if self?.tagShown == false { self?.tag.isHidden = true } }
      zoomed()
    }
    if point != nil { bar.mouseMoved(); idle() }
  }

  private var idleTimer: Timer?
  private func idle() {
    idleTimer?.invalidate()
    guard window.styleMask.contains(.fullScreen) || playing else { return }
    idleTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
      guard let self = self, self.window.isKeyWindow, !self.bar.shown else { return }
      NSCursor.setHiddenUntilMouseMoves(true)
      if self.tagShown { self.mouse(nil) }
    }
  }

  // MARK: Moving on

  func step(_ by: Int) {
    guard list.count > 1 else { NSSound.beep(); return }
    let next = (index + by + list.count) % list.count
    load(next)
    if playing { schedule() }
  }

  private func updateBar() {
    var s = bar.bar.state
    s.playing = playing
    s.count = "\(index + 1) of \(list.count)"
    s.seconds = ProShow.seconds == 0 ? "Song" : "\(Int(ProShow.seconds)) s"
    s.music = !ProShow.active.isEmpty
    s.volume = ProShow.volume
    bar.bar.state = s
  }

  private func act(_ part: ProBarView.Part) {
    if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
    switch part {
    case .previous: step(-1)
    case .next: step(1)
    case .play: toggleShow()
    case .effect: chooseEffect()
    case .duration: chooseTime()
    case .music: chooseMusic()
    default: break
    }
  }

  private func chooseEffect() {
    bar.toggle(.effect, width: 178, rows: {
      let on = ProShow.effects
      return [ProPopup.Row(title: "Random", on: on.isEmpty)] + ProEffect.allCases.map { ProPopup.Row(title: $0.title, on: on.contains($0)) }
    }, pick: { i in
      guard i > 0 else { ProShow.effects = []; return true }
      let one = ProEffect.allCases[i - 1]
      var on = ProShow.effects
      if let place = on.firstIndex(of: one) { on.remove(at: place) } else { on.append(one) }
      ProShow.effects = on.count == ProEffect.allCases.count ? [] : on
      return false
    })
  }

  private func chooseTime() {
    let music = !ProShow.active.isEmpty
    bar.toggle(.duration, width: 200, rows: {
      ProShow.times.map { ProPopup.Row(title: "\(Int($0)) seconds", on: ProShow.seconds == $0) }
        + (music ? [ProPopup.Row(title: "As long as the song", on: ProShow.seconds == 0)] : [])
    }, pick: { [weak self] i in
      ProShow.seconds = i < ProShow.times.count ? ProShow.times[i] : 0
      if self?.playing == true { self?.measure(); self?.schedule() }
      return true
    })
  }

  private func chooseMusic() {
    bar.toggle(.music, width: 250, rows: {
      let songs = ProShow.songs
      return songs.map { ProPopup.Row(title: $0.url.lastPathComponent, on: $0.on && $0.exists, removable: true, faded: !$0.exists) }
        + (songs.isEmpty ? [] : [ProPopup.Row(title: "No music", on: !songs.contains { $0.on && $0.exists })])
        + [ProPopup.Row(title: "Add Songs …", add: true)]
    }, pick: { [weak self] i in
      var songs = ProShow.songs
      if i < songs.count {
        guard songs[i].exists else { NSSound.beep(); return false }
        songs[i].on.toggle()
        ProShow.songs = songs
        return false
      }
      if i == songs.count, !songs.isEmpty {
        ProShow.songs = songs.map { ProSong(path: $0.path, on: false) }
        return true
      }
      self?.addSongs()
      return true
    }, remove: { i in
      var songs = ProShow.songs
      guard songs.indices.contains(i) else { return }
      songs.remove(at: i)
      ProShow.songs = songs
    })
  }

  private func addSongs() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.message = "Songs for the slide show (MP3, WAV, M4A, AIFF, FLAC)"
    let order = ProPickOrder(panel)
    panel.beginSheetModal(for: window) { [weak self] answer in
      if answer == .OK { self?.take(order.result) }
    }
  }

  @discardableResult
  private func take(_ urls: [URL]) -> Bool {
    let good = urls.filter { ProShow.playable.contains($0.pathExtension.lowercased()) }
    guard !good.isEmpty else {
      ProToast.show("This format doesn’t work. Use MP3, WAV, M4A, AIFF or FLAC.", over: window, good: false)
      return false
    }
    ProShow.add(good)
    ProToast.show(good.count == 1 ? good[0].deletingPathExtension().lastPathComponent : "\(good.count) songs", over: window, icon: .note)
    return true
  }

  private func songsChanged() {
    guard playing else { return }
    if ProShow.active.isEmpty { music.stop() } else { music.play() }
    if ProShow.seconds == 0 { measure(); schedule() }
  }

  private func setVolume(_ value: Double) {
    ProShow.volume = value
    music.applyVolume()
  }

  // MARK: Slide show

  func toggleShow() { playing ? pauseShow() : startShow() }

  private func measure() {
    guard ProShow.seconds == 0 else { stay = ProShow.seconds; return }
    let total = ProMusic.length(ProShow.active)
    // Without a song there is nothing to follow.
    stay = total > 0 ? max(0.8, total / Double(max(1, list.count))) : 4
  }

  private func startShow() {
    guard list.count > 1 else {
      ProToast.show("There is only one image in this folder.", over: window, good: false)
      return
    }
    playing = true
    if canvas.zoom != 1 { canvas.resetZoom() }
    awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Slide Show")
    measure()
    music.play()
    schedule()
    updateBar()
  }

  private func schedule() {
    timer?.invalidate()
    let next = Timer(timeInterval: stay, repeats: false) { [weak self] _ in self?.advance() }
    RunLoop.main.add(next, forMode: .common)
    timer = next
  }

  private func advance() {
    guard playing, list.count > 1 else { return }
    // Hidden windows need no calculation.
    guard window.isVisible, !window.isMiniaturized, settled else { schedule(); return }
    let one = ProShow.next(after: effect)
    effect = one
    let length = min(1.5, stay * 0.6)
    // The next change is counted from here, so the music and the pictures stay together.
    schedule()
    load((index + 1) % list.count, effect: one, time: length)
  }

  private func pauseShow() {
    playing = false
    timer?.invalidate()
    timer = nil
    music.pause()
    if let token = awake { ProcessInfo.processInfo.endActivity(token) }
    awake = nil
    updateBar()
  }

  private func stopShow() {
    if playing { pauseShow() }
    music.stop()
  }

  // MARK: Keys

  /// The bar is a window of its own and must be gone before macOS moves this one to another space.
  fileprivate func toggleFull() {
    guard settled else { return }
    bar.hideNow()
    window.toggleFullScreen(nil)
  }

  fileprivate func key(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let text = event.charactersIgnoringModifiers?.lowercased() ?? ""
    let middle = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
    if let digit = ProSort.digit(event) {
      if !event.isARepeat { ProFiles.shared.sort(digit) }
      return true
    }
    if flags.isEmpty || flags == .shift {
      switch event.keyCode {
      case 123: step(-1); return true
      case 124: step(1); return true
      case 126: setVolume(ProShow.volume + 0.05); if playing { volumeNote() }; return true
      case 125: setVolume(ProShow.volume - 0.05); if playing { volumeNote() }; return true
      case 49: if !event.isARepeat { toggleShow() }; return true
      case 53:
        if playing { pauseShow(); return true }
        if canvas.zoom > 1 { canvas.resetZoom(); return true }
        if window.styleMask.contains(.fullScreen) { toggleFull() }
        return true
      default: break
      }
      switch text {
      case "f": if !event.isARepeat { toggleFull() }; return true
      case "+", "=": canvas.zoom(to: canvas.zoom * 1.25, at: middle); return true
      case "-": canvas.zoom(to: canvas.zoom / 1.25, at: middle); return true
      case "0": canvas.resetZoom(); return true
      case "r" where flags.isEmpty && ProTool.redKey.on: if !event.isARepeat { ProRed.tag() }; return true
      default: return false
      }
    }
    if flags == [.command, .control], text == "f" { if !event.isARepeat { toggleFull() }; return true }
    guard flags == .command else { return false }
    if event.keyCode == 51 { if !event.isARepeat { trash() }; return true }
    switch text {
    case "w": window.performClose(nil); return true
    case "c": copyPicture(); return true
    case "g": gallery(); return true
    case "+", "=": canvas.zoom(to: canvas.zoom * 1.25, at: middle); return true
    case "-": canvas.zoom(to: canvas.zoom / 1.25, at: middle); return true
    case "0": canvas.resetZoom(); return true
    default: return false
    }
  }

  private func volumeNote() { ProToast.show("Volume \(Int((ProShow.volume * 100).rounded())) %", over: window, icon: .note, time: 0.8) }

  // MARK: Files

  var hasView: Bool { canvas.hasView }

  func toggleView() {
    if canvas.hasView { canvas.dropView(); ProToast.show("3D view off", over: window, time: 1); return }
    if playing { pauseShow() }
    canvas.startView { [weak self] good in
      guard let self = self else { return }
      ProToast.show(good ? "3D view: move the mouse" : "3D view doesn’t work on this Mac", over: self.window, good: good, time: 1.6)
    }
  }

  func context() -> NSMenu {
    let menu = NSMenu()
    guard let url = current else { return menu }
    ProPrompts.shared.fill(menu, url)
    menu.addItem(.separator())
    ProMagicMenu.add(menu, "3D View", on: hasView) { [weak self] in self?.toggleView() }
    ProMagicMenu.add(menu, "More Like This") { ProKin.open(url, .image) }
    menu.addItem(.separator())
    for (title, action) in [("Copy", #selector(copyPicture)), ("Show in Finder", #selector(reveal)), ("Move to Trash", #selector(trash))] {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    return menu
  }

  @objc func reveal() { if let url = current { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
  @objc private func gallery() { if let url = current { ProGallery.open(url.deletingLastPathComponent(), player: PlayerCore.active, kind: .image) } }

  /// As a file for Finder and the browser, as a picture for everything else.
  @objc private func copyPicture() {
    guard let url = current else { return }
    let board = NSPasteboard.general
    board.clearContents()
    board.writeObjects([url as NSURL])
    if let picture = canvas.shown?.image, let data = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) {
      board.setData(data, forType: .png)
    }
    ProToast.show("Copied", over: window, time: 0.8)
  }

  @objc func trash() {
    guard let url = current, window.attachedSheet == nil else { return }
    do {
      try ProFiles.shared.discard(url, window)
      left(url)
    } catch { NSApp.presentError(error) }
  }

  /// The file is no longer at its place.
  func left(_ url: URL) {
    guard let i = list.firstIndex(of: url) else { return }
    list.remove(at: i)
    guard !list.isEmpty else { window.close(); return }
    if i < index { index -= 1 } else if i == index { load(min(i, list.count - 1)) }
    if playing, list.count < 2 { pauseShow() }
  }

  var place: Int { index }
  var count: Int { list.count }

  /// A picture that was sorted away by mistake.
  func back(_ url: URL, _ at: Int, show: Bool) {
    let i = list.firstIndex(of: url) ?? max(0, min(at, list.count))
    if !list.contains(url) {
      list.insert(url, at: i)
      if i <= index { index += 1 }
    }
    if show { load(i) }
  }

  func renamed(_ old: URL, _ new: URL) {
    if let i = list.firstIndex(of: old) { list[i] = new }
    nameChanged()
    layoutTexts()
  }

  fileprivate func dropped(_ urls: [URL]) -> Bool {
    if let pages = ProDrop.pages(urls), let url = current {
      ProPrompts.shared.assign(pages, to: [url], over: window)
      return true
    }
    let songs = urls.filter { ProKind.of($0) == .audio }
    if !songs.isEmpty { return take(songs) }
    let good = urls.filter { ProKind.of($0) != nil }
    guard !good.isEmpty else { return false }
    _ = PlayerCore.openURLs(good)
    return true
  }

  // MARK: Window events

  func windowDidEndLiveResize(_ notification: Notification) { if !window.styleMask.contains(.fullScreen) { reference = window.frame.size } }
  func windowDidResize(_ notification: Notification) { layoutTexts() }
  /// The Dock never comes up over a picture.
  func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
    [.fullScreen, .autoHideMenuBar, .hideDock]
  }
  func windowWillEnterFullScreen(_ notification: Notification) { settled = false; bar.hideNow() }
  func windowDidEnterFullScreen(_ notification: Notification) {
    settled = true
    layoutTexts()
    idle()
    if leaving { DispatchQueue.main.async { self.window.toggleFullScreen(nil) } }
  }
  func windowWillExitFullScreen(_ notification: Notification) {
    settled = false
    bar.hideNow()
    if leaving { stopShow(); window.alphaValue = 0 }
  }
  func windowDidExitFullScreen(_ notification: Notification) {
    if leaving { window.close(); return }
    settled = true
    if let size = canvas.shown?.size { fit(size) }
    layoutTexts()
  }
  func windowDidFailToEnterFullScreen(_ window: NSWindow) { settled = true; if leaving { window.close() } }
  func windowDidFailToExitFullScreen(_ window: NSWindow) { settled = true; (window as? ProPictureFrame)?.leaving = false }
  func windowWillMiniaturize(_ notification: Notification) { bar.hideNow() }

  func windowWillClose(_ notification: Notification) {
    stopShow()
    bar.hideNow()
    watch?.cancel()
    watch = nil
    refreshing += 1
    request += 1
    idleTimer?.invalidate()
    canvas.show(nil)
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers = []
    Self.all.removeAll { $0 === self }
  }
}
