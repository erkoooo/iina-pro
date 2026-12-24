//
//  ProFine.swift
//  IINA Pro
//
//  Up to four times as many pixels with a trained network: for saving in 4K, and for a film that stands still.
//

import CoreML
import CoreVideo
import Foundation
import Metal

/// "realesr-general-wdn-x4v3" of Real-ESRGAN by Xintao Wang (BSD 3-Clause). It has learned what blurred edges, hair and fabric look like when they are sharp.
/// It sees the picture in pieces of 512 x 512.
final class ProFine {
  static let side = 512
  /// What two neighbours both see at least. Near its edge a piece is not reliable.
  private static let rim = 20
  private static let lock = NSLock()
  private static var made: ProFine?, tried = false

  /// Loading takes a moment the first time, so never on the main thread. nil: this Mac can't do it.
  static func shared(_ gpu: ProGPU) -> ProFine? {
    lock.lock()
    defer { lock.unlock() }
    if !tried { (made, tried) = (ProFine(gpu), true) }
    return made
  }

  /// Whether it is there at all, without loading it.
  static var exists: Bool {
    guard #available(macOS 13.0, *) else { return false }
    return file != nil
  }
  private static var file: URL? { Bundle.main.url(forResource: "ProFein", withExtension: "mlmodelc") }

  private let model: MLModel, gpu: ProGPU, brush: ProBrush, busy = NSLock()

  private init?(_ gpu: ProGPU) {
    guard #available(macOS 13.0, *), let url = Self.file else { return nil }
    let setup = MLModelConfiguration()
    setup.computeUnits = .all
    guard let model = try? MLModel(contentsOf: url, configuration: setup) else { return nil }
    (self.model, self.gpu) = (model, gpu)
    brush = ProBrush(gpu)
  }

  /// Where the pieces begin, evenly spread, so that all of them lie inside of the picture.
  static func places(_ length: Int) -> [Int] {
    guard length > side else { return [0] }
    let free = length - side, step = side - 2 * rim, n = 1 + (free + step - 1) / step
    var all = [Int]()
    for i in 0..<n { all.append((i * free + (n - 1) / 2) / (n - 1)) }
    return all
  }

  /// Where one piece ends and the next one takes over, in the middle of what both of them see.
  static func cuts(_ places: [Int], _ length: Int) -> [Double] {
    var all = [0.0]
    for i in places.indices.dropFirst() { all.append(Double(places[i - 1] + places[i] + side) / 2) }
    all.append(Double(length))
    return all
  }

  /// Seconds for one piece on this Mac, measured the last time.
  static var pace: Double {
    get { let v = UserDefaults.standard.double(forKey: "ProFineTime"); return v > 0 ? v : 0.05 }
    set { UserDefaults.standard.set(newValue, forKey: "ProFineTime") }
  }

  /// `size`: what is wanted, in the direction of the file. `need`: the part that will be seen, 0 to 1, everything else is left out. `go` answers false to stop it.
  func enlarge(_ film: MTLTexture, _ size: (Int, Int), need: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), _ go: () -> Bool = { true }) -> MTLTexture? {
    busy.lock()
    defer { busy.unlock() }
    let w = min(size.0, film.width * 4), h = min(size.1, film.height * 4)
    let across = Self.places(film.width), down = Self.places(film.height), cutX = Self.cuts(across, film.width), cutY = Self.cuts(down, film.height)
    let kx = Double(w) / Double(film.width), ky = Double(h) / Double(film.height)
    let seen = CGRect(x: need.minX * CGFloat(w), y: need.minY * CGFloat(h), width: need.width * CGFloat(w), height: need.height * CGFloat(h))
    guard let paper = ProGPU.buffer(Self.side, Self.side), let piece = gpu.sheet(paper), let big = gpu.sheet(w, h, .bgra8Unorm) else { return nil }
    let began = ProcessInfo.processInfo.systemUptime, wide = SIMD2(Float(film.width), Float(film.height))
    var count = 0, last: MTLCommandBuffer?
    for (j, y) in down.enumerated() {
      for (i, x) in across.enumerated() {
        guard go() else { return nil }
        let left = Int((cutX[i] * kx).rounded()), right = Int((cutX[i + 1] * kx).rounded())
        let top = Int((cutY[j] * ky).rounded()), bottom = Int((cutY[j + 1] * ky).rounded())
        let area = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        guard right > left, bottom > top, area.intersects(seen) else { continue }
        let ok: Bool = autoreleasepool {
          guard let work = gpu.ahead.makeCommandBuffer() else { return false }
          brush.draw("TILE", piece, [film], work, .zero, SIMD4(Float(x), Float(y), 0, 0))
          work.commit()
          work.waitUntilCompleted()
          guard work.status == .completed, let order = try? MLDictionaryFeatureProvider(dictionary: ["src": MLFeatureValue(pixelBuffer: paper)]),
                let answer = (try? model.prediction(from: order))?.featureValue(for: "dst")?.imageBufferValue, let result = gpu.copy(answer), let lay = gpu.ahead.makeCommandBuffer() else { return false }
          brush.draw("LAY", big, [result], lay, .zero, SIMD4(Float(x), Float(y), wide.x, wide.y), only: MTLScissorRect(x: left, y: top, width: right - left, height: bottom - top))
          lay.addCompletedHandler { _ in withExtendedLifetime(answer) {} }
          lay.commit()
          last = lay
          count += 1
          return true
        }
        guard ok else { return nil }
      }
    }
    last?.waitUntilCompleted()
    guard last?.status == .completed else { return nil }
    let took = ProcessInfo.processInfo.systemUptime - began
    if count > 0 { Self.pace = 0.5 * Self.pace + 0.5 * took / Double(count) }
    return big
  }
}
