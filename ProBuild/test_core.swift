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

/// Which engine plays which clip. mpv.json holds what mpv reports for them.
func engines(_ folder: URL) throws {
  struct Seen: Decodable {
    var format: String, length: Double, streams: [ProStream]
    enum Keys: String, CodingKey { case format, length, streams }
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      format = try c.decode(String.self, forKey: .format)
      length = try c.decode(Double.self, forKey: .length)
      var list = try c.nestedUnkeyedContainer(forKey: .streams), found = [ProStream]()
      while !list.isAtEnd {
        var row = try list.nestedUnkeyedContainer()
        found.append(ProStream(id: try row.decode(Int.self), source: try row.decode(Int.self), video: try row.decode(Bool.self), codec: try row.decode(String.self),
                               language: try row.decode(String.self), standard: try row.decode(Bool.self)))
      }
      streams = found
    }
  }
  let seen = try JSONDecoder().decode([String: Seen].self, from: Data(contentsOf: folder.appendingPathComponent("mpv.json")))
  var apple: Set<String> = ["h264.mp4", "lang.mp4", "stumm.mp4", "hvc1.mp4", "zwei-ton.mp4", "h264.ts", "ac3.m2ts", "dvd.vob", "prores.mov", "gedreht.mp4", "kapitel.mp4", "untertitel.mp4",
                            "farben.mp4", "hdr-pq.mp4", "hdr-hlg.mp4", "mjpeg.avi", "ton.mp3", "ton.m4a", "ton.flac"]
  let other: Set<String> = ["hev1.mp4", "hev1-stumm.mp4", "dts.mp4", "aac-und-dts.mp4", "truehd.mp4", "high10.mp4", "hevc.ts", "xvid.avi", "divx.avi", "mp2-ton.ts", "mpeg2.mpg",
                            "h264.mkv", "ist-mkv.mp4", "vp9.webm", "wmv.wmv"]
  if #available(macOS 14, *) { apple.insert("falsche-endung.avi") }
  var wrong = [String]()
  for (name, file) in seen.sorted(by: { $0.key < $1.key }) {
    let url = folder.appendingPathComponent(name), done = DispatchSemaphore(value: 0), start = Date()
    var answer: ProVerdict?
    let look = ProCheck(url, type: ProCheck.type(of: file.format, url))
    look.judge(format: file.format, length: file.length, streams: file.streams) { answer = $0; done.signal() }
    done.wait()
    let time = Int(Date().timeIntervalSince(start) * 1000)
    switch answer! {
    case .apple(let reel):
      print("Engine \(name): Apple \(reel.codec) \(reel.size) \(reel.turn) Grad, \(reel.length) s, \(reel.rate) Bilder, Ton \(reel.sounds), HDR \(reel.hdr), \(reel.colours), \(time) ms")
      if other.contains(name) { wrong.append(name) }
    case .mpv(let why):
      print("Engine \(name): mpv (\(why)), \(time) ms")
      if apple.contains(name) { wrong.append(name) }
    }
  }
  check(wrong.isEmpty, "Apple oder mpv, bei \(apple.count + other.count) Formaten richtig \(wrong)")
}

@main enum Tests {
  static func main() throws {
    let fm = FileManager.default
    let media = URL(fileURLWithPath: CommandLine.arguments[1])
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = base.appendingPathComponent("store"), temp = base.appendingPathComponent("temp"), work = base.appendingPathComponent("work")
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }

    let pages = URL(fileURLWithPath: CommandLine.arguments[2])
    func file(_ n: String) -> URL { pages.appendingPathComponent(n) }
    func copy(_ n: String, _ to: String) throws -> URL {
      let target = work.appendingPathComponent(to)
      try fm.copyItem(at: media.appendingPathComponent(n), to: target)
      return target
    }

    // Reading pages
    let raw = try Data(contentsOf: file("1 Video.html"))
    let html = try ProHTML(raw)
    let wanted = "Die Person aus image1 geht mit image2 durch den Raum & lacht.\nBewegung wie in video1, Kamera \"ruhig\" \u{1F3AC}.\nMail an chef@firma.de bleibt stehen."
    check(html.texts == [ProText(label: "prompt", text: wanted)], "Prompt genau gelesen")
    check(html.model == "demo/video-edit" && html.url == "https://example.com/models/demo/video-edit" && html.saved.hasPrefix("Wed Dec 23 2026"), "Modell, Adresse und Datum")
    check(html.params == [ProText(label: "resolution", text: "720p"), ProText(label: "duration", text: "5"), ProText(label: "generate audio", text: "an")], "Einstellungen \(html.params)")
    let used = html.media.filter { $0.role == .used }
    check(used.map { $0.kind } == [.video, .image, .image] && used.map { $0.name } == ["tanz.mp4", "person.png", "raum.png"], "Benutzte Dateien mit Namen \(used.map { $0.name })")
    for (n, name) in ["two.mp4", "bild.png", "bild2.png"].enumerated() {
      check(try used[n].data == Data(contentsOf: media.appendingPathComponent(name)), name + " byteweise gleich")
    }
    check(try html.media.filter { $0.role == .result }.map { $0.data } == [Data(contentsOf: media.appendingPathComponent("one.mp4"))], "Ergebnis erkannt")
    check(html.media.filter { $0.role == .other }.count == 1 && html.missing == 0, "Beispiel der Webseite getrennt, nichts fehlt")
    let slim = String(decoding: html.slim, as: UTF8.self)
    check(!slim.contains("Erika Beispiel") && !slim.contains("erika.beispiel") && !slim.contains("value=Erika") && slim.contains("support@example.com") && slim.contains("chef@firma.de"),
          "Name und Mail des Kontos entfernt, Prompt unberührt")
    check(slim.count < raw.count / 2, "große Dateien nur einmal gespeichert (\(slim.count))")
    let without = try ProHTML(Data(contentsOf: file("2 Ohne Ergebnis.html")))
    check(without.missing == 1 && !without.media.contains { $0.role == .result }, "fehlende Referenz gemeldet, Beispiel ist kein Ergebnis")
    let voice = try ProHTML(Data(contentsOf: file("4 Ton.html")))
    check(voice.media.map { $0.kind } == [.audio, .audio] && voice.media.map { $0.role } == [.used, .result] && voice.texts.first?.text == "Hallo, hier spricht Erika Beispiel.", "Tonseite")
    check(String(decoding: voice.slim, as: UTF8.self).contains("hier spricht Erika Beispiel"), "Text im Prompt bleibt, auch mit dem eigenen Namen")
    let other = try ProHTML(Data(contentsOf: file("5 Andere Seite.html")))
    check(other.texts.map { $0.text } == ["Ein längerer Prompt ohne Formular."] && other.media.map { $0.role } == [.other], "andere Webseite ohne Formular")
    check((try? ProHTML(Data(contentsOf: file("6 Leer.html")))) == nil, "leere Seite wird abgelehnt")
    check((try? ProHTML(Data())) == nil && (try? ProHTML(Data("<".utf8))) == nil && (try? ProHTML(Data("<textarea".utf8))) == nil, "kaputte Seiten stürzen nicht ab")
    for cut in stride(from: 0, to: raw.count, by: raw.count / 97) { _ = try? ProHTML(raw.prefix(cut)) }
    check(true, "abgeschnittene Seiten stürzen nicht ab")
    let quick = try ProHTML(raw, quick: true)
    let oneSize = try Data(contentsOf: media.appendingPathComponent("one.mp4")).count
    check(quick.hitCount(.image) == 2 && quick.contains(oneSize) { ProStore.hash(media.appendingPathComponent("one.mp4")) } && !quick.contains(oneSize) { "x" }, "Liste erkennt die passende Seite")
    check(quick.preview() != nil, "Vorschaubild für die Liste")
    // A page of more than 50 MB
    var huge = Data("<!DOCTYPE html><!--\n Page saved with SingleFile \n url: https://example.com/models/a/b \n--><form><label for=root_video>video</label><video src=data:video/mp4;base64,".utf8)
    huge.append(Data((0..<40_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).base64EncodedData())
    huge.append(Data("></video><label for=root_prompt>p</label><textarea>x</textarea></form>".utf8))
    let clock = Date()
    let big = try ProHTML(huge)
    check(big.media.first?.data.count == 40_000_000 && big.slim.count < 1000, "Seite mit \(huge.count / 1_000_000) MB in \(String(format: "%.1f", Date().timeIntervalSince(clock))) s gelesen")

    // Store
    var store = try ProStore(root: root, temp: temp)
    let clip = try copy("one.mp4", "a.mp4")
    let built = try store.build(file("1 Video.html"))
    try store.link(built, to: [clip])
    check(store.find(clip)?.id == built.id && store.find(clip)?.used == "2 Bilder, 1 Video", "zugewiesen: \(store.find(clip)?.used ?? "")")
    store = try ProStore(root: root, temp: temp)
    guard let page = store.find(clip) else { check(false, "nach Neustart noch da"); return }
    check(page.prompt == wanted && page.items.count == html.media.count && html.media.count == 5, "nach Neustart unverändert \(page.items.count) \(html.media.count)")
    try store.link(page, to: [clip])
    check(store.find(clip)?.links.count == 1 && (try? store.page(page)) != nil, "dieselbe Seite noch einmal zugewiesen, nichts geht verloren")
    check(page.items.filter { $0.role == .used }.map { page.label($0) } == ["video1", "image1", "image2"], "Nummern wie im Prompt")
    check(page.items.allSatisfy { $0.kind == .audio || ($0.thumb != nil && $0.width > 0) }, "Vorschaubilder und Maße")
    let again = try store.page(page)
    let back = try ProHTML(again)
    check(back.media.map { $0.hash } == html.media.map { $0.hash } && back.texts == html.texts && abs(again.count - raw.count) < 500, "exportierte Seite vollständig")
    let image = try store.export(page.items.first { page.label($0) == "image1" }!, label: "image1")
    check(image.lastPathComponent == "image1.png" && fm.contentsEqual(atPath: image.path, andPath: media.appendingPathComponent("bild.png").path), "Referenz als Datei")
    for f in fm.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }) {
      if let data = try? Data(contentsOf: f) { check(data.range(of: Data("image1 geht".utf8)) == nil && data.range(of: Data("PNG".utf8)) == nil, "kein Klartext in " + f.pathExtension) }
    }
    // Renamed, copied, mark lost, replaced, removed
    let moved = work.appendingPathComponent("umbenannt.mp4")
    try fm.moveItem(at: clip, to: moved)
    check(store.find(moved)?.id == page.id && store.find(moved)?.links.map { $0.path } == [moved.standardizedFileURL.path], "folgt der umbenannten Datei")
    let twin = work.appendingPathComponent("kopie.mp4")
    try fm.copyItem(at: moved, to: twin)
    check(store.find(twin)?.id == page.id && store.find(twin)?.links.count == 2, "Kopie zeigt denselben Prompt")
    ProStore.setTag(twin, nil)
    let away = work.appendingPathComponent("ohne Marke.mp4")
    try fm.moveItem(at: twin, to: away)
    check(store.find(away) == nil && store.find(away, deep: true)?.id == page.id && store.find(away) != nil, "ohne Marke am Inhalt erkannt")
    store.unlink(away)
    check(store.find(moved)?.id == page.id && store.find(away) == nil, "Entfernen trifft nur diese Datei")
    let third = try copy("three.mp4", "c.mp4")
    let second = try store.build(file("3 Anderes Video.html")), first = try store.build(file("1 Video.html"))
    let items = [ProMatch.describe(third), ProMatch.describe(moved)]
    let pairs = ProMatch.pairs([first, second], items)
    check(pairs.count == 2 && pairs.contains { $0.page == 0 && $0.file == 1 } && pairs.contains { $0.page == 1 && $0.file == 0 }, "zwei Seiten und zwei Videos richtig gepaart")
    check(ProMatch.pairs([try store.build(file("4 Ton.html"))], items).isEmpty, "Unpassendes bleibt ohne Paar")
    let before = store.all.count
    try store.link(first, to: [moved])
    check(store.all.count == before && store.find(moved)?.id == first.id && store.all[page.id] == nil, "neue Seite ersetzt die alte")
    try store.link(second, to: [third])
    // Where was a picture used?
    let small = work.appendingPathComponent("klein.jpg")
    try ProThumb.jpeg(ProThumb.small(media.appendingPathComponent("bild.png"), 300)!)!.write(to: small)
    let look = ProThumb.look(ProThumb.small(small, 240)!)
    check(store.uses(hash: ProStore.hash(media.appendingPathComponent("bild.png")), look: nil, kind: .image).count == 2, "Bild in zwei Prompts gefunden")
    check(store.uses(hash: ProStore.hash(small), look: look, kind: .image).count == 2, "verkleinertes Bild auch gefunden")
    check(store.uses(hash: "x", look: ProThumb.look(ProThumb.small(media.appendingPathComponent("bilder/bild 1.jpg"), 240)!), kind: .image).isEmpty, "fremdes Bild nicht gefunden")
    store.unlink(moved)
    store.unlink(third)
    check(store.all.isEmpty && store.latest.isEmpty, "alles entfernt")
    // Pages that were read but never assigned
    let blobs = root.appendingPathComponent("blobs").path
    let rest = try fm.contentsOfDirectory(atPath: blobs).count
    store = try ProStore(root: root, temp: temp)
    check(try rest > 0 && fm.contentsOfDirectory(atPath: blobs).count == rest, "frische Reste bleiben noch liegen (\(rest))")
    for name in try fm.contentsOfDirectory(atPath: blobs) { try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: blobs + "/" + name) }
    store = try ProStore(root: root, temp: temp)
    check(try fm.contentsOfDirectory(atPath: blobs).isEmpty, "keine Reste auf der Platte")
    // Many files in one folder
    let clock2 = Date()
    for i in 0..<20000 { _ = store.find(work.appendingPathComponent("gibt es nicht \(i).png")) }
    check(Date().timeIntervalSince(clock2) < 12, "20000 Dateien nachgesehen in \(String(format: "%.2f", Date().timeIntervalSince(clock2))) s")
    let last = try store.build(file("1 Video.html"))
    try store.link(last, to: [moved])
    let blob = root.appendingPathComponent("blobs/\(last.items[0].id).box")
    let whole = try Data(contentsOf: blob)
    try whole.prefix(whole.count - 9).write(to: blob)
    store.clearTemp()
    check((try? store.export(last.items[0], label: "x")) == nil, "abgeschnittene Datei wird erkannt")
    try fm.removeItem(at: root.appendingPathComponent("key"))
    check((try? ProStore(root: root, temp: temp)) == nil, "fehlender Schlüssel überschreibt nichts")
    let long = String(repeating: "Die Person aus image1 geht über die Straße. ", count: 5000)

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
    let sound = try wait(ProJob(ProMovie.segment(media.appendingPathComponent("ton.wav"), from: 1, to: 2), edit: nil, stem: "Ton", folder: work)).get()
    check(sound.pathExtension == "m4a" && abs(AVURLAsset(url: sound).duration.seconds - 1) < 0.15, "A/B-Export aus einer Tondatei")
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
    try engines(URL(fileURLWithPath: CommandLine.arguments[3]))
    print("OK: alle Kerntests")
  }
}
