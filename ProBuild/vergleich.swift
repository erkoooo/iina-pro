// Says which pictures and sounds of a film are in another one, bit by bit.
import AVFoundation
func tones(_ url: URL, _ n: Int = 0) -> [Int16] {
  let a = AVURLAsset(url: url), all = a.tracks(withMediaType: .audio); guard all.count > n, let r = try? AVAssetReader(asset: a) else { return [] }
  let o = AVAssetReaderTrackOutput(track: all[n], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000]); r.add(o); r.startReading(); var out = [Int16]()
  while let s = o.copyNextSampleBuffer(), let b = CMSampleBufferGetDataBuffer(s) { var c = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(b) / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: c.count * 2, destination: &c); out += c }
  return out
}
func pictures(_ url: URL) -> [UInt64] {
  let a = AVURLAsset(url: url); guard let t = a.tracks(withMediaType: .video).first, let r = try? AVAssetReader(asset: a) else { return [] }
  let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]); r.add(o); r.startReading(); var all = [UInt64]()
  while let s = o.copyNextSampleBuffer() { guard let p = CMSampleBufferGetImageBuffer(s) else { continue }
    CVPixelBufferLockBaseAddress(p, .readOnly); var h: UInt64 = 1469598103934665603
    for n in 0..<2 { let b = CVPixelBufferGetBaseAddressOfPlane(p, n)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(p, n), w = CVPixelBufferGetWidth(p)
      for y in 0..<CVPixelBufferGetHeightOfPlane(p, n) { for x in 0..<w { h = (h ^ UInt64(b[y * row + x])) &* 1099511628211 } } }
    CVPixelBufferUnlockBaseAddress(p, .readOnly); all.append(h) }
  return all
}
let a = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }, old = pictures(a[0]), new = pictures(a[1])
var places = [Int](), line = "", foreign = 0
for h in new { let next = (places.last ?? -2) + 1; places.append(next >= 0 && next < old.count && old[next] == h ? next : old.firstIndex(of: h) ?? -1) }
let step = AVURLAsset(url: a[0]).tracks(withMediaType: .video).first.map { 1 / Double($0.nominalFrameRate) } ?? 0, x = tones(a[0]), y = tones(a[1]); var at = 0.0, worst = 0
while let f = places.first { var n = 1; while n < places.count, places[n] == f + n, f >= 0 { n += 1 }
  if f < 0 { foreign += 1 } else { line += " \(f)-\(f + n - 1)"; let i = Int((Double(f) * step * 48000).rounded()), j = Int((at * 48000).rounded())
    var sum = 0, all = 0, k = 2000; while k < Int(Double(n) * step * 48000) - 2000 { if i + k < x.count, j + k < y.count { sum += abs(Int(x[i + k]) - Int(y[j + k])); all += abs(Int(x[i + k])) }; k += 7 }; worst = max(worst, all > 0 ? sum * 100 / all : 0) }
  at += Double(n) * step; places.removeFirst(n) }
print("Bilder\(line) | fremd \(foreign) | Ton-Unterschied \(worst) % | Bild \(String(format: "%.2f", at)) s, Ton \(String(format: "%.2f", Double(y.count) / 48000)) s | Spuren \(AVURLAsset(url: a[1]).tracks.count)")
