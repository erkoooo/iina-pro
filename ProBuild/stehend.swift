// Cuts recordings whose pictures stay for a long time and asks AVFoundation what is shown. Every picture carries its number in twelve fields.
import AVFoundation

struct ProScene: Equatable {
  var a: Double, b: Double
  var length: Double { b - a }
}

func number(_ g: AVAssetImageGenerator, _ t: Double) -> Int {
  guard let i = try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600_000), actualTime: nil) else { return -1 }
  let w = 192, h = 96
  var p = [UInt8](repeating: 0, count: w * h)
  let c = CGContext(data: &p, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
  c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
  return (0..<12).reduce(0) { $0 + (p[(($1 / 6) * 48 + 24) * w + ($1 % 6) * 32 + 16] > 115 ? 1 << $1 : 0) }
}
func reader(_ u: URL) -> AVAssetImageGenerator {
  let g = AVAssetImageGenerator(asset: AVURLAsset(url: u, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
  g.requestedTimeToleranceBefore = .zero
  g.requestedTimeToleranceAfter = .zero
  return g
}

@main struct Main {
  static func main() throws {
    var bad = 0
    for name in CommandLine.arguments.dropFirst() {
      let url = URL(fileURLWithPath: name), long = AVURLAsset(url: url).duration.seconds, old = reader(url), until = (AVURLAsset(url: url).tracks(withMediaType: .video).first?.timeRange.end.seconds ?? long) - 0.02
      for parts in [[0.3], [0.1, 0.2, 0.5, 0.6], [0.05, 0.08, 0.2, 0.3, 0.35, 0.4, 0.8, 0.95], [0.02, 0.03, 0.31, 0.34, 0.345, 0.38, 0.52, 0.545, 0.7, 1]] {
        let n = parts.count == 1 ? [parts[0], parts[0] + 5 / long] : parts, list = stride(from: 0, to: n.count, by: 2).map { ProScene(a: n[$0] * long, b: n[$0 + 1] * long) }
        for near in [false, true] {
          let made = try ProBoxes(url).cut(list, near: near, FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { _ in true }
          let asset = AVURLAsset(url: made), new = reader(made), should = list.reduce(0) { $0 + $1.length }, sound = asset.tracks(withMediaType: .audio).first?.timeRange.duration.seconds ?? 0
          var wrong = [String](), at = 0.0, slack = 0.24 * Double(list.count)
          if abs(asset.duration.seconds - should) > 0.1 + 0.2 * Double(list.count) || abs(sound - asset.duration.seconds) > 0.1 { wrong.append("Länge \(asset.duration.seconds) \(sound) statt \(should)") }
          slack = min(slack, 0.6)
          for part in list {
            var x = part.a + 0.25
            while x < part.b - 0.25 {
              let v = number(new, at + x - part.a), low = number(old, min(max(0, x - slack), until)), last = number(old, x + slack), high = last < 0 ? 4095 : last
              if v < low || v > high { wrong.append(String(format: "bei %.2f: %d statt %d bis %d", x, v, low, high)) }
              x += 0.3
            }
            at += part.length
          }
          print(wrong.isEmpty ? "GUT:" : "FEHLER:", url.lastPathComponent, list.count, "Szenen,", String(format: "%.2f s statt %.2f s", asset.duration.seconds, should), wrong.prefix(3).joined(separator: "; "))
          bad += wrong.isEmpty ? 0 : 1
          try? FileManager.default.removeItem(at: made)
        }
      }
    }
    exit(bad == 0 ? 0 : 1)
  }
}
