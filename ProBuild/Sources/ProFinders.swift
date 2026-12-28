//
//  ProFinders.swift
//  IINA Pro
//
//  The menu "Clips": endless loops, following somebody, and more clips that look alike.
//

import AVFoundation
import Cocoa
import Vision

/// A search through a film with a progress window. It makes no file.
private final class ProSearch: ProTask {
  private let work: (@escaping (Double) -> Bool) throws -> Void
  private let lock = NSLock()
  private var stopped = false

  init(_ work: @escaping (@escaping (Double) -> Bool) throws -> Void) { self.work = work }

  func start(progress: @escaping (Double) -> Void, done: @escaping (Result<URL, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var told = 0.0
      let result = Result { () -> URL in
        try work { value in
          if value - told > 0.01 { told = value; DispatchQueue.main.async { progress(value) } }
          self.lock.lock()
          defer { self.lock.unlock() }
          return !self.stopped
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.stopped { throw ProMovieError.cancelled }
        return URL(fileURLWithPath: "/")
      }
      DispatchQueue.main.async { done(result) }
    }
  }

  func cancel() {
    lock.lock()
    stopped = true
    lock.unlock()
  }
}

// MARK: - Nahtlose Schleife

enum ProSeam {
  /// Sets A and B at the best places. ⌘E saves the part.
  static func find(_ p: PlayerCore) {
    guard p.info.state.loaded, let url = p.info.currentURL, url.isFileURL else { NSSound.beep(); return }
    let now = p.mpv.getDouble(MPVProperty.timePos)
    p.magic.tell("Looking for the best place …")
    ProRender.open(p, url) { file, copy in
      DispatchQueue.global(qos: .userInitiated).async {
        let asset = AVURLAsset(url: file), length = asset.duration.seconds
        var film = [ProTiny]()
        // Of a long film only the part around the current place.
        let from = length > 60 ? max(0, min(now - 20, length - 40)) : 0, to = length > 60 ? from + 40 : length
        if let track = asset.tracks(withMediaType: .video).first {
          try? ProTiny.read(asset, track, from: from, to: to) { buffer, time in
            if let one = ProTiny(buffer, time) { film.append(one) }
            return true
          }
        }
        let loop = ProLoopFinder.find(film, least: max(0.8, min(6, (to - from) * 0.3)))
        withExtendedLifetime(copy) {}
        DispatchQueue.main.async {
          guard p.info.state.loaded, p.info.currentURL == url else { return }
          guard let loop = loop else { p.magic.tell("The video is too short for a loop"); return }
          // Zero would mean that no point is set.
          p.proLoop(max(0.001, loop.from), loop.to)
          p.seek(absoluteSecond: max(0.001, loop.from))
          p.resume()
          let part = ProGlass.time(loop.from) + " to " + ProGlass.time(loop.to)
          p.magic.tell(loop.jump < 2.2 ? "Seamless loop: " + part : loop.jump < 5 ? "Almost seamless: " + part : "It can’t be fully seamless here. Best place: " + part)
        }
      }
    }
  }
}

// MARK: - Folgen

enum ProFollow {
  static func toggle(_ p: PlayerCore) {
    if p.magic.wish.trail != nil { p.magic.change { $0.trail = nil }; p.magic.tell("Follow off"); return }
    guard let film = p.engine.film, film.hasPicture, let url = p.info.currentURL else { p.magic.tell("Follow works with MP4 and MOV"); return }
    let side = film.turn % 180 != 0, ratio = side ? film.size.height / max(1, film.size.width) : film.size.width / max(1, film.size.height)
    guard ratio > 0.7 else { p.magic.tell("The video is upright already"); return }
    let step = film.length > 1200 ? 0.2 : 0.1
    var seen = [ProTracker.Moment](), people = [ProTracker.Person]()
    let search = ProSearch { progress in
      guard let track = film.asset.tracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
      seen = try ProTracker.look(film.asset, track, turn: film.turn, step: step, progress)
      people = ProTracker.people(seen)
    }
    ProProgress.run("Follow: looking for people", search, quiet: true) { done in
      guard done != nil, p.info.state.loaded, p.info.currentURL == url else { return }
      guard let best = people.first, best.weight > 0.01 else { p.magic.tell("No person was found in this video"); return }
      let now = Int((p.mpv.getDouble(MPVProperty.timePos) / step).rounded())
      // Only people that matter, and only if they can be seen right now.
      let here = people.prefix(6).filter { $0.weight > best.weight * 0.3 && $0.boxes.keys.contains { abs($0 - now) <= 3 } }
      func take(_ person: ProTracker.Person) {
        var trail = ProTrail(step: step)
        trail.places = ProTracker.way(seen, person, people.filter { $0.boxes != person.boxes }, step: step, width: min(1, trail.shape / Double(ratio)))
        p.magic.change { $0.trail = trail }
        p.magic.tell("Follow: “Save with Effects” saves it upright")
      }
      if here.count < 2 { take(best); return }
      p.pause()
      ProChooser.show(p, here.compactMap { person in person.boxes.min { abs($0.key - now) < abs($1.key - now) }.map { ($0.value, { take(person); p.resume() }) } })
    }
  }
}

/// Frames around the people in the picture. A click chooses one.
private final class ProChooser: NSView {
  private static weak var current: ProChooser?
  private let player: PlayerCore, url: URL?
  private var rows: [(box: ProTracker.Box, work: () -> Void)], over: Int?, keys: Any?, timer: Timer?, area: NSTrackingArea?

  static func show(_ p: PlayerCore, _ rows: [(ProTracker.Box, () -> Void)]) {
    current?.close()
    guard let content = p.mainWindow.window?.contentView else { return }
    let view = ProChooser(content.bounds, p, rows)
    view.autoresizingMask = [.width, .height]
    content.addSubview(view, positioned: .above, relativeTo: nil)
    current = view
    view.watch()
  }

  private init(_ frame: NSRect, _ p: PlayerCore, _ rows: [(ProTracker.Box, () -> Void)]) {
    (player, url, self.rows) = (p, p.info.currentURL, rows.map { (box: $0.0, work: $0.1) })
    super.init(frame: frame)
  }
  required init?(coder: NSCoder) { return nil }

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func watch() {
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self, event.window === self.window, event.keyCode == 53 else { return event }
      self.close()
      return nil
    }
    let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      // Whoever plays on or takes another film has decided otherwise.
      if self.player.info.state == .playing || self.player.info.currentURL != self.url { self.close() }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  private func close() {
    if let k = keys { NSEvent.removeMonitor(k) }
    keys = nil
    timer?.invalidate()
    removeFromSuperview()
  }

  private var picture: CGRect {
    let video = player.mainWindow.videoView
    return convert(video.screen.picture, from: video.screen)
  }

  private func rect(_ box: ProTracker.Box) -> NSRect {
    let p = picture
    return NSRect(x: p.minX + CGFloat(box.x - box.w / 2) * p.width, y: p.minY + CGFloat(box.y - box.h / 2) * p.height, width: CGFloat(box.w) * p.width, height: CGFloat(box.h) * p.height)
      .insetBy(dx: -4, dy: -4).intersection(p.insetBy(dx: 3, dy: 3))
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let old = area { removeTrackingArea(old) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(next)
    area = next
  }

  private func hit(_ event: NSEvent) -> Int? {
    let p = convert(event.locationInWindow, from: nil)
    // The smallest frame lies in front.
    return rows.indices.filter { rect(rows[$0].box).contains(p) }.min { rows[$0].box.w * rows[$0].box.h < rows[$1].box.w * rows[$1].box.h }
  }
  override func mouseMoved(with event: NSEvent) { let next = hit(event); if next != over { over = next; needsDisplay = true } }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    guard let i = hit(event) else { return }
    let work = rows[i].work
    close()
    work()
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor(white: 0, alpha: 0.35).setFill()
    bounds.fill(using: .sourceOver)
    for (i, row) in rows.enumerated() {
      let r = rect(row.box), on = i == over, ring = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
      NSColor(white: 1, alpha: on ? 0.22 : 0.08).setFill()
      ring.fill()
      ring.append(NSBezierPath(roundedRect: r.insetBy(dx: on ? 4 : 2.5, dy: on ? 4 : 2.5), xRadius: 9, yRadius: 9))
      ring.windingRule = .evenOdd
      ProGlass.gradient([(NSColor(pro: 0x4FD5F3), 0), (NSColor(pro: 0xA98BFF), 1)], ring, 90)
    }
    let text = "Click the person the picture should follow", font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    let w = min(bounds.width - 20, ceil((text as NSString).size(withAttributes: [.font: font]).width) + 40), pill = NSRect(x: bounds.midX - w / 2, y: 18, width: w, height: 38)
    ProGlass.gradient([(NSColor(pro: 0x141A3C, 0.92), 0), (NSColor(pro: 0x0B1748, 0.92), 1)], NSBezierPath(roundedRect: pill, xRadius: 19, yRadius: 19), 90)
    ProGlass.text(text, pill.insetBy(dx: 14, dy: 0), font, .white, .center)
  }
}

// MARK: - Mehr davon

enum ProKin {
  static func open(_ p: PlayerCore) {
    if let url = ProImageWindow.active?.current { open(url, .image); return }
    guard let url = p.info.currentURL, url.isFileURL else { NSSound.beep(); return }
    open(url, .video)
  }

  static func open(_ url: URL, _ kind: ProKind) { ProGallery.open(url.deletingLastPathComponent(), player: PlayerCore.active, kind: kind, like: url) }
}

// MARK: - Intro überspringen

/// Looks at the beginning of a film while it opens and goes on behind the intro. The file stays as it is, and going back to 0 shows everything.
enum ProSkip {
  /// Somebody may be on to the next film before the answer is there.
  private final class Ticket {
    private let lock = NSLock()
    private var left = false, finished = false
    /// Where the intro ends, for the rounds of a loop. Only for the main thread.
    var end = 0.0
    /// Another film is there.
    var gone: Bool {
      get { lock.lock(); defer { lock.unlock() }; return left }
      set { lock.lock(); left = newValue; lock.unlock() }
    }
    /// The film already goes on behind its intro.
    var done: Bool {
      get { lock.lock(); defer { lock.unlock() }; return finished }
      set { lock.lock(); finished = newValue; lock.unlock() }
    }
  }

  private static let now = DispatchQueue(label: "local.iinapro.intro", qos: .userInitiated, attributes: .concurrent)
  private static let rest = DispatchQueue(label: "local.iinapro.intro.rest", qos: .utility)
  /// Only as long as the app runs, nothing of it is written down. 0: no intro.
  private static var known = [String: Double]()
  private static var tickets = [ObjectIdentifier: Ticket]()
  private static let heads: NSCache<NSString, ProPrelude> = {
    let cache = NSCache<NSString, ProPrelude>()
    cache.countLimit = 40
    return cache
  }()

  static func loaded(_ p: PlayerCore) {
    tickets[ObjectIdentifier(p)]?.gone = true
    tickets[ObjectIdentifier(p)] = nil
    guard ProOption.skipIntro.enabled, let url = p.info.currentURL, url.isFileURL, p.info.vid != 0 else { return }
    let ticket = Ticket(), began = Date(), length = p.info.videoDuration?.second ?? 0
    tickets[ObjectIdentifier(p)] = ticket
    // The other films of the folder come into the list a little later.
    func soon(_ what: @escaping ([URL]) -> Void) {
      ProMain.later(max(0, 1.5 - Date().timeIntervalSince(began))) {
        if !ticket.gone { what(neighbours(p, url)) }
      }
    }
    if length >= 12 {
      let name = key(url)
      if let end = known[name] {
        // The old position comes back first, if there is one.
        ProMain.later(0.12) { jump(p, url, end, ticket, began) }
      } else {
        now.async {
          guard !ticket.gone else { return }
          let film = open(url, all: false, until: 25), read = Date().timeIntervalSince(began), said = film.map { shown(url, $0) } ?? .nothing
          let end: Double
          switch said {
          case .end(let time, let guessed): end = guessed ? fair(time, length) : time
          case .never: end = 0
          case .nothing: end = fair(find(film, ticket), length)
          }
          guard !ticket.gone else { return }
          p.log(String(format: "Intro search: %.1f s of the film in %.2f s, answer %.2f after %.2f s", film?.times.last ?? -1, read, end, Date().timeIntervalSince(began)))
          DispatchQueue.main.async {
            guard case .nothing = said, end == 0, let head = film else {
              known[name] = end
              jump(p, url, end, ticket, began)
              return
            }
            soon { others in
              rest.async {
                var found = 0.0
                if ProOption.remember.enabled {
                  found = ProOpenings.shared.again(url, head, more: { file, seconds in ticket.gone ? nil : open(file, all: true, until: seconds) }) { film in { look(film, $0, $1, ticket) } }
                }
                if found == 0, length >= 45 { found = shared(url, head, others, ticket) }
                let end = fair(found, length)
                guard !ticket.gone else { return }
                DispatchQueue.main.async {
                  known[name] = end
                  jump(p, url, end, ticket, began)
                }
              }
            }
          }
        }
      }
    }
    // The next film should begin at the right place at once.
    soon { others in
      guard let next = others.first else { return }
      let name = key(next)
      guard known[name] == nil else { return }
      rest.async {
        // 0 when only mpv can read it.
        let long = AVURLAsset(url: next).duration.seconds
        guard !ticket.gone, !(long > 0 && long < 12) else { return }
        guard let film = open(next, all: false, until: 25) else { return }
        let end: Double
        switch shown(next, film) {
        case .end(let time, let guessed): end = guessed && long > 0 ? fair(time, long) : time
        case .never: return
        case .nothing: end = fair(find(film, ticket), long > 0 ? long : .infinity)
        }
        // Without one it is looked at again together with its neighbours.
        if end > 0 { DispatchQueue.main.async { known[name] = end } }
      }
    }
  }

  /// Nobody has shown this one, so it has to be the smaller part of the film.
  private static func fair(_ end: Double, _ length: Double) -> Double { length > end * 2 && length > end + 5 ? end : 0 }

  private static func shown(_ url: URL, _ film: ProPrelude) -> ProOpenings.Answer {
    ProOpenings.shared.shown(film) { open(url, all: true, until: min(ProPrelude.window + 30, $0)) }
  }

  // MARK: Shown by hand

  /// The key I: the intro ends here. From now on every film that begins like this one starts behind it.
  static func learn(_ p: PlayerCore) {
    let at = p.mpv.getDouble(MPVProperty.timePos)
    guard let url = p.info.currentURL, url.isFileURL, p.info.vid != 0, at >= 0.7, at <= 90 else {
      p.magic.tell("Press I right after the intro")
      return
    }
    teach(p, url, until: at + 1) { film in
      guard let end = ProOpenings.shared.learn(url, film, at: at) else { return nil }
      return (end, "Intro learned · " + ProGlass.time(end))
    }
  }

  /// Something was skipped that belongs to the film.
  static func never(_ p: PlayerCore) {
    guard let url = p.info.currentURL, url.isFileURL, p.info.vid != 0 else { return }
    teach(p, url, until: 11) { film in
      ProOpenings.shared.never(url, film)
      return (0, "This beginning is never skipped")
    }
    p.seek(absoluteSecond: 0)
  }

  private static func teach(_ p: PlayerCore, _ url: URL, until: Double, _ what: @escaping (ProPrelude) -> (Double, String)?) {
    now.async {
      let answer = open(url, all: true, until: until).flatMap(what)
      DispatchQueue.main.async {
        guard let (end, text) = answer else { p.magic.tell("This beginning can’t be learned"); return }
        // The answers for all other films may be different now.
        known = [key(url): end]
        p.log("Intro learned: \(end)")
        guard p.info.currentURL == url else { return }
        if let ticket = tickets[ObjectIdentifier(p)] { ticket.end = end; ticket.done = true; p.engine.lapMoved() }
        p.magic.tell(text + (ProOption.skipIntro.enabled ? "" : " · Skip Intro is off"))
      }
    }
  }

  private static func jump(_ p: PlayerCore, _ url: URL, _ end: Double, _ ticket: Ticket, _ began: Date) {
    let length = p.info.videoDuration?.second ?? 0
    guard end > 0, !ticket.gone, !ticket.done, length > end + 2 else { return }
    // Even if the answer is too late for this round, the next one begins behind the intro.
    ticket.end = end
    defer { p.engine.lapMoved() }
    guard ProOption.skipIntro.enabled, p.info.state.loaded, p.info.currentURL == url, p.info.abLoopStatus == .cleared else { return }
    let place = p.mpv.getDouble(MPVProperty.timePos)
    // Whoever has gone somewhere else already stays there.
    guard place < end - 0.2, place <= Date().timeIntervalSince(began) * max(1, p.info.playSpeed) + 1 else { return }
    ticket.done = true
    p.log("Intro ends at \(end)")
    p.seek(absoluteSecond: end + 0.0005)
    p.magic.tell("Intro skipped · " + ProGlass.time(end))
  }

  /// Where a new round of the whole film begins.
  static func start(_ p: PlayerCore) -> Double {
    guard ProOption.skipIntro.enabled, let ticket = tickets[ObjectIdentifier(p)], !ticket.gone else { return 0 }
    return ticket.end
  }

  /// mpv always goes back to 0 by itself. `asked`: when the last jump was wanted by somebody.
  static func turned(_ p: PlayerCore, asked: Double) {
    let end = start(p)
    guard end > 0, ProcessInfo.processInfo.systemUptime - asked > 0.6, p.info.abLoopStatus == .cleared,
          let loop = p.mpv.real("loop-file"), loop != "no", loop != "0", p.mpv.getDouble(MPVProperty.timePos) < min(0.5, end - 0.2) else { return }
    p.log("Next round behind the intro at \(end)")
    p.seek(absoluteSecond: end + 0.0005)
  }

  private static func key(_ url: URL) -> String {
    let data = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    return "\(url.path)|\(data?.fileSize ?? 0)|\(data?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
  }

  /// The other films of the list, the next one first.
  private static func neighbours(_ p: PlayerCore, _ url: URL) -> [URL] {
    let all = p.info.playlist.map { URL(fileURLWithPath: $0.filename) }.filter { ProKind.of($0) == .video }
    guard let here = all.firstIndex(where: { $0.path == url.path }), all.count > 1 else { return [] }
    var list = [URL]()
    for step in 1...min(8, all.count - 1) {
      for i in [here + step, here - step] {
        let other = all[(i % all.count + all.count) % all.count]
        if other.path != url.path, !list.contains(other) { list.append(other) }
      }
    }
    return list
  }

  // MARK: Reading

  /// `all`: the whole minute, otherwise only until it is clear that nothing comes any more.
  private static func open(_ url: URL, all: Bool, until: Double = ProPrelude.window, enough: ((ProPrelude, Double) -> Bool)? = nil) -> ProPrelude? {
    let asset = AVURLAsset(url: url)
    if let track = asset.tracks(withMediaType: .video).first {
      let turned = abs(track.preferredTransform.b) > 0.5, upright = track.naturalSize.height > track.naturalSize.width
      // A film that lies on its side comes from a phone.
      guard !turned else { return nil }
      let film = ProPrelude(upright: upright), size = ProPrelude.wide
      let done: Void? = try? ProTiny.read(asset, track, from: 0, to: until, width: upright ? size.height : size.width, height: upright ? size.width : size.height) { buffer, time in
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return true }
        film.add(base.assumingMemoryBound(to: UInt8.self), row: CVPixelBufferGetBytesPerRow(buffer), time: time)
        return !(enough?(film, time) ?? (!all && film.isEnough(time)))
      }
      if done != nil, film.count > 0 { return film }
    }
    final class Box {
      let film = ProPrelude(), enough: (ProPrelude, Double) -> Bool
      init(_ enough: @escaping (ProPrelude, Double) -> Bool) { self.enough = enough }
    }
    let box = Box(enough ?? { !all && $0.isEnough($1) })
    let code = pro_first_pictures(url.path, until, Int32(ProPrelude.wide.width), Int32(ProPrelude.wide.height), { who, pixels, row, time in
      guard let who = who, let pixels = pixels else { return 0 }
      let box = Unmanaged<Box>.fromOpaque(who).takeUnretainedValue()
      box.film.add(pixels, row: Int(row), time: time)
      return box.enough(box.film, time) ? 0 : 1
    }, Unmanaged.passUnretained(box).toOpaque())
    return code == 0 && box.film.count > 0 ? box.film : nil
  }

  private static func find(_ film: ProPrelude?, _ ticket: Ticket) -> Double {
    guard let film = film else { return 0 }
    var end = ProIntroFinder.end(film) { look(film, $0, $1, ticket) }
    if end == 0 { end = ProIntroFinder.brand(film) { look(film, $0, $1, ticket) } }
    return end > 0 ? film.times[end] : 0
  }

  /// The same opening in another film of the folder.
  private static func shared(_ url: URL, _ head: ProPrelude, _ others: [URL], _ ticket: Ticket) -> Double {
    var wholes = [ProPrelude?]()
    for other in others {
      guard !ticket.gone else { return 0 }
      let name = key(other) as NSString
      var first = heads.object(forKey: name)
      if first == nil {
        // Two and a half seconds behind the black are enough for a first look.
        first = open(other, all: true, until: 14) { film, time in
          guard let start = film.blank.firstIndex(of: false) else { return false }
          return time - film.times[start] > 2.6
        }
        if let first = first { heads.setObject(first, forKey: name) }
      }
      guard let their = first, ProIntroFinder.isAlike(head, their), !ticket.gone else { continue }
      // Most of them are short. Only when both are still the same after that, more is read.
      for (n, seconds) in [16.0, ProPrelude.window].enumerated() {
        if wholes.count <= n { wholes.append(open(url, all: true, until: seconds)) }
        guard !ticket.gone, let mine = wholes[n], let theirs = open(other, all: true, until: seconds) else { break }
        let end = ProIntroFinder.common(mine, theirs) { look(mine, $0, $1, ticket) }
        // Behind the common part there may be a title of its own.
        if end > 0 { return mine.times[ProIntroFinder.end(mine, start: end) { look(mine, $0, $1, ticket) }] }
        guard ProIntroFinder.isSame(mine, theirs) else { break }
      }
    }
    return 0
  }

  /// Reads what is written there, and sees whether there is a person.
  private static func look(_ film: ProPrelude, _ i: Int, _ care: ProIntroFinder.Care, _ ticket: Ticket) -> ProIntroFinder.Sight {
    let w = film.width * ProPrelude.block, h = film.height * ProPrelude.block
    guard !ticket.gone, let light = film.still(i), let source = CGDataProvider(data: Data(light) as CFData),
          let picture = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return .nothing }
    let handler = VNImageRequestHandler(cgImage: picture, options: [:])
    func letters(_ exact: Bool) -> [VNRecognizedTextObservation] {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = exact ? .accurate : .fast
      request.usesLanguageCorrection = false
      request.minimumTextHeight = 0.015
      try? handler.perform([request])
      return request.results ?? []
    }
    // Somewhere in the middle, a sign in the corner belongs to the film.
    func isCentral(_ r: CGRect) -> Bool { r.width > 0.2 && abs(r.midX - 0.5) < 0.25 && abs(r.midY - 0.5) < 0.3 }
    func brand(_ read: [VNRecognizedTextObservation]) -> Bool { read.contains { isCentral($0.boundingBox) && ProIntroFinder.isBrand($0.topCandidates(1).first?.string ?? "") } }
    if care == .glance {
      let quick = letters(false)
      if brand(quick) { return .brand }
      return quick.contains(where: { isCentral($0.boundingBox) }) && brand(letters(true)) ? .brand : .nothing
    }
    let read = care == .all ? letters(true) : []
    if brand(read) { return .brand }
    let faces = VNDetectFaceRectanglesRequest(), people = VNDetectHumanRectanglesRequest()
    try? handler.perform([faces, people])
    if (faces.results ?? []).contains(where: { $0.confidence > 0.6 && $0.boundingBox.height > 0.08 }) { return .person }
    if (people.results ?? []).contains(where: { $0.confidence > 0.6 && $0.boundingBox.height > 0.2 }) { return .person }
    let words = read.compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.3 }
    return words.contains { $0.string.filter { $0.isLetter }.count >= 3 } ? .writing : .nothing
  }
}
