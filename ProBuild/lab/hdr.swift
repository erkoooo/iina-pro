// What do the pictures of films with more light look like, depending on how they are asked for?
import AVFoundation
import CoreVideo
setbuf(stdout, nil)
let folder = CommandLine.arguments[1]
func half(_ v: UInt16) -> Double { let p = Int(v >> 10 & 31), r = Double(v & 1023); return p == 0 ? r * 5.96e-8 : (1 + r / 1024) * pow(2, Double(p - 15)) * (v & 0x8000 == 0 ? 1 : -1) }
func bars(_ b: CVPixelBuffer) -> String {
  CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
  let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), base = CVPixelBufferGetBaseAddress(b)!, kind = CVPixelBufferGetPixelFormatType(b)
  let text = (0..<12).map { i -> String in
    let x = Int((Double(i) + 0.5) / 12 * Double(w)), line = base + h / 5 * row
    switch kind {
    case kCVPixelFormatType_32BGRA: let p = line.assumingMemoryBound(to: UInt8.self) + x * 4; return "\(p[2]),\(p[1]),\(p[0])"
    case kCVPixelFormatType_ARGB2101010LEPacked: let v = line.assumingMemoryBound(to: UInt32.self)[x]; return [v >> 20 & 1023, v >> 10 & 1023, v & 1023].map { "\(Int(Double($0) / 1023 * 255 + 0.5))" }.joined(separator: ",")
    case kCVPixelFormatType_64RGBAHalf: let p = line.assumingMemoryBound(to: UInt16.self) + x * 4; return (0..<3).map { "\(Int(half(p[$0]) * 255 + 0.5))" }.joined(separator: ",")
    default: return "?"
    }
  }.joined(separator: " ")
  let notes = CVBufferCopyAttachments(b, .shouldPropagate) as? [String: Any] ?? [:]
  return text + " | " + ["CVImageBufferColorPrimaries", "CVImageBufferTransferFunction", "CVImageBufferYCbCrMatrix"].map { "\(notes[$0] ?? "-")" }.joined(separator: " ") + (CVPixelBufferGetIOSurface(b) == nil ? " ohne Surface" : "")
}
let normal: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
func ask(_ kind: OSType, _ plain: Bool) -> [String: Any] {
  var s: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kind, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
  if plain { s[AVVideoColorPropertiesKey] = normal }
  return s
}
let kinds: [(String, OSType, Bool)] = [("BGRA", kCVPixelFormatType_32BGRA, false), ("BGRA 709", kCVPixelFormatType_32BGRA, true), ("10 Bit", kCVPixelFormatType_ARGB2101010LEPacked, false), ("halb", kCVPixelFormatType_64RGBAHalf, false)]
for name in ["hdr-pq.mp4", "hdr-hlg.mp4", "farben.mp4"] {
  let asset = AVURLAsset(url: URL(fileURLWithPath: folder + "/" + name)), track = asset.tracks(withMediaType: .video)[0]
  print("==", name)
  for (what, kind, plain) in kinds {
    guard let reader = try? AVAssetReader(asset: asset) else { continue }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: ask(kind, plain))
    reader.add(output); reader.startReading()
    if let one = output.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(one) { print("Leser", what, bars(b)) } else { print("Leser", what, "nichts", reader.error ?? "") }
    reader.cancelReading()
  }
  for (what, kind, plain) in kinds {
    let item = AVPlayerItem(asset: asset), output = plain ? AVPlayerItemVideoOutput(outputSettings: ask(kind, true)) : AVPlayerItemVideoOutput(pixelBufferAttributes: ask(kind, false)), player = AVPlayer(playerItem: item)
    item.add(output)
    var got: CVPixelBuffer?
    for _ in 0..<60 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); if output.hasNewPixelBuffer(forItemTime: .zero) { got = output.copyPixelBuffer(forItemTime: .zero, itemTimeForDisplay: nil); if got != nil { break } } }
    print("Player", what, got.map(bars) ?? "nichts")
    player.replaceCurrentItem(with: nil)
  }
}
