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
