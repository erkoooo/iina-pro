import AVFoundation
import Foundation

func check(_ ok: Bool, _ what: String) {
  guard ok else { print("error: Test fehlgeschlagen: " + what); exit(1) }
  print("OK: " + what)
}

func wait(_ job: ProJob) -> Result<URL, Error> {
  var result: Result<URL, Error>?
  job.start(progress: { _ in }) { result = $0 }
  while result == nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
  return result!
}

@main enum Tests {
  static func main() throws {
    let fm = FileManager.default
    let media = URL(fileURLWithPath: CommandLine.arguments[1])
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = base.appendingPathComponent("store"), temp = base.appendingPathComponent("temp"), work = base.appendingPathComponent("work")
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }

    // Store
    var store = try ProPromptStore(root: root, temp: temp)
    let clip = work.appendingPathComponent("a.mp4")
    try fm.copyItem(at: media.appendingPathComponent("one.mp4"), to: clip)
    var prompt = store.record(for: clip, isAudio: false)
    let long = String(repeating: "Die Person aus image1 geht über die Straße. ", count: 5000)
    prompt.prompt = long
    let big = work.appendingPathComponent("big.png")
    var bytes = Data(count: 9 * 1024 * 1024 + 17)
    for i in stride(from: 0, to: bytes.count, by: 997) { bytes[i] = UInt8(i % 251) }
    try bytes.write(to: big)
    let exact = work.appendingPathComponent("exact.png"), empty = work.appendingPathComponent("empty.png")
    try Data(repeating: 7, count: 4 * 1024 * 1024).write(to: exact)
    try Data().write(to: empty)
    for file in [big, exact, empty] { prompt.images.append(try store.importFile(file, kind: .image)) }
    prompt.videos.append(try store.importFile(clip, kind: .video))
    check(prompt.videos[0].thumb != nil, "Vorschaubild für Video")
    try store.save(prompt)
    store = try ProPromptStore(root: root, temp: temp)
    check(store.find(clip) == prompt, "langer Prompt nach Neustart unverändert (\(long.count) Zeichen)")
    for (i, file) in [big, exact, empty].enumerated() {
      let copy = try store.export(prompt.images[i], label: "image\(i + 1)")
      check(copy.lastPathComponent == "image\(i + 1).png" && fm.contentsEqual(atPath: copy.path, andPath: file.path), "image\(i + 1) byteweise gleich")
    }
    for file in fm.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }) {
      if let data = try? Data(contentsOf: file) { check(data.range(of: Data("image1 geht".utf8)) == nil, "kein Klartext in " + file.pathExtension) }
    }
    // Moved, copied, damaged
    let moved = work.appendingPathComponent("umbenannt.mp4")
    try fm.moveItem(at: clip, to: moved)
    check(store.find(moved)?.id == prompt.id, "Prompt folgt der verschobenen Datei")
    try store.save(store.record(for: moved, isAudio: false))
    let twin = work.appendingPathComponent("kopie.mp4")
    try fm.copyItem(at: moved, to: twin)
    let copied = store.record(for: twin, isAudio: false)
    check(copied.id != prompt.id && copied.prompt == long, "Kopie bekommt einen eigenen Prompt")
    let blob = root.appendingPathComponent("blobs/\(prompt.images[0].id).box")
    let whole = try Data(contentsOf: blob)
    let firstChunk = 4 + Int(whole[0]) + Int(whole[1]) << 8 + Int(whole[2]) << 16 + Int(whole[3]) << 24
    try whole.prefix(firstChunk).write(to: blob)
    store.clearTemp()
    check((try? store.export(prompt.images[0], label: "image1")) == nil, "abgeschnittene Datei wird erkannt")
    try fm.removeItem(at: root.appendingPathComponent("key"))
    check((try? ProPromptStore(root: root, temp: temp)) == nil, "fehlender Schlüssel überschreibt nichts")

    // Diff
    let d = ProDiff.changes("Ein roter Hund läuft. Ende 🎬.", "Ein blauer Hund läuft. Ende 🎬.")
    check(d.left == [NSRange(location: 4, length: 5)] && d.right == [NSRange(location: 4, length: 6)], "Vergleich findet das Wort")
    check(ProDiff.changes(long, long).left.isEmpty, "gleiche Prompts ohne Unterschied")
    let started = Date()
    _ = ProDiff.changes(long, String(long.reversed()))
    check(Date().timeIntervalSince(started) < 10, "sehr lange Prompts schnell genug")

    // Exports
    let one = media.appendingPathComponent("one.mp4"), two = media.appendingPathComponent("two.mp4"), three = media.appendingPathComponent("three.mp4")
    let cut = try wait(ProJob(ProMovie.segment(one, from: 1, to: 2.5), edit: nil, stem: "Schnitt", folder: work)).get()
    let cutAsset = AVURLAsset(url: cut)
    check(abs(cutAsset.duration.seconds - 1.5) < 0.12 && cutAsset.tracks(withMediaType: .audio).count == 1, "A/B-Export 1,5 s mit Ton")
    do {
      _ = try ProMovie.segment(one, from: 2.95, to: 2.97)
      check(false, "zu kurzer Bereich")
    } catch ProMovieError.tooShort { check(true, "zu kurzer Bereich wird erklärt") }
    let (movie, edit) = try ProMovie.join([one, two, three])
    let joined = try wait(ProJob(movie, edit: edit, stem: "Schnitt", folder: work)).get()
    let asset = AVURLAsset(url: joined), size = asset.tracks(withMediaType: .video)[0].naturalSize
    print("Verbunden:", asset.duration.seconds, size)
    check(abs(asset.duration.seconds - 7) < 0.25 && size == CGSize(width: 640, height: 360), "drei Clips verbunden, Größe vom ersten")
    check(joined.lastPathComponent == "Schnitt 2.mp4", "vorhandene Datei bleibt erhalten")
    let probe = AVAssetImageGenerator(asset: asset)
    probe.requestedTimeToleranceBefore = .zero
    probe.requestedTimeToleranceAfter = .zero
    for (t, name) in [(1.0, "one"), (4.0, "two"), (6.0, "three")] {
      let image = try probe.copyCGImage(at: ProMovie.time(t), actualTime: nil)
      var pixel = [UInt8](repeating: 0, count: 4)
      let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
      let order = ["one": 0, "two": 1, "three": 2][name]!
      check(pixel[order] > 90 && pixel[(order + 1) % 3] < 90, "Clip \(order + 1) an der richtigen Stelle \(pixel)")
    }
    print("OK: alle Kerntests")
  }
}
