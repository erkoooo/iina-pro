//
//  ProDepth.swift
//  IINA Pro
//
//  3D-Blick: a picture that stands still is seen a little from the side, wherever the mouse goes.
//

import AVFoundation
import Cocoa
import CoreML
import Metal
import QuartzCore

/// Guesses how far away everything is. "Depth Anything V2 Small" (Apache 2.0), in the version that Apple offers for the Mac.
final class ProDepth {
  private static let lock = NSLock()
  private static var loaded: ProDepth?, tried = false

  /// Loading takes a moment, never on the main thread.
  static func shared(_ gpu: ProGPU) -> ProDepth? {
    lock.lock()
    defer { lock.unlock() }
    if !tried { tried = true; loaded = ProDepth(gpu) }
    return loaded
  }

  private let model: MLModel, gpu: ProGPU, brush: ProBrush, input: String, size: (Int, Int), turn = NSLock()

  private init?(_ gpu: ProGPU) {
    guard let url = Bundle.main.url(forResource: "ProDepth", withExtension: "mlmodelc") else { return nil }
    let setup = MLModelConfiguration()
    setup.computeUnits = .all
    guard let model = try? MLModel(contentsOf: url, configuration: setup), let (name, about) = model.modelDescription.inputDescriptionsByName.first, let image = about.imageConstraint else { return nil }
    (self.model, self.gpu, input, size) = (model, gpu, name, (image.pixelsWide, image.pixelsHigh))
    brush = ProBrush(gpu)
  }

  /// 1 is near and 0 is far, as large as the picture but not larger than 1280. `turn` as it is written in the film.
  func map(_ picture: MTLTexture, lies: Int = 0, shape: CGFloat) -> MTLTexture? {
    turn.lock()
    defer { turn.unlock() }
    let (w, h) = size, wide = CGFloat(w) / CGFloat(h)
    // Up to a third may be stretched, the rest stays empty.
    let k = min(1.33, max(shape / wide, wide / shape)), near = shape >= wide ? shape / k : shape * k
    let place = near >= wide ? CGRect(x: 0, y: (1 - wide / near) / 2, width: 1, height: wide / near) : CGRect(x: (1 - near / wide) / 2, y: 0, width: near / wide, height: 1)
    guard let paper = ProGPU.buffer(w, h), let sheet = gpu.sheet(paper), let work = gpu.ahead.makeCommandBuffer() else { return nil }
    let k1 = SIMD4<Float>(Float(place.minX), Float(place.minY), Float(place.width), Float(place.height))
    brush.draw("FIT", sheet, [picture], work, SIMD4(Float(lies / 90), 0, 0, 0), k1)
    work.commit()
    work.waitUntilCompleted()
    guard let order = try? MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(pixelBuffer: paper)]), let out = try? model.prediction(from: order),
          let name = out.featureNames.first, let value = out.featureValue(for: name), let (numbers, dw, dh) = Self.numbers(value) else { return nil }
    // Only the part that belongs to the picture, from the nearest to the farthest.
    let x0 = Int(place.minX * CGFloat(dw)), y0 = Int(place.minY * CGFloat(dh)), pw = max(2, min(dw - x0, Int((place.width * CGFloat(dw)).rounded()))), ph = max(2, min(dh - y0, Int((place.height * CGFloat(dh)).rounded())))
    var part = [Float](repeating: 0, count: pw * ph)
    for y in 0..<ph { for x in 0..<pw { part[y * pw + x] = numbers[(y + y0) * dw + x + x0] } }
    let order2 = part.sorted(), low = order2[order2.count / 100], high = order2[order2.count * 99 / 100]
    guard high - low > 1e-6 else { return nil }
    for i in part.indices { part[i] = max(0, min(1, (part[i] - low) / (high - low))) }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: pw, height: ph, mipmapped: false)
    d.usage = .shaderRead
    guard let raw = gpu.device.makeTexture(descriptor: d) else { return nil }
    raw.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: part, bytesPerRow: pw * 4)
    // The network is coarse. The edges come from the picture itself.
    let c = min(1, 1280 / Double(max(picture.width, picture.height))), side = lies % 180 != 0
    let full = (max(8, Int(Double(side ? picture.height : picture.width) * c)), max(8, Int(Double(side ? picture.width : picture.height) * c)))
    guard let work = gpu.ahead.makeCommandBuffer(), let soft = gpu.sheet(pw, ph, .r16Float), let upright = brush.sheet("UP", full, .bgra8Unorm), let first = brush.sheet("DEPTH0", full, .r16Float), let result = gpu.sheet(full.0, full.1, .r16Float) else { return nil }
    brush.draw("HALF", soft, [raw], work)
    brush.show(picture, upright, turn: lies, work)
    brush.draw("DEPTH0", first, [soft, upright], work)
    brush.draw("DEPTH1", result, [first], work)
    work.commit()
    work.waitUntilCompleted()
    return result
  }

  private static func numbers(_ value: MLFeatureValue) -> ([Float], Int, Int)? {
    if let image = value.imageBufferValue {
      let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRow(image), kind = CVPixelBufferGetPixelFormatType(image)
      CVPixelBufferLockBaseAddress(image, .readOnly)
      defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
      guard let base = CVPixelBufferGetBaseAddress(image) else { return nil }
      var out = [Float](repeating: 0, count: w * h)
      for y in 0..<h {
        let line = base + y * row
        switch kind {
        case kCVPixelFormatType_OneComponent16Half: let p = line.assumingMemoryBound(to: UInt16.self); for x in 0..<w { out[y * w + x] = half(p[x]) }
        case kCVPixelFormatType_OneComponent32Float: let p = line.assumingMemoryBound(to: Float.self); for x in 0..<w { out[y * w + x] = p[x] }
        case kCVPixelFormatType_OneComponent8: let p = line.assumingMemoryBound(to: UInt8.self); for x in 0..<w { out[y * w + x] = Float(p[x]) / 255 }
        default: return nil
        }
      }
      return (out, w, h)
    }
    guard let list = value.multiArrayValue, list.shape.count >= 2 else { return nil }
    let h = list.shape[list.shape.count - 2].intValue, w = list.shape[list.shape.count - 1].intValue
    guard list.count == w * h else { return nil }
    return ((0..<list.count).map { list[$0].floatValue }, w, h)
  }

  /// Numbers with 16 bits, which not every Mac knows by itself.
  static func half(_ v: UInt16) -> Float {
    let sign: Float = v & 0x8000 == 0 ? 1 : -1, power = Int(v >> 10 & 31), rest = Float(v & 1023)
    if power == 0 { return sign * rest * 5.9604645e-08 }
    if power == 31 { return 0 }
    return sign * (1 + rest / 1024) * Float(sign: .plus, exponent: power - 15, significand: 1)
  }
}

/// Where the eye is. It follows the mouse softly.
struct ProGaze {
  private(set) var eye = SIMD2<Float>.zero
  /// The largest way to the side, as a part of the picture.
  static let reach: Float = 0.034

  /// `area` in the same coordinates as the mouse, with y upwards. Answers whether anything has moved.
  mutating func follow(_ mouse: NSPoint, _ area: NSRect, _ shape: Float) -> Bool {
    var goal = SIMD2<Float>.zero
    if area.width > 10, area.height > 10 {
      let x = Float((mouse.x - area.midX) / area.width * 2), y = Float((area.midY - mouse.y) / area.height * 2), far = max(abs(x), abs(y))
      // A little beside the picture it still looks there, further away it comes back to the middle.
      let pull = far < 1.15 ? 1 : max(0, 1 - (far - 1.15) * 2)
      goal = SIMD2(-max(-1, min(1, x)) * Self.reach * pull, -max(-1, min(1, y)) * Self.reach * 0.7 * shape * pull)
    }
    let gap = goal - eye
    guard abs(gap.x) + abs(gap.y) > 0.00006 else { return false }
    eye += gap * 0.14
    return true
  }
}

/// 3D-Blick over a film that stands still.
final class ProDepthView {
  private unowned let magic: ProMagic
  private var timer: Timer?, sheet: MTLTexture?, frame: ProFrame?, gaze = ProGaze(), busy = false, wait = 0

  init(_ magic: ProMagic) {
    self.magic = magic
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  func close() {
    timer?.invalidate()
    timer = nil
    magic.show(depth: nil, eye: .zero)
  }

  func moved() { wait = 6 }
  func jumped() { (sheet, frame, wait) = (nil, nil, 6); magic.show(depth: nil, eye: .zero) }

  private func tick() {
    guard let still = magic.still else {
      if sheet != nil { (sheet, frame) = (nil, nil) }
      return
    }
    if wait > 0 { wait -= 1; return }
    if frame !== still {
      guard !busy, let film = magic.player.engine.film else { return }
      busy = true
      let side = film.turn % 180 != 0, shape = side ? film.size.height / max(1, film.size.width) : film.size.width / max(1, film.size.height)
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let made = ProGPU.shared.flatMap { gpu in ProDepth.shared(gpu)?.map(still.sheet, lies: film.turn, shape: shape) }
        withExtendedLifetime(still) {}
        DispatchQueue.main.async {
          guard let self = self else { return }
          self.busy = false
          guard self.timer != nil else { return }
          if made == nil { self.magic.tell("3D-Blick geht auf diesem Mac nicht") }
          // The depth stands upright like the picture on the screen.
          (self.sheet, self.frame, self.gaze) = (made, still, ProGaze())
        }
      }
      return
    }
    guard let sheet = sheet, let window = magic.player.mainWindow.window, let view = window.contentView else { return }
    let area = window.convertToScreen(view.convert(view.bounds, to: nil))
    if gaze.follow(NSEvent.mouseLocation, area, Float(area.width / max(1, area.height))) { magic.show(depth: sheet, eye: gaze.eye) }
  }
}

// MARK: - 3D-Blick for pictures

/// The same for a single picture, drawn into a layer on top of it.
final class ProRelief {
  /// Made when it is needed first, and that is on the main thread.
  private(set) lazy var layer: CAMetalLayer = {
    let layer = CAMetalLayer()
    layer.device = gpu.device
    layer.pixelFormat = .bgra8Unorm
    layer.colorspace = space
    layer.isOpaque = true
    layer.contentsGravity = .resize
    return layer
  }()
  private let gpu: ProGPU, brush: ProBrush, film: ProFrame, depth: MTLTexture, space: CGColorSpace
  private var gaze = ProGaze(), pixels = CGSize.zero

  /// Never on the main thread.
  init?(_ image: CGImage, _ gpu: ProGPU) {
    let k = min(1, 3840 / Double(max(image.width, image.height))), w = max(2, Int(Double(image.width) * k)), h = max(2, Int(Double(image.height) * k))
    guard let buffer = ProGPU.buffer(w, h) else { return nil }
    CVPixelBufferLockBaseAddress(buffer, [])
    let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { CVPixelBufferUnlockBaseAddress(buffer, []); return nil }
    context.interpolationQuality = .high
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    guard let film = ProFrame(buffer, 0, gpu), let depth = ProDepth.shared(gpu)?.map(film.sheet, shape: CGFloat(w) / CGFloat(h)) else { return nil }
    (self.gpu, self.film, self.depth, self.space) = (gpu, film, depth, space)
    brush = ProBrush(gpu)
  }

  func resize(_ size: CGSize, _ scale: CGFloat) {
    let k = min(1, 3840 / max(1, max(size.width, size.height) * scale)), next = CGSize(width: max(2, (size.width * scale * k).rounded()), height: max(2, (size.height * scale * k).rounded()))
    guard next != pixels else { return }
    pixels = next
    layer.contentsScale = scale
    layer.drawableSize = next
    draw()
  }

  func look(_ mouse: NSPoint, _ area: NSRect) {
    if gaze.follow(mouse, area, Float(area.width / max(1, area.height))) { draw() }
  }

  private func draw() {
    guard pixels.width > 2, let paper = layer.nextDrawable(), let work = gpu.queue.makeCommandBuffer(), let to = brush.sheet("V", (Int(pixels.width), Int(pixels.height)), .bgra8Unorm) else { return }
    brush.draw("VIEW", to, [film.sheet, depth], work, SIMD4(gaze.eye.x, gaze.eye.y, 0.35, 0.955))
    brush.show(to, paper.texture, work)
    work.present(paper)
    work.commit()
  }
}
