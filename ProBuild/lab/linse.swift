// Tries the graphics steps without the app.
import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Metal

let folder = CommandLine.arguments[1], out = CommandLine.arguments[2]
func load(_ name: String) -> CVPixelBuffer {
  let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: folder + "/" + name) as CFURL, nil)!, image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
  let buffer = ProGPU.buffer(image.width, image.height)!
  CVPixelBufferLockBaseAddress(buffer, [])
  let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  CVPixelBufferUnlockBaseAddress(buffer, [])
  return buffer
}
func save(_ buffer: CVPixelBuffer, _ name: String) {
  CVPixelBufferLockBaseAddress(buffer, .readOnly)
  let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
  let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
  let image = context.makeImage()!, to = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out + "/" + name + ".png") as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(to, image, nil)
  CGImageDestinationFinalize(to)
  CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
}
setbuf(stdout, nil)
var began = Date()
func took(_ what: String) { print(what, String(format: "%.1f ms", -began.timeIntervalSinceNow * 1000)); began = Date() }
guard let gpu = ProGPU.shared else { print("kein Grafikchip:", ProGPU.trouble); exit(1) }
took("Schritte übersetzt, " + gpu.device.name)
let brush = ProBrush(gpu)
for name in ProShader.steps.keys.sorted() where gpu.state(name, .rgba16Float) == nil { print("FEHLER: Schritt geht nicht:", name) }
took("alle Schritte vorbereitet")
let old = ProFrame(load("alt.png"), 0, gpu)!
for style in ProStyle.allCases {
  let size = CGSize(width: 960, height: 720), to = ProGPU.buffer(960, 720)!, sheet = gpu.sheet(to)!
  for round in 0..<3 {
    let work = gpu.queue.makeCommandBuffer()!
    brush.show(brush.look(style, old.sheet, seen: CGSize(width: 320, height: 240), out: size, seed: 1, work), sheet, work)
    work.commit(); work.waitUntilCompleted()
    if let error = work.error { print("FEHLER:", error) }
    took("\(style.rawValue) Runde \(round), Grafik \(String(format: "%.1f", (work.gpuEndTime - work.gpuStartTime) * 1000)) ms")
  }
  save(to, "look-" + style.rawValue)
}
// The picture between two pictures.
let a = ProFrame(load("a.png"), 0, gpu)!, b = ProFrame(load("b.png"), 1, gpu)!
do {
  // Writes a film of only these two pictures and looks for the middle.
  let file = URL(fileURLWithPath: out + "/zwei.mov"), writer = try AVAssetWriter(outputURL: file, fileType: .mov)
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: a.sheet.width, AVVideoHeightKey: a.sheet.height])
  let pen = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
  writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
  for (i, one) in [a, b, a, b].enumerated() { while !input.isReadyForMoreMediaData { usleep(1000) }; pen.append(one.buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10)) }
  input.markAsFinished(); let done = DispatchSemaphore(value: 0); writer.finishWriting { done.signal() }; done.wait()
  let asset = AVURLAsset(url: file), smooth = ProSmooth(asset, asset.tracks(withMediaType: .video)[0], gpu)
  smooth.start(at: 0)
  for _ in 0..<200 { if smooth.stock >= 2 { break }; usleep(50000) }
  if let (pair, part) = smooth.at(0.05) {
    let to = ProGPU.buffer(a.sheet.width, a.sheet.height)!, work = gpu.queue.makeCommandBuffer()!
    brush.draw("BETWEEN", gpu.sheet(to), [pair.a.sheet, pair.b.sheet, pair.forth, pair.back], work, SIMD4(part, 0.02, 0, 0))
    work.commit(); work.waitUntilCompleted(); print("Mitte: Anteil", part, "Schnitt", pair.cut, "Rechenzeit", smooth.effort); save(to, "look-mitte")
  } else { print("FEHLER: kein Paar") }
} catch { print("FEHLER:", error) }
/// Runs the film as if it were played and counts what is ready in time.
func watch(_ path: String, from: Double = 0, seconds: Double, lap: (Double, Double)? = nil, back: Double? = nil) {
  let asset = AVURLAsset(url: URL(fileURLWithPath: path))
  guard let track = asset.tracks(withMediaType: .video).first else { print("kein Bild:", path); return }
  let smooth = ProSmooth(asset, track, gpu)
  smooth.lap = lap
  smooth.hurry = true
  smooth.start(at: from)
  let map = track.segments.map { "\(String(format: "%.3f", $0.timeMapping.source.start.seconds))→\(String(format: "%.3f", $0.timeMapping.target.start.seconds))\($0.isEmpty ? " leer" : "")" }
  print("\(path.split(separator: "/").last ?? ""): \(track.nominalFrameRate) Bilder, kürzestes \(String(format: "%.4f", track.minFrameDuration.seconds)), Teile \(map), Anfang \(String(format: "%.4f", track.timeRange.start.seconds)), Länge \(String(format: "%.3f", asset.duration.seconds))")
  Thread.sleep(forTimeInterval: 1.5)
  let start = ProcessInfo.processInfo.systemUptime
  var good = 0, missed = [String](), cuts = 0, places = [Double](), parts = [Float](), wraps = [String](), old = -1.0
  while true {
    let gone = ProcessInfo.processInfo.systemUptime - start
    if gone > seconds { break }
    var t = from + gone
    if let (x, y) = lap, t >= y { t = x + (t - x).truncatingRemainder(dividingBy: y - x) }
    // Single steps backwards while it stood still, and nobody said so.
    if let back = back, gone > 0.8 { t -= back }
    if t > asset.duration.seconds { break }
    if let (pair, part) = smooth.at(t) {
      good += 1; if pair.cut { cuts += 1 }
      if places.last != pair.from { places.append(pair.from) }
      if parts.count < 8 { parts.append(part) }
      if pair.from < old - 0.01, wraps.count < 3 { wraps.append(String(format: "%.3f nach %.3f", old, pair.from)) }
      old = pair.from
    } else { missed.append(String(format: "%.2f", t)) }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0 / 60))
  }
  print("  rechtzeitig \(good), zu spät \(missed.count) \(missed.prefix(12)), Runden \(wraps), Schnitte \(cuts), Paare \(places.count), erste \(places.prefix(5).map { String(format: "%.3f", $0) }), Anteile \(parts.map { String(format: "%.2f", $0) }), Rechenzeit \(String(format: "%.0f", smooth.effort * 1000)) ms")
  smooth.close()
}
let formats = CommandLine.arguments[4]
for name in ["h264.mp4", "hvc1.mp4", "gedreht.mp4", "hdr-hlg.mp4", "prores.mov", "stumm.mp4"] { watch(formats + "/" + name, seconds: 1.5) }
watch(formats + "/lang.mp4", from: 2, seconds: 3, lap: (2, 3.1))
watch(formats + "/lang.mp4", from: 1.5, seconds: 3, lap: (2.013, 2.9))
watch(formats + "/lang.mp4", from: 2, seconds: 2.5, lap: (2, 2.3))
watch(formats + "/lang.mp4", from: 2, seconds: 2, lap: (2, 2.09))
watch(formats + "/h264.mp4", from: 3, seconds: 3, lap: (0, AVURLAsset(url: URL(fileURLWithPath: formats + "/h264.mp4")).duration.seconds))
watch(formats + "/lang.mp4", from: 3, seconds: 2.5, back: 0.4)
watch(formats + "/../effekte/fahrt-vfr.mp4", from: 0, seconds: 4, lap: (0.3, 2.4))
