
// MARK: - Only for the experiments
// Asks single parts of the app what they can do. lab/haken.sh puts this into a test build, the real app never has it.

import CoreImage
import ImageIO

enum ProLab {
  static let set = ProcessInfo.processInfo.environment
  static let films = set["FILMS"] ?? ".", out = set["OUT"] ?? "/tmp"

  static func start() {
    guard let what = set["PROLAB"] else { return }
    setvbuf(stdout, nil, _IOLBF, 0)
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1) {
      for name in what.split(separator: " ") {
        let began = Date()
        say("---- \(name)")
        do {
          switch name {
          case "takt": try takt()
          case "schleife": try loops()
          case "folgen": try follow()
          case "matte": try matte()
          case "tiefe": try deep()
          case "job": try jobs()
          case "glatt": try smooth()
          case "kin": kin()
          case "fein": try fine()
          case "vier": try four()
          case "taktfilm": try taktFilm()
          default: say("unbekannt")
          }
        } catch { say("FEHLER: \(error)") }
        say(String(format: "---- \(name) fertig nach %.1f s", -began.timeIntervalSinceNow))
      }
      say("LABOR FERTIG")
      exit(0)
    }
  }

  static func say(_ text: String) { print(text); fflush(stdout) }
  static func url(_ name: String) -> URL { URL(fileURLWithPath: name.hasPrefix("/") ? name : films + "/" + name) }
  static func film(_ name: String) -> (AVURLAsset, AVAssetTrack) { let a = AVURLAsset(url: url(name), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]); return (a, a.tracks(withMediaType: .video)[0]) }

  // MARK: Pictures

  static func still(_ asset: AVAsset, _ time: Double) -> CGImage? {
    let maker = AVAssetImageGenerator(asset: asset)
    maker.appliesPreferredTrackTransform = true
    (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
    return try? maker.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 90000), actualTime: nil)
  }

  static func save(_ image: CGImage?, _ name: String) {
    guard let image = image, let to = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out + "/" + name + ".png") as CFURL, "public.png" as CFString, 1, nil) else { say("kein Bild \(name)"); return }
    CGImageDestinationAddImage(to, image, nil)
    CGImageDestinationFinalize(to)
  }

  static func picture(_ buffer: CVPixelBuffer, alpha: Bool = false) -> CGImage? {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let info = (alpha ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    return CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
  }

  /// Several pictures next to each other.
  static func row(_ all: [CGImage?], _ height: Int, _ paint: ((CGContext, Int, CGRect) -> Void)? = nil) -> CGImage? {
    let good = all.compactMap { $0 }, widths = good.map { $0.width * height / $0.height }
    guard !good.isEmpty, let c = CGContext(data: nil, width: widths.reduce(0, +) + 4 * good.count, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    c.interpolationQuality = .high
    var x = 0
    for (i, one) in good.enumerated() {
      let r = CGRect(x: x, y: 0, width: widths[i], height: height)
      c.draw(one, in: r)
      paint?(c, i, r)
      x += widths[i] + 4
    }
    return c.makeImage()
  }

  static func bytes(_ image: CGImage, _ w: Int, _ h: Int, _ part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), mirror: Bool = false, flip: Bool = false, turn: Int = 0) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: w * h * 4)
    data.withUnsafeMutableBytes { p in
      let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
      c.interpolationQuality = .high
      c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
      c.rotate(by: -CGFloat(turn) * .pi / 180)
      c.scaleBy(x: mirror ? -1 : 1, y: flip ? -1 : 1)
      let side = turn % 180 != 0, pw = CGFloat(side ? h : w), ph = CGFloat(side ? w : h), fw = pw / part.width, fh = ph / part.height
      c.draw(image, in: CGRect(x: -pw / 2 - part.minX * fw, y: -ph / 2 - (1 - part.maxY) * fh, width: fw, height: fh))
    }
    return data
  }

  /// Mean difference and the difference of the mean colours.
  static func gap(_ a: [UInt8], _ b: [UInt8]) -> String {
    var sum = 0.0, mean = [0.0, 0.0, 0.0]
    for i in stride(from: 0, to: min(a.count, b.count), by: 4) { for k in 0..<3 { let d = Double(a[i + k]) - Double(b[i + k]); sum += abs(d); mean[k] += d } }
    let n = Double(max(1, a.count / 4))
    return String(format: "Unterschied %.2f, Farben %+.2f %+.2f %+.2f", sum / n / 3, mean[0] / n, mean[1] / n, mean[2] / n)
  }

  // MARK: Im Takt

  static func takt() throws {
    for file in try FileManager.default.contentsOfDirectory(atPath: films).sorted() where file.hasPrefix("takt-") && !file.hasSuffix(".json") {
      let place = url(file), truth = try JSONSerialization.jsonObject(with: Data(contentsOf: place.deletingPathExtension().appendingPathExtension("json"))) as! [String: Any]
      let want = (truth["beats"] as! [NSNumber]).map { $0.doubleValue }, began = Date(), r = try ProRhythm(place), took = -began.timeIntervalSinceNow
      var gaps = [Double]()
      for b in r.beats { if let n = want.min(by: { abs($0 - b) < abs($1 - b) }), abs(n - b) < 0.07 { gaps.append(b - n) } }
      let found = want.filter { w in r.beats.contains { abs($0 - w) < 0.07 } }.count, sorted = gaps.sorted(), bar = r.beats.indices.contains(r.first) ? r.beats[r.first] : -1
      let which = want.indices.min { abs(want[$0] - bar) < abs(want[$1] - bar) } ?? -1
      say("\(file): \(truth["bpm"] ?? 0) Schläge, gefunden \(String(format: "%.2f", r.speed)); \(r.beats.count) Schläge, richtig \(gaps.count), von \(want.count) erkannt \(found); " +
          String(format: "Abstand Mitte %+.0f ms, von %+.0f bis %+.0f ms; ", (sorted.isEmpty ? 0 : sorted[sorted.count / 2]) * 1000, (sorted.first ?? 0) * 1000, (sorted.last ?? 0) * 1000) +
          "Takt beginnt auf Schlag \(which % 4 + 1), " + String(format: "%.1f s", took))
    }
  }

  // MARK: Nahtlose Schleife

  static func loops() throws {
    for name in ["kreis.mp4", "gerade.mp4", "frau.mp4", "gehen.mp4", "laden.mp4", "fahrt-vfr.mp4"] {
      let (asset, track) = film(name), length = asset.duration.seconds
      var all = [ProTiny]()
      try ProTiny.read(asset, track, from: 0, to: length) { buffer, time in if let one = ProTiny(buffer, time) { all.append(one) }; return true }
      let began = Date(), least = max(0.8, min(6, length * 0.3)), loop = ProLoopFinder.find(all, least: least)
      say("\(name): \(all.count) Bilder von \(String(format: "%.3f bis %.3f", all.first?.time ?? -1, all.last?.time ?? -1)), " + (loop.map { String(format: "%.3f bis %.3f (%.3f s), Sprung %.2f", $0.from, $0.to, $0.to - $0.from, $0.jump) } ?? "nichts") +
          String(format: ", %.1f s gesucht", -began.timeIntervalSinceNow))
      if let loop = loop { save(row([still(asset, loop.from), still(asset, loop.to)], 200), "schleife-" + name.prefix(while: { $0 != "." })) }
    }
  }

  // MARK: Folgen

  static func follow() throws {
    for (name, turn) in [("gehen.mp4", 0), ("laden.mp4", 0), ("frau.mp4", 0), ("kreis.mp4", 0)] {
      let (asset, track) = film(name), began = Date()
      let seen = try ProTracker.look(asset, track, turn: turn, step: 0.1) { _ in true }, took = -began.timeIntervalSinceNow
      let people = ProTracker.people(seen)
      say("\(name): \(seen.count) Momente in \(String(format: "%.1f", took)) s, Szenen \(seen.filter { $0.cut }.count), Personen " + people.prefix(5).map { String(format: "%.3f(%d)", $0.weight, $0.boxes.count) }.joined(separator: " "))
      guard let best = people.first else { continue }
      let size = track.naturalSize, ratio = Double(size.width / size.height)
      var trail = ProTrail(step: 0.1)
      trail.places = ProTracker.way(seen, best, people.filter { $0.boxes != best.boxes }, step: 0.1, width: min(1, trail.shape / ratio))
      say("  Weg " + stride(from: 0, to: trail.places.count, by: 5).map { String(format: "%.2f", trail.places[$0]) }.joined(separator: " "))
      let times = (0..<6).map { (Double($0) + 0.5) * asset.duration.seconds / 6 }
      save(row(times.map { still(asset, $0) }, 190) { c, i, r in
        let t = times[i], n = min(seen.count - 1, Int(t / 0.1)), part = trail.part(t, ratio)
        for one in seen[n].boxes { c.setStrokeColor(one.face ? CGColor(red: 1, green: 1, blue: 0, alpha: 1) : CGColor(red: 0, green: 1, blue: 1, alpha: 1)); c.setLineWidth(1.5)
          c.stroke(CGRect(x: r.minX + CGFloat(one.x - one.w / 2) * r.width, y: r.height * CGFloat(1 - one.y - one.h / 2), width: CGFloat(one.w) * r.width, height: CGFloat(one.h) * r.height)) }
        c.setFillColor(CGColor(gray: 0, alpha: 0.55))
        c.fill(CGRect(x: r.minX, y: 0, width: part.minX * r.width, height: r.height))
        c.fill(CGRect(x: r.minX + part.maxX * r.width, y: 0, width: (1 - part.maxX) * r.width, height: r.height))
      }, "folgen-" + name.prefix(while: { $0 != "." }))
    }
  }

  // MARK: Hologramm

  static func matte() throws {
    guard let gpu = ProGPU.shared else { say("kein Metal: \(ProGPU.trouble)"); return }
    var began = Date()
    guard let test = ProMatte(gpu) else { say("FEHLER: kein Netz"); return }
    say(String(format: "Netz geladen in %.1f s", -began.timeIntervalSinceNow)); _ = test
    for (name, turn) in [("frau.mp4", 0), ("gehen.mp4", 0), ("laden.mp4", 0), ("kreis.mp4", 0)] {
      guard let net = ProMatte(gpu) else { return }
      let (asset, track) = film(name), brush = ProBrush(gpu), shape = track.naturalSize.width / track.naturalSize.height
      var number = 0, pictures = [CGImage?](), shares = [String](), took = 0.0
      let many = asset.duration.seconds * Double(track.nominalFrameRate), from = name == "laden.mp4" ? 3.0 : 0
      try ProTiny.read(asset, track, from: from, to: from + 3, width: Int(track.naturalSize.width), height: Int(track.naturalSize.height), every: many > 100 ? 0.05 : 0) { buffer, time in
        guard let frame = ProFrame(buffer, time, gpu) else { say("FEHLER: kein Bild"); return false }
        began = Date()
        guard let cut = net.cut(frame.sheet, turn: turn, shape: shape), let solid = gpu.copy(cut.solid) else { say("FEHLER: kein Ausschnitt"); return false }
        took += -began.timeIntervalSinceNow
        number += 1
        if number % 6 == 0 { shares.append(String(format: "%.2f", cut.share)) }
        if number == 1 {
          for (what, one) in [("pha", cut.solid as CVPixelBuffer?), ("fgr", cut.colours)] { if let one = one { say("  \(what): \(CVPixelBufferGetWidth(one))x\(CVPixelBufferGetHeight(one)) Art \(String(format: "%08x", CVPixelBufferGetPixelFormatType(one))) gemeinsam \(gpu.sheet(one) != nil)") } }
        }
        if number % 9 == 0, pictures.count < 4, let work = gpu.queue.makeCommandBuffer() {
          // The same steps as in the window.
          let colours = cut.colours.flatMap { gpu.copy($0) }, high: Float = 420, rim = Float(0.16) * high, w = Int(Float(shape) * high + 2 * rim), h = Int(high + 2 * rim)
          let key = brush.sheet("KEY", (frame.sheet.width, frame.sheet.height))
          brush.draw("KEY", key, [frame.sheet, solid, colours ?? solid], work, SIMD4(Float(turn / 90), colours == nil ? 1 : 0, 0, 0), SIMD4(Float(cut.place.minX), Float(cut.place.minY), Float(cut.place.width), Float(cut.place.height)))
          let small = (w / 3, h / 3), k1 = SIMD4<Float>(Float(w), Float(h), 0, 0), k2 = SIMD4<Float>(rim, rim, Float(shape) * high, high), soft = SIMD4<Float>(0.044 * high / 3, 0.0155 * high / 3, 0, 0)
          brush.draw("HALO0", brush.sheet("HALO0", small), [key], work, soft, k1, k2)
          brush.draw("HALOH", brush.sheet("HALOH", small), [brush.sheet("HALO0", small)], work, soft, k1, k2)
          brush.draw("HALO", brush.sheet("HALO", small), [brush.sheet("HALOH", small)], work, soft, k1, k2)
          if let paper = ProGPU.buffer(w, h), let sheet = gpu.sheet(paper) {
            brush.draw("HOLO", sheet, [key, brush.sheet("HALO", small)], work, SIMD4(Float(pictures.count), 1, 1, 1), k1, k2)
            work.commit(); work.waitUntilCompleted()
            if let error = work.error { say("FEHLER: \(error)") }
            if let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let top = picture(paper, alpha: true) {
              for x in stride(from: 0, to: w, by: 40) { c.setFillColor(CGColor(red: CGFloat(x % 160) / 200 + 0.1, green: 0.55, blue: 0.8 - CGFloat(x) / CGFloat(w) * 0.6, alpha: 1)); c.fill(CGRect(x: x, y: 0, width: 40, height: h)) }
              c.draw(top, in: CGRect(x: 0, y: 0, width: w, height: h))
              pictures.append(c.makeImage())
            }
          }
        }
        return number < 40
      }
      say("\(name): \(number) Bilder, \(String(format: "%.0f", took / Double(max(1, number)) * 1000)) ms je Bild, Anteil " + shares.joined(separator: " ") + (net.things ? ", Gegenstand" : ""))
      save(row(pictures, 260), "matte-" + name.prefix(while: { $0 != "." }))
    }
  }

  // MARK: 3D-Blick

  static func deep() throws {
    guard let gpu = ProGPU.shared else { return }
    var began = Date()
    guard let net = ProDepth.shared(gpu) else { say("FEHLER: kein Netz"); return }
    say(String(format: "Netz geladen in %.1f s", -began.timeIntervalSinceNow))
    for (name, at, lies) in [("frau.mp4", 1.0, 0), ("laden.mp4", 4.0, 0), ("raster/gedreht.mp4", 1.0, 90)] {
      let place = lies == 0 ? name : films + "/../" + name, (asset, track) = film(place), brush = ProBrush(gpu)
      var made: CVPixelBuffer?, second = 0.0
      try ProTiny.read(asset, track, from: at, to: at + 1, width: Int(track.naturalSize.width), height: Int(track.naturalSize.height)) { buffer, time in made = buffer; second = time; return false }
      guard let buffer = made, let frame = ProFrame(buffer, second, gpu) else { say("FEHLER: kein Bild aus \(name)"); continue }
      let size = track.naturalSize, shape = lies % 180 == 0 ? size.width / size.height : size.height / size.width
      began = Date()
      guard let depth = net.map(frame.sheet, lies: lies, shape: shape) else { say("FEHLER: keine Tiefe"); continue }
      say("\(name): Tiefe \(depth.width)x\(depth.height) in \(String(format: "%.0f", -began.timeIntervalSinceNow * 1000)) ms")
      let w = depth.width, h = depth.height
      var pictures = [CGImage?]()
      for eye in [nil, SIMD2<Float>(-ProGaze.reach, 0), SIMD2<Float>(0, 0), SIMD2<Float>(ProGaze.reach, 0)] {
        guard let paper = ProGPU.buffer(w, h), let sheet = gpu.sheet(paper), let work = gpu.queue.makeCommandBuffer() else { continue }
        if let eye = eye {
          var film = frame.sheet
          if lies != 0, let flat = brush.sheet("U", (w, h), .bgra8Unorm) { brush.show(film, flat, turn: lies, work); film = flat }
          brush.draw("VIEW", sheet, [film, depth], work, SIMD4(eye.x, eye.y, 0.35, 0.955))
        } else { brush.show(depth, sheet, work) }
        work.commit(); work.waitUntilCompleted()
        pictures.append(picture(paper))
      }
      save(row(pictures, 220), "tiefe-" + (name as NSString).lastPathComponent.prefix(while: { $0 != "." }))
    }
  }

  // MARK: The network for larger pictures

  static func fine() throws {
    guard let gpu = ProGPU.shared else { return }
    var began = Date()
    guard let net = ProFine.shared(gpu) else { say("FEHLER: kein Netz"); return }
    say(String(format: "Netz geladen in %.1f s", -began.timeIntervalSinceNow))
    say("Stücke: 512 \(ProFine.places(512)), 720 \(ProFine.places(720)), 1080 \(ProFine.places(1080)), 1920 \(ProFine.places(1920)) \(ProFine.cuts(ProFine.places(1920), 1920))")
    for (name, at) in [("frau.mp4", 1.5), ("laden.mp4", 4.0), ("raster/r1890x1070.mp4", 0.5)] {
      let place = name.contains("/") ? films + "/../" + name : name, (asset, track) = film(place), brush = ProBrush(gpu), size = track.naturalSize
      var made: CVPixelBuffer?
      try ProTiny.read(asset, track, from: at, to: at + 1, width: Int(size.width), height: Int(size.height)) { buffer, _ in made = buffer; return false }
      guard let buffer = made, let frame = ProFrame(buffer, at, gpu) else { say("FEHLER: kein Bild aus \(name)"); continue }
      let w = frame.sheet.width, h = frame.sheet.height
      began = Date()
      guard let big = net.enlarge(frame.sheet, (w * 4, h * 4)) else { say("FEHLER: \(name) nicht vergrößert"); continue }
      let took = -began.timeIntervalSinceNow, pieces = ProFine.places(w).count * ProFine.places(h).count
      func shown(_ paint: (MTLTexture, MTLCommandBuffer) -> Void, _ w: Int, _ h: Int) -> CGImage? {
        guard let paper = ProGPU.buffer(w, h), let sheet = gpu.sheet(paper), let work = gpu.queue.makeCommandBuffer() else { return nil }
        paint(sheet, work)
        work.commit()
        work.waitUntilCompleted()
        return picture(paper)
      }
      guard let small = shown({ (to: MTLTexture, work: MTLCommandBuffer) in brush.show(big, to, work) }, w, h), let old = picture(buffer) else { continue }
      say("\(name): \(w)x\(h) wird \(big.width)x\(big.height), \(pieces) Stücke in \(String(format: "%.1f", took)) s; wieder klein: " + gap(bytes(small, w, h), bytes(old, w, h)))
      let out = CGSize(width: w * 4, height: h * 4), stored = CGSize(width: w, height: h)
      let one = shown({ (to: MTLTexture, work: MTLCommandBuffer) in brush.show(frame.sheet, to, work) }, w * 4, h * 4)
      let two = shown({ (to: MTLTexture, work: MTLCommandBuffer) in brush.show(brush.look(.sharp, frame.sheet, seen: stored, out: out, seed: 1, work), to, work) }, w * 4, h * 4)
      let last = shown({ (to: MTLTexture, work: MTLCommandBuffer) in brush.show(big, to, work) }, w * 4, h * 4), three: [CGImage?] = [one, two, last], edge = h * 4 * 45 / 100
      let part = CGRect(x: w * 4 * 40 / 100, y: h * 4 * 15 / 100, width: edge, height: edge)
      save(row(three.map { $0?.cropping(to: part) }, 500), "fein-" + (name as NSString).lastPathComponent.prefix(while: { $0 != "." }))
    }
  }

  static func four() throws {
    var plans = [("vier-einfach", ProFilmJob.Plan(url: url("frau.mp4"))), ("vier-weich", ProFilmJob.Plan(url: url("gehen.mp4"))), ("vier-folgen", ProFilmJob.Plan(url: url("gehen.mp4"))), ("vier-schnell", ProFilmJob.Plan(url: url("frau.mp4")))]
    for i in plans.indices { (plans[i].1.four, plans[i].1.from, plans[i].1.to) = (true, 4, 4.4) }
    plans[1].1.smooth = true
    plans[2].1.trail = ProTrail(step: 0.1, places: (0..<70).map { 0.65 - Float($0) * 0.004 })
    plans[3].1.quick = true
    var rows = [CGImage?]()
    for (name, plan) in plans {
      guard let file = try run(plan, name), let new = still(AVURLAsset(url: file), 0.2) else { say("FEHLER: \(name)"); continue }
      rows.append(new)
    }
    save(row(rows, 330), "vier-alle")
  }

  // MARK: Saving films

  static func run(_ plan: ProFilmJob.Plan, _ name: String) throws -> URL? {
    guard let gpu = ProGPU.shared else { return nil }
    let job = try ProFilmJob(plan, gpu, stem: name, folder: URL(fileURLWithPath: out)), done = DispatchSemaphore(value: 0), began = Date()
    var result: Result<URL, Error>?
    DispatchQueue.main.async { job.start(progress: { _ in }) { result = $0; done.signal() } }
    guard done.wait(timeout: .now() + 400) == .success, let now = result else { say("FEHLER: \(name) hängt"); return nil }
    switch now {
    case .failure(let error): say("FEHLER: \(name): \(error)"); return nil
    case .success(let file):
      let asset = AVURLAsset(url: file), track = asset.tracks(withMediaType: .video).first, reader = try AVAssetReader(asset: asset)
      var times = [Double]()
      if let track = track {
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        while let piece = output.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(piece) > 0 { times.append(CMSampleBufferGetOutputPresentationTimeStamp(piece).seconds) } }
      }
      times.sort()
      let steps = zip(times.dropFirst(), times).map { $0 - $1 }, sound = asset.tracks(withMediaType: .audio).first
      say("\(name): \(Int(track?.naturalSize.width ?? 0))x\(Int(track?.naturalSize.height ?? 0)), \(String(format: "%.3f s, Bild %.3f s, Ton %.3f s", asset.duration.seconds, track?.timeRange.duration.seconds ?? -1, sound?.timeRange.duration.seconds ?? -1)), \(times.count) Bilder ab " +
          String(format: "%.4f, Schritte %.4f bis %.4f; ", times.first ?? -1, steps.min() ?? -1, steps.max() ?? -1) + String(format: "%.1f s gerechnet, Netz %@, %.1f MB", -began.timeIntervalSinceNow, job.usedFine ? "ja" : "nein", Double((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) / 1e6))
      return file
    }
  }

  static func jobs() throws {
    let formats = films + "/../formate/", raster = films + "/../raster/"
    var plans = [(String, ProFilmJob.Plan, Double)]()
    func add(_ name: String, _ file: String, _ at: Double, _ change: (inout ProFilmJob.Plan) -> Void = { _ in }) { var p = ProFilmJob.Plan(url: url(file)); change(&p); plans.append((name, p, at)) }
    add("gleich", formats + "h264.mp4", 1)
    add("gleich-gedreht", raster + "gedreht.mp4", 0.6)
    add("gleich-prores", formats + "prores.mov", 0.8)
    add("gleich-hvc1", formats + "hvc1.mp4", 0.8)
    add("gleich-hdr", formats + "hdr-hlg.mp4", 0.8)
    add("gleich-dvd-form", raster + "r720x576.mp4", 0.6)
    add("teil", raster + "r1890x1070.mp4", 0.4) { $0.part = CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.7); $0.from = 0.5; $0.to = 1.7 }
    add("spiegel", raster + "r1890x1070.mp4", 0.4) { $0.part = CGRect(x: 0.05, y: 0.2, width: 0.6, height: 0.5); $0.mirror = true }
    add("kopf", raster + "r1890x1070.mp4", 0.4) { $0.part = CGRect(x: 0.05, y: 0.2, width: 0.6, height: 0.5); $0.flip = true }
    add("dreh90", raster + "r1890x1070.mp4", 0.4) { $0.part = CGRect(x: 0.05, y: 0.2, width: 0.6, height: 0.5); $0.turn = 90 }
    add("dreh270", raster + "gedreht.mp4", 0.4) { $0.part = CGRect(x: 0.05, y: 0.2, width: 0.6, height: 0.5); $0.turn = 270; $0.mirror = true }
    for (name, plan, at) in plans {
      guard let file = try run(plan, name), let old = still(AVURLAsset(url: plan.url), plan.from + at), let new = still(AVURLAsset(url: file), at) else { say("FEHLER: \(name) ohne Bild"); continue }
      let a = bytes(old, new.width, new.height, plan.part, mirror: plan.mirror, flip: plan.flip, turn: plan.turn), b = bytes(new, new.width, new.height)
      say("  " + gap(b, a))
      if name == "dreh270" || name == "gleich-hdr" { save(row([old, new], 220), "job-" + name) }
    }
    // The looks: only looked at, and that the colours stay.
    var looks = [still(film("frau.mp4").0, 1.5)]
    for style in ProStyle.allCases {
      var p = ProFilmJob.Plan(url: url("frau.mp4"))
      (p.style, p.to) = (style, 2)
      guard let file = try run(p, "look-" + style.rawValue), let old = still(AVURLAsset(url: p.url), 1.5), let new = still(AVURLAsset(url: file), 1.5) else { continue }
      say("  " + gap(bytes(new, 768, 432), bytes(old, 768, 432)))
      looks.append(new)
    }
    save(row(looks, 230), "job-looks")
    var four = ProFilmJob.Plan(url: url("frau.mp4"))
    (four.four, four.to) = (true, 1)
    if let file = try run(four, "vier"), let old = still(AVURLAsset(url: four.url), 0.5), let new = still(AVURLAsset(url: file), 0.5) {
      say("  " + gap(bytes(new, 768, 432), bytes(old, 768, 432)))
      let r = CGRect(x: new.width * 38 / 100, y: new.height * 18 / 100, width: new.width / 5, height: new.width / 5), s = CGRect(x: old.width * 38 / 100, y: old.height * 18 / 100, width: old.width / 5, height: old.width / 5)
      save(row([old.cropping(to: s), new.cropping(to: r)], 500), "job-vier")
    }
    // Everything at once
    var all = ProFilmJob.Plan(url: url("gehen.mp4"))
    (all.style, all.smooth, all.from, all.to) = (.digicam, true, 1, 3)
    all.trail = ProTrail(step: 0.1, places: (0..<70).map { 0.65 - Float($0) * 0.004 })
    if let file = try run(all, "alles") { save(row([0.2, 1.0, 1.8].map { still(AVURLAsset(url: file), $0) }, 300), "job-alles") }
  }

  // MARK: Butterweich

  /// Where the orange ball is.
  static func ball(_ buffer: CVPixelBuffer) -> (Double, Double)? {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer), base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    var x = 0.0, y = 0.0, n = 0.0
    for j in 0..<h { for i in 0..<w { let p = base + j * row + i * 4; if p[2] > 205, p[1] < 160, p[0] < 95 { x += Double(i); y += Double(j); n += 1 } } }
    return n > 200 ? (x / n + 0.5, y / n + 0.5) : nil
  }

  static func smooth() throws {
    for name in ["fahrt.mp4", "fahrt-vfr.mp4"] {
      var plan = ProFilmJob.Plan(url: url(name))
      plan.smooth = true
      guard let file = try run(plan, "glatt-" + name.prefix(while: { $0 != "." })) else { continue }
      for (what, place) in [("vorher", url(name)), ("nachher", file)] {
        let asset = AVURLAsset(url: place), track = asset.tracks(withMediaType: .video)[0]
        var rows = [(Double, Double, Double)]()
        try ProTiny.read(asset, track, from: 0, to: 10, width: 640, height: 360) { buffer, time in if let b = ball(buffer) { rows.append((time, b.0, b.1)) }; return true }
        // The ball drives evenly. What is left after a straight line is the mistake.
        let n = Double(rows.count), mt = rows.reduce(0) { $0 + $1.0 } / n, mx = rows.reduce(0) { $0 + $1.1 } / n
        let slope = rows.reduce(0) { $0 + ($1.0 - mt) * ($1.1 - mx) } / rows.reduce(0) { $0 + ($1.0 - mt) * ($1.0 - mt) }
        let far = rows.map { abs($0.1 - mx - slope * ($0.0 - mt)) }, steps = zip(rows.dropFirst(), rows).map { $0.1 - $1.1 }
        say("  \(name) \(what): \(rows.count) Bilder mit Ball, \(String(format: "%.1f Punkte je Sekunde, Fehler Mitte %.2f, größter %.2f Punkte; Schritt von %.2f bis %.2f", slope, far.reduce(0, +) / n, far.max() ?? -1, steps.min() ?? 0, steps.max() ?? 0))")
      }
      save(row([0.51, 0.52, 0.53, 1.71, 2.31].map { still(AVURLAsset(url: file), $0) }, 200), "glatt-" + name.prefix(while: { $0 != "." }))
    }
  }

  // MARK: Mehr davon

  static func kin() {
    let names = ["frau.mp4", "gehen.mp4", "laden.mp4", "kreis.mp4", "fahrt.mp4", "gerade.mp4"], began = Date(), all = names.map { ProPrint.of(url($0)) }
    say(String(format: "%.2f s je Clip", -began.timeIntervalSinceNow / Double(names.count)))
    for (i, a) in all.enumerated() { say(names[i].padding(toLength: 12, withPad: " ", startingAt: 0) + all.map { b in a.flatMap { x in b.map { String(format: "%6.2f", x.far($0)) } } ?? "  -  " }.joined()) }
  }

  /// Says what is wrong with an edit.
  final class Judge: NSObject, AVVideoCompositionValidationHandling {
    func videoComposition(_ v: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidValueForKey key: String) -> Bool { say("  UNGÜLTIG: Wert \(key)"); return true }
    func videoComposition(_ v: AVVideoComposition, shouldContinueValidatingAfterFindingEmptyTimeRange r: CMTimeRange) -> Bool { say("  UNGÜLTIG: leer \(r.start.seconds) bis \(r.end.seconds)"); return true }
    func videoComposition(_ v: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTimeRangeIn i: AVVideoCompositionInstructionProtocol) -> Bool { say("  UNGÜLTIG: Zeit \(i.timeRange.start.seconds) bis \(i.timeRange.end.seconds)"); return true }
    func videoComposition(_ v: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTrackIDIn i: AVVideoCompositionInstructionProtocol, layerInstruction: AVVideoCompositionLayerInstruction, asset: AVAsset) -> Bool { say("  UNGÜLTIG: Spur"); return true }
  }

  // MARK: The film on the beat

  static func taktFilm() throws {
    let png = URL(fileURLWithPath: out + "/bild.png")
    save(still(film("gerade.mp4").0, 2), "bild")
    let still = try ProTaktFilm.film(png), files = [url("gehen.mp4"), url("frau.mp4"), still, url("laden.mp4"), url("kreis.mp4")]
    let clips = try files.map { try ProMovie.Clip($0) }, song = url("takt-120.m4a"), rhythm = try ProRhythm(song), long = AVURLAsset(url: song).duration.seconds
    for (every, whole) in [(4, false), (2, false), (4, true)] {
      let shots = ProTaktFilm.plan(clips.enumerated().map { $0.offset == 2 ? nil : $0.element.range.duration.seconds }, rhythm, every: every, song: long, whole: whole)
      let begin = rhythm.changes(every).first ?? 0, (movie, edit) = try ProTaktFilm.make(shots, clips, song: song, from: begin)
      say("alle \(every), \(whole ? "ganzes Lied" : "jeder einmal"): \(shots.count) Schnitte, erster Schlag \(String(format: "%.3f", begin)), Film \(String(format: "%.3f", movie.duration.seconds)) s, \(Int(edit.renderSize.width))x\(Int(edit.renderSize.height)), gültig \(edit.isValid(for: movie, timeRange: CMTimeRange(start: .zero, duration: movie.duration), validationDelegate: Judge())), Spuren \(movie.tracks.map { "\($0.mediaType.rawValue) \($0.timeRange.duration.value)/\($0.timeRange.duration.timescale)" }), Ende \(edit.instructions.last.map { "\($0.timeRange.end.value)/\($0.timeRange.end.timescale)" } ?? "-")")
      if whole { continue }
      let job = try ProJob(movie.copy() as! AVComposition, edit: edit, stem: "takt-\(every)", folder: URL(fileURLWithPath: out)), done = DispatchSemaphore(value: 0)
      var file: URL?
      DispatchQueue.main.async { job.start(progress: { _ in }) { if case .success(let u) = $0 { file = u } else { say("FEHLER: \($0)") }; done.signal() } }
      done.wait()
      guard let made = file else { continue }
      let asset = AVURLAsset(url: made), track = asset.tracks(withMediaType: .video)[0]
      var old: [UInt8]?, cuts = [Double]()
      try ProTiny.read(asset, track, from: 0, to: 100, width: 320, height: 180) { buffer, time in let now = ProSmooth.tiny(buffer); if let old = old, ProSmooth.other(old, now) { cuts.append(time) }; old = now; return true }
      say("  Szenenwechsel bei " + cuts.map { String(format: "%.3f", $0) }.joined(separator: " ") + "; geplant " + shots.dropFirst().map { String(format: "%.3f", $0.at) }.joined(separator: " ") + String(format: "; Datei %.3f s, Ton %d", asset.duration.seconds, asset.tracks(withMediaType: .audio).count))
      save(row(shots.map { Self.still(asset, $0.at + 0.4) }, 170), "taktfilm-\(every)")
    }
  }
}
