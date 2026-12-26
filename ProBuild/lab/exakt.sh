# Cuts without encoding: the files go into the log, so that every single picture can be compared outside.
S=../Sources; mkdir -p /tmp/ex; cat > /tmp/ex/main.swift <<'M'
import AVFoundation
func pro_cut(_ a: String, _ b: String, _ c: [Double], _ n: Int32, _ t: (UnsafeMutableRawPointer?, Double) -> Int32, _ x: UnsafeMutableRawPointer) -> Int32 { -1 }
let out = URL(fileURLWithPath: "/tmp/ex")
let few = [ProSpan(a: 1.234, b: 2.5), ProSpan(a: 4.02, b: 4.3), ProSpan(a: 6.05, b: 8.11)]
func info(_ url: URL) {
  let m = AVMovie(url: url, options: nil)
  for t in m.tracks {
    print("   Spur", t.mediaType.rawValue, "Zeit", t.timeRange.start.seconds, t.timeRange.end.seconds, "Teile", t.segments.map { s in String(format: "%.4f+%.4f<-%@", s.timeMapping.target.start.seconds, s.timeMapping.target.duration.seconds, s.isEmpty ? "leer" : String(format: "%.4f", s.timeMapping.source.start.seconds)) }.joined(separator: " "))
    if t.mediaType == .video, let c = t.makeSampleCursor(presentationTimeStamp: CMTime(seconds: 1.234, preferredTimescale: 90000)) { print("   Bild bei 1.234:", c.presentationTimeStamp.seconds, c.currentSampleDuration.seconds, c.currentSampleSyncInfo.sampleIsFullSync.boolValue) }
  }
}
func pictures(_ url: URL) -> [UInt64] {
  let a = AVURLAsset(url: url); guard let t = a.tracks(withMediaType: .video).first, let r = try? AVAssetReader(asset: a) else { return [] }
  let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]); r.add(o); r.startReading(); var all = [UInt64]()
  while let s = o.copyNextSampleBuffer() { guard let p = CMSampleBufferGetImageBuffer(s) else { continue }
    CVPixelBufferLockBaseAddress(p, .readOnly); var h: UInt64 = 1469598103934665603
    for n in 0..<2 { let b = CVPixelBufferGetBaseAddressOfPlane(p, n)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(p, n), w = CVPixelBufferGetWidth(p)
      for y in 0..<CVPixelBufferGetHeightOfPlane(p, n) { for x in 0..<w { h = (h ^ UInt64(b[y * row + x])) &* 1099511628211 } } }
    CVPixelBufferUnlockBaseAddress(p, .readOnly); all.append(h) }
  print("   Leser:", all.count, r.status.rawValue, r.error?.localizedDescription ?? ""); return all
}
for name in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: name), stem = url.deletingPathExtension().lastPathComponent
  print("==", url.lastPathComponent); info(url)
  let old = pictures(url)
  do {
    let t0 = Date(), made = try ProExact.cut(url, few, out.appendingPathComponent("neu-" + stem), { _ in true })
    print("   neu:", made.lastPathComponent, String(format: "%.3f s", Date().timeIntervalSince(t0)), (try? FileManager.default.attributesOfItem(atPath: made.path)[.size]) ?? 0); info(made)
    let new = pictures(made); var places = new.map { h in old.firstIndex(of: h) ?? -1 }
    var line = ""; while let f = places.first { var n = 1; while n < places.count, places[n] == f + n, f >= 0 { n += 1 }; line += f < 0 ? " FREMD" : " \(f)-\(f + n - 1)"; places.removeFirst(n) }
    print("   Bilder aus dem Original:", line)
  } catch { print("   FEHLER:", error) }
}
M
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" $S/ProExact.swift /tmp/ex/main.swift -o /tmp/ex/tool 2>&1 | grep -E "error|warning: var" | head -20
/tmp/ex/tool exakt/a.mp4 exakt/b.mp4 exakt/c.mov ../formate/ton.m4a ../formate/ton.flac ../formate/prores.mov ../formate/zwei-ton.mp4 ../formate/av1.mp4 ../formate/vp9.mp4
for f in /tmp/ex/neu-[abc].* /tmp/ex/neu-ton.* /tmp/ex/neu-zwei-ton.*; do [ $(stat -f %z "$f") -lt 900000 ] && { echo "@@BIN $(basename "$f")"; base64 -b 4000 -i "$f"; echo "@@END"; }; done
nm -gU /dev/null >/dev/null 2>&1; true
