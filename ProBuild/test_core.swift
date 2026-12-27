import AVFoundation
import Foundation

func check(_ ok: Bool, _ what: String) {
  guard ok else { print("error: Test fehlgeschlagen: " + what); exit(1) }
  print("OK: " + what)
}

func fail(_ what: String) -> Never {
  print("error: Test fehlgeschlagen: " + what)
  exit(1)
}

func wait(_ job: ProTask) -> Result<URL, Error> {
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
  // H.264 with ten bits can only be played by Apple on newer Macs, both answers are right.
  let other: Set<String> = ["hev1.mp4", "hev1-stumm.mp4", "dts.mp4", "aac-und-dts.mp4", "truehd.mp4", "hevc.ts", "xvid.avi", "divx.avi", "mp2-ton.ts", "mpeg2.mpg",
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

/// Crop, 4:3 and bar for many sizes. Every result is checked against the picture itself, not against the same formula.
func calculations() {
  var cuts = 0, seed: UInt64 = 7
  func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
  let sizes = [(1920, 1080), (1890, 1070), (1080, 1920), (1081, 607), (720, 576), (640, 480), (2560, 1080), (3840, 2160), (854, 480), (1366, 768), (200, 1000), (1000, 34), (64, 64), (1279, 719)]
  for (w, h) in sizes { for turn in [0, 90, 180, 270] { for pixel in [1.0, 64.0 / 45, 8.0 / 9] { for side in 0..<4 {
    let picture = ProSource(width: w, height: h, pixel: pixel, turn: turn, mirror: side & 1 == 1, flip: side & 2 == 2)
    /// Where a point of the file is seen, step by step like the player does it.
    func seen(_ px: Double, _ py: Double) -> (Double, Double) {
      var x = px / Double(w), y = py / Double(h)
      if picture.mirror { x = 1 - x }
      if picture.flip { y = 1 - y }
      for _ in 0..<turn / 90 { (x, y) = (1 - y, x) }
      return (x, y)
    }
    for round in 0..<6 {
      var part = CGRect(x: Double(random(900)) / 1000, y: Double(random(900)) / 1000, width: 0, height: 0)
      part.size = CGSize(width: Double(random(1000)) / 1000 * (1 - part.minX), height: Double(random(1000)) / 1000 * (1 - part.minY))
      if round == 0 { part = ProSource.whole }
      if round == 1 { part.size = .zero }
      if round == 2 { part = picture.middle([4.0 / 3, 16.0 / 9, 1, 2.35][random(4)]) }
      let cut = picture.cut(part)
      cuts += 1
      let inside = cut.x >= 0 && cut.y >= 0 && cut.w >= min(16, w / 2 * 2) && cut.h >= min(16, h / 2 * 2) && cut.x + cut.w <= w && cut.y + cut.h <= h
      let even = cut.x % 2 == 0 && cut.y % 2 == 0 && cut.w % 2 == 0 && cut.h % 2 == 0
      guard inside, even, ProCut(cut.text) == cut else { fail("Zuschnitt \(picture) \(part) -> \(cut)") }
      let (ax, ay) = seen(Double(cut.x), Double(cut.y)), (bx, by) = seen(Double(cut.x + cut.w), Double(cut.y + cut.h))
      let back = picture.part(cut), exact = CGRect(x: min(ax, bx), y: min(ay, by), width: abs(ax - bx), height: abs(ay - by))
      let same = abs(back.minX - exact.minX) < 1e-9 && abs(back.minY - exact.minY) < 1e-9 && abs(back.width - exact.width) < 1e-9 && abs(back.height - exact.height) < 1e-9
      let tx = 2.1 / Double(turn % 180 == 0 ? w : h), ty = 2.1 / Double(turn % 180 == 0 ? h : w)
      let small = part.width * CGFloat(turn % 180 == 0 ? w : h) < 20 || part.height * CGFloat(turn % 180 == 0 ? h : w) < 20
      let near = abs(exact.minX - part.minX) < tx && abs(exact.minY - part.minY) < ty && abs(exact.maxX - part.maxX) < tx && abs(exact.maxY - part.maxY) < ty
      guard same, near || small else { fail("Stelle \(picture) \(part) -> \(cut) \(exact)") }
      if round == 0, !picture.isWhole(cut) { fail("ganzes Bild \(picture) \(cut)") }
      if round == 2, !small {
        let got = exact.width * picture.seen.width / (exact.height * picture.seen.height), want = part.width * picture.seen.width / (part.height * picture.seen.height)
        guard abs(got / want - 1) < 0.2 else { fail("Form \(picture) \(got) statt \(want)") }
      }
    }
  } } } }
  check(cuts > 3000, "\(cuts) Zuschnitte in 14 Größen, gedreht, gespiegelt und mit breiten Pixeln")
  check(ProCut("@10:0:0:0") == nil && ProCut("4:3") == nil && ProCut("@1:2:3") == nil && ProCut("@1:2:3:x") == nil, "kaputte Angaben zum Zuschnitt")

  let full = CGSize(width: 1920, height: 1080)
  check(ProTube.side(full, stretch: 0) == 240 && ProTube.compromise(full) == 200, "Full HD: echtes 4:3 bei 240, Kompromiss bei 200")
  check(abs(ProTube.stretch(full, ProEdges(left: 200, right: 200)) - 0.0556) < 0.0002, "200 Pixel weg heißt 5,6 % gestreckt")
  check(ProTube.side(CGSize(width: 1890, height: 1070), stretch: 0) == 232, "1890 × 1070: echtes 4:3 bei 232")
  for size in [full, CGSize(width: 1080, height: 1920), CGSize(width: 2560, height: 1080), CGSize(width: 640, height: 480), CGSize(width: 1000, height: 1000)] {
    let side = ProTube.side(size, stretch: 0), left = ProTube.stretch(size, ProTube.edges(size, side)), some = ProTube.compromise(size)
    guard abs(left) < 0.006, some <= side, abs(ProTube.stretch(size, ProTube.edges(size, some))) < 0.07 else { fail("4:3 aus \(size): \(side) \(left) \(some)") }
  }
  check(ProTube.allCases.allSatisfy { abs(Double(ProTube.width * $0.pixel.0) / Double($0.lines * $0.pixel.1) - ProTube.shape) < 1e-9 }, "576 und 480 Zeilen füllen genau 4:3")

  for width in stride(from: CGFloat(285), through: 2600, by: 0.5) { for (clock, rest) in [(CGFloat(26), CGFloat(34)), (34, 42), (52, 60)] {
    let plan = ProBarPlan(width: width, clock: clock, rest: rest)
    let order = [plan.previous.x, plan.play.x, plan.next.x, plan.speaker.x, plan.volume.x, plan.divider, plan.clock, plan.time.x, plan.time.end]
    guard plan.volume.width == plan.time.width, plan.volume.width >= 36, zip(order, order.dropFirst()).allSatisfy({ $0 < $1 }), plan.time.x >= plan.clock + clock,
          plan.time.end + (plan.rest == nil ? 0 : rest) <= (plan.rest ?? width), plan.time.end < width - 8 else { fail("Leiste \(width) \(clock): \(plan)") }
  } }
  check(true, "Leiste von 285 bis 2600 Punkten: beide Balken gleich lang")

  func canvas(_ list: (Int, Int)...) -> CGSize { ProMovie.canvas(list.map { CGSize(width: $0.0, height: $0.1) }) }
  check(canvas((1280, 720), (1920, 1080)) == CGSize(width: 1920, height: 1080), "das größere Video bestimmt das Bild")
  check(canvas((1080, 1080), (1920, 1080), (1440, 1080)) == CGSize(width: 1920, height: 1080), "das breiteste bestimmt die Form")
  check(canvas((1920, 1080), (1080, 1920)) == CGSize(width: 3414, height: 1920), "quer und hochkant: \(canvas((1920, 1080), (1080, 1920)))")
  check(canvas((3840, 2160), (2160, 3840)) == CGSize(width: 3840, height: 2160), "höchstens 4K")
}

/// The boxes of a movie file that matter for a player: size, shape of the pixels, profile and the description of the picture.
func describe(_ file: URL) -> String {
  let asset = AVURLAsset(url: file), track = asset.tracks(withMediaType: .video)[0], format = track.formatDescriptions[0] as! CMFormatDescription
  let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
  let shape = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio)
  let d = CMVideoFormatDescriptionGetDimensions(format)
  return "\(d.width)x\(d.height), gezeigt \(track.naturalSize), \(asset.duration.seconds) s, \(track.nominalFrameRate) Bilder, Pixel \(String(describing: shape)), avcC \((atoms?["avcC"] as? Data)?.base64EncodedString() ?? "-")"
}

/// Small files can be read from the log and checked with other programs.
func show(_ file: URL, _ name: String) {
  guard let data = try? Data(contentsOf: file), data.count < 3_000_000 else { return }
  print("@@FILE \(name)")
  let text = data.base64EncodedString()
  var at = text.startIndex
  while at < text.endIndex {
    let next = text.index(at, offsetBy: 4000, limitedBy: text.endIndex) ?? text.endIndex
    print(text[at..<next])
    at = next
  }
  print("@@END")
}

func movies(_ raster: URL, _ media: URL, _ work: URL) throws {
  // 4:3 for the tube
  for (name, format, edges) in [("r1890x1070", ProTube.pal, ProEdges(left: 190, right: 190)), ("gedreht", .ntsc, ProEdges(top: 550, bottom: 550)), ("r720x576", .pal, ProEdges(left: 100, right: 60))] {
    let asset = AVURLAsset(url: raster.appendingPathComponent(name + ".mp4")), track = asset.tracks(withMediaType: .video)[0], movie = AVMutableComposition()
    try movie.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)), of: asset, at: .zero)
    let begin = Date(), file = try wait(ProTubeJob(movie, video: track, edges: edges, format: format, stem: "Röhre " + name, folder: work)).get()
    print("Röhre \(name): \(describe(file)), \(String(format: "%.2f", Date().timeIntervalSince(begin))) s")
    let size = AVURLAsset(url: file).tracks(withMediaType: .video)[0].naturalSize
    check(abs(size.width / size.height - 4 / 3) < 0.002, "Röhre \(name) füllt 4:3")
    show(file, "roehre-" + name)
  }
  // Clips of the same kind are copied, others are drawn anew
  let one = media.appendingPathComponent("one.mp4"), two = media.appendingPathComponent("two.mp4"), three = media.appendingPathComponent("three.mp4")
  for (name, list) in [("gleich", [one, one, one]), ("gemischt", [two, one, three, raster.appendingPathComponent("r1080x1920.mp4")])] {
    let length = list.reduce(0) { $0 + AVURLAsset(url: $1).tracks(withMediaType: .video)[0].timeRange.duration.seconds }
    let begin = Date(), job = ProMerge(list, stem: ProMerge.name() + " " + name, folder: work), file = try wait(job).get()
    print("Liste \(name): \(job.copied ? "kopiert" : "neu"), \(describe(file)), \(String(format: "%.2f", Date().timeIntervalSince(begin))) s")
    let film = AVURLAsset(url: file).tracks(withMediaType: .video)[0]
    check(film.segments.first?.isEmpty == false && abs(film.timeRange.duration.seconds - length) < 0.04, "Liste \(name): Bild beginnt mit dem Ton und ist genau so lang")
    let asset = AVURLAsset(url: file)
    check(abs(asset.duration.seconds - length) < 0.3, "Liste \(name): \(asset.duration.seconds) von \(length) s")
    check(job.copied == (name == "gleich"), "Liste \(name): \(job.copied ? "ohne Umrechnen" : "umgerechnet")")
    show(file, "liste-" + name)
  }
  check(ProMerge.name(Date(timeIntervalSince1970: 1798085160)).hasPrefix("merged-24.12.26-") && ProMerge.name().hasSuffix("h"), "Name der Datei " + ProMerge.name())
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
    check(store.find(clip)?.id == built.id && store.find(clip)?.used == "2 images, 1 video", "zugewiesen: \(store.find(clip)?.used ?? "")")
    store = try ProStore(root: root, temp: temp)
    guard let page = store.find(clip) else { fail("nach Neustart noch da"); return }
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
    // The whole mark of a PNG. Three letters alone turn up by chance in a few megabytes of encrypted data.
    for f in fm.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }) {
      if let data = try? Data(contentsOf: f) { check(data.range(of: Data("image1 geht".utf8)) == nil && data.range(of: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == nil, "kein Klartext in " + f.pathExtension) }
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
    check(abs(asset.duration.seconds - 7) < 0.25 && size == ProMovie.canvas([one, two, three].map { let t = AVURLAsset(url: $0).tracks(withMediaType: .video)[0]; return CGRect(origin: .zero, size: t.naturalSize).applying(t.preferredTransform).standardized.size }), "drei Clips verbunden, \(size)")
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
    for (old, new) in [("titanic.german.1997.1080p", "titanic.german.1997.FS.-PAL"), ("titanic", "titanic-PAL"), ("Mein Film 720p", "Mein Film FS-PAL"), ("film.2160p.UHD.BluRay.x264-abc", "film.FS.BluRay.x264-abc-PAL"),
                       ("clip_1920x1080_60", "clip_FS_60-PAL"), ("film.4K", "film.FS.-PAL"), ("film.1080p60", "film.FS.-PAL"), ("titanic.german.1997.FS.-PAL", "titanic.german.1997.FS.-PAL"), ("film.FS.480p", "film.FS.-PAL"), ("Hdmi 100 Tage 1997", "Hdmi 100 Tage 1997-PAL")] {
      check(ProTube.pal.name(old) == new, "Name für die Röhre: \(old) wird \(ProTube.pal.name(old))")
    }
    calculations()
    try movies(URL(fileURLWithPath: CommandLine.arguments[4]), media, work)
    try engines(URL(fileURLWithPath: CommandLine.arguments[3]))
    print("OK: alle Kerntests")
  }
}
