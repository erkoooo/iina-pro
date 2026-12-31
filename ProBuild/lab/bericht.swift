import AVFoundation
// The same steps as Crop & Cut (`ProCutter.free`) and the joining of clips. The new files go into the log and are measured outside.
func intervals(_ picture: AVAssetTrack, _ sound: AVAssetTrack?, _ spans: [(Double, Double)]) throws -> AVMutableComposition {
  func time(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 60000) }
  let out = AVMutableComposition(), film = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
  let tone = sound == nil ? nil : out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
  var cursor = CMTime.zero
  for span in spans {
    let range = CMTimeRange(start: time(span.0), end: time(span.1)).intersection(picture.timeRange)
    guard range.duration.seconds > 0 else { continue }
    try film.insertTimeRange(range, of: picture, at: cursor)
    if let sound = sound {
      let part = range.intersection(sound.timeRange)
      if part.duration.seconds > 0 { try tone?.insertTimeRange(part, of: sound, at: cursor + (part.start - range.start)) }
    }
    cursor = cursor + range.duration
  }
  film.preferredTransform = picture.preferredTransform
  return out
}
func crop(_ url: URL, _ spans: [(Double, Double)]?, side: Int, _ stem: String, _ folder: URL) throws -> ProTask {
  let asset = AVURLAsset(url: url), track = asset.tracks(withMediaType: .video).first!, cut = try intervals(track, asset.tracks(withMediaType: .audio).first, spans ?? [(0, asset.duration.seconds)])
  let box = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized, edit = AVMutableVideoComposition()
  edit.renderSize = CGSize(width: box.width - CGFloat(2 * side), height: box.height)
  edit.frameDuration = track.minFrameDuration.seconds > 0 && track.minFrameDuration.seconds.isFinite ? track.minFrameDuration : CMTime(value: 1, timescale: 30)
  print("   Takt", edit.frameDuration.seconds, "mittlere Bildrate", track.nominalFrameRate)
  let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: cut.tracks(withMediaType: .video)[0])
  layer.setTransform(track.preferredTransform.concatenating(CGAffineTransform(translationX: -box.minX - CGFloat(side), y: -box.minY)), at: .zero)
  let whole = AVMutableVideoCompositionInstruction()
  whole.timeRange = CMTimeRange(start: .zero, duration: cut.duration)
  whole.layerInstructions = [layer]
  edit.instructions = [whole]
  return try ProJob(cut, edit: edit, stem: stem, folder: folder)
}
@main struct Main {
  static func main() throws {
    let from = URL(fileURLWithPath: CommandLine.arguments[1]), more = URL(fileURLWithPath: CommandLine.arguments[2]), out = URL(fileURLWithPath: CommandLine.arguments[3])
    func go(_ name: String, _ make: () throws -> ProTask) {
      print("==", name)
      do {
        let job = try make(), start = Date()
        var result: Result<URL, Error>?
        job.start(progress: { _ in }) { result = $0 }
        while result == nil, Date().timeIntervalSince(start) < 300 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        if case .success(let url)? = result { print("   ", url.lastPathComponent, (job as? ProMerge).map { "Bild kopiert: \($0.copied) Ton kopiert: \($0.copiedSound)" } ?? "") } else { print("    FEHLER", result as Any) }
      } catch { print("    FEHLER", error) }
    }
    func merge(_ name: String, _ list: [String]) { go(name) { ProMerge(list.map { FileManager.default.fileExists(atPath: from.appendingPathComponent($0).path) ? from.appendingPathComponent($0) : more.appendingPathComponent($0) }, stem: name, folder: out) } }
    merge("join-gleich", ["s24.mp4", "s24.mp4", "s24.mp4"])
    merge("join-eins", ["eins-s24.mp4", "s24.mp4", "eins-s24.mp4"])
    merge("join-keep", ["keep-s24.mp4", "keep-s24.mp4", "s24.mp4"])
    merge("join-keep30", ["keep-s30.mov", "eins-s30.mov", "s30.mov"])
    merge("join-51", ["q51.mp4", "q51.mp4"])
    merge("join-gemischt", ["q24.mp4", "q10.mp4"])
    merge("join-ton", ["q24.mp4", "q51.mp4", "q24.mp4"])
    merge("join-10bit", ["q10.mp4", "q10.mp4"])
    merge("join-aufn", ["aufnahme.mov", "aufnahme.mov"])
    merge("join-aufnneu", ["aufnahme.mov", "s24.mp4"])
    merge("join-aufnneu2", ["aufnahme.mov", "h264.mp4", "aufnahme.mov"])
    merge("join-stumm", ["s30.mov", "stumm30.mov", "s30.mov"])
    merge("join-pq", ["hdr-pq.mp4", "hdr-pq.mp4"])
    merge("join-pqneu", ["hdr-pq.mp4", "h264.mp4"])
    merge("join-gedreht", ["gedreht.mp4", "h264.mp4"])
  }
}
