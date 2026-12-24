// Which times does the reader of the system give, with and without its options? And what does the player call the same picture?
import AVFoundation
setbuf(stdout, nil)
let folder = CommandLine.arguments[1]
func first(_ asset: AVURLAsset, _ settings: [String: Any]?, from: Double = 0, _ n: Int = 3) -> String {
  let track = asset.tracks(withMediaType: .video)[0]
  guard let reader = try? AVAssetReader(asset: asset) else { return "-" }
  let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
  output.alwaysCopiesSampleData = false
  reader.add(output)
  if from > 0 { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 90000), end: .positiveInfinity) }
  reader.startReading()
  var all = [(Double, Double)]()
  while all.count < 12, let one = output.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(one) > 0 { all.append((CMSampleBufferGetPresentationTimeStamp(one).seconds, CMSampleBufferGetOutputPresentationTimeStamp(one).seconds)) } }
  reader.cancelReading()
  return all.sorted { $0.0 < $1.0 }.prefix(n).map { String(format: "%.4f/%.4f", $0.0, $0.1) }.joined(separator: " ")
}
let bgra: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA], small = bgra.merging([kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 36]) { $1 }
for name in ["formate/lang.mp4", "formate/h264.mp4", "formate/hvc1.mp4", "effekte/kreis.mp4", "effekte/fahrt-vfr.mp4", "effekte/frau.mp4", "formate/prores.mov", "raster/r1890x1070.mp4"] {
  let url = URL(fileURLWithPath: folder + "/" + name)
  for precise in [false, true] {
    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: precise]), track = asset.tracks(withMediaType: .video)[0]
    print(name, precise ? "genau" : "normal", "Teile", track.segments.map { String(format: "%.4f>%.4f+%.4f", $0.timeMapping.source.start.seconds, $0.timeMapping.target.start.seconds, $0.timeMapping.target.duration.seconds) }.joined(separator: " "), String(format: "Anfang %.4f Dauer %.4f", track.timeRange.start.seconds, asset.duration.seconds))
    print("   roh", first(asset, nil), "| voll", first(asset, bgra), "| klein", first(asset, small), "| voll ab 1 s", first(asset, bgra, from: 1), "| klein ab 1 s", first(asset, small, from: 1))
  }
  // The picture at one second as the player and the picture maker see it.
  let asset = AVURLAsset(url: url), maker = AVAssetImageGenerator(asset: asset)
  (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
  for at in [0.0, 1.0] { var real = CMTime.invalid; _ = try? maker.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 90000), actualTime: &real); print(String(format: "   Bildmacher bei %.2f: %.4f", at, real.seconds)) }
}
