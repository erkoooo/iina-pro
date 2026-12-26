# Cuts without encoding: the files go into the log, so that every single picture can be compared outside.
S=../Sources; mkdir -p /tmp/ex; cat > /tmp/ex/main.swift <<'M'
import AVFoundation
func pro_cut(_ a: String, _ b: String, _ c: [Double], _ n: Int32, _ t: (UnsafeMutableRawPointer?, Double) -> Int32, _ x: UnsafeMutableRawPointer) -> Int32 { -1 }
let out = URL(fileURLWithPath: "/tmp/ex")
let few = [ProSpan(a: 1.234, b: 2.5), ProSpan(a: 4.02, b: 4.3), ProSpan(a: 6.05, b: 8.11)]
func tones(_ url: URL, _ n: Int = 0) -> [Int16] {
  let a = AVURLAsset(url: url), all = a.tracks(withMediaType: .audio); guard all.count > n, let r = try? AVAssetReader(asset: a) else { return [] }
  let o = AVAssetReaderTrackOutput(track: all[n], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000]); r.add(o); r.startReading(); var out = [Int16]()
  while let s = o.copyNextSampleBuffer(), let b = CMSampleBufferGetDataBuffer(s) { var c = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(b) / 2); CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: c.count * 2, destination: &c); out += c }
  return out
}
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
    let step = AVURLAsset(url: url).tracks(withMediaType: .video).first.map { 1 / Double($0.nominalFrameRate) } ?? 0, x = tones(url), y = tones(made); var at = 0.0
    for part in line.split(separator: " ") where step > 0 && !x.isEmpty { let q = part.split(separator: "-").compactMap { Double($0) }; guard q.count == 2 else { continue }
      let long = (q[1] - q[0] + 1) * step, i = Int((q[0] * step * 48000).rounded()), j = Int((at * 48000).rounded()), n = Int(long * 48000); at += long
      var worst = 0, where_ = 0; for k in 0..<max(0, min(n, x.count - i, y.count - j)) { let d = abs(Int(x[i + k]) - Int(y[j + k])); if d > worst { worst = d; where_ = k } }
      print("   Ton zu", part, "größter Unterschied", worst, "bei", where_, "von", n) }
    print("   Ton gesamt", Double(y.count) / 48000, "Bild gesamt", at)
  } catch { print("   FEHLER:", error) }
}
M
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos12.0" $S/ProExact.swift $S/ProBoxes.swift /tmp/ex/main.swift -o /tmp/ex/tool 2>&1 | grep -E "error|warning: var" | head -20
/tmp/ex/tool exakt/a.mp4 exakt/b.mp4 exakt/c.mov ../formate/hvc1.mp4 ../formate/high10.mp4 ../formate/gedreht.mp4 ../formate/hdr-pq.mp4 ../formate/ton.m4a ../formate/ton.flac ../formate/prores.mov ../formate/zwei-ton.mp4 ../formate/av1.mp4 ../formate/vp9.mp4
# Once more: the cut film is cut again.
cp /tmp/ex/neu-a.mp4 /tmp/ex/zwei.mp4; /tmp/ex/tool /tmp/ex/zwei.mp4
for f in /tmp/ex/neu-ton.wav; do echo "@@BIN $(basename "$f")"; base64 -b 4000 -i "$f"; echo "@@END"; done
strings -a /dev/null; curl -sfL -m 60 https://iina.io/dylibs/universal/filelist.txt | grep -i avformat; curl -sfL -m 200 -o /tmp/avf "https://iina.io/dylibs/universal/$(curl -sfL -m 60 https://iina.io/dylibs/universal/filelist.txt | grep -m1 -i avformat)" && for m in matroska webm mp3 avi mpegts flac ogg adts wav mov; do strings -a /tmp/avf | grep -qx "$m" && echo "kennt $m"; done; nm -gU /tmp/avf 2>/dev/null | grep -c muxer; nm -a /tmp/avf 2>/dev/null | grep -E "_ff_(matroska|webm|mp3|avi|mpegts|flac|ogg|adts|wav|mov|mp4)_muxer" | awk '{print $NF}' | sort -u | tr '\n' ' '
