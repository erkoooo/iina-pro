//
//  ProFinders.swift
//  IINA Pro
//
//  The menu "Clips": endless loops, following somebody, and more clips that look alike.
//

import AVFoundation
import Cocoa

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
