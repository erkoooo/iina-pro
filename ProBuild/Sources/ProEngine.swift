//
//  ProEngine.swift
//  IINA Pro
//
//  Apple's own engine for everything that QuickTime Player plays. mpv keeps the file open without any track: it still owns
//  the list, chapters, loop points, speed and volume, and it goes on at the same place where Apple can't.
//

import AVFoundation
import Cocoa

final class ProEngine: NSObject {
  unowned let player: PlayerCore
  private var mpv: MPVController { player.mpv }
  private var screen: ProScreen { player.mainWindow.videoView.screen }

  /// Apple plays the current file.
  @Atomic private(set) var active = false
  /// What the pause button says while mpv itself has to stand still.
  @Atomic private var hold: Bool? = nil
  /// Apple has reached the end and mpv goes on to the next file.
  @Atomic private(set) var finishing = false

  /// These four are also read while the list is filled in the background. Without a lock such a moment could end the app.
  @Atomic private(set) var reel: ProReel?
  /// Why mpv plays the current file.
  private(set) var reason = ""
  /// The file that mpv is opening. Only on the queue of the mpv events.
  private var check: ProCheck?

  @Atomic private var av: AVQueuePlayer?
  @Atomic private var item: AVPlayerItem?
  private var watch: NSKeyValueObservation?
  private var watches = [NSKeyValueObservation]()
  private var notes = [NSObjectProtocol]()
  private var limit: Timer?
  /// Grows with every file, so that late answers are recognised.
  private var serial = 0
  private var loaded = false, primed = false, shown = false, ended = false, moving = false, inside = true
  /// Where it is jumping to.
  @Atomic private var goal: Double?
  private var before: Double?, marked: Double?
  private var late: String?
  private var sound = 0, picture = 0
  private var streams = [ProStream]()
  private var chosen: (key: String, sound: Int)?
  private var chapter = -1
  /// The factor for a volume above 100 %.
  private let louder = NSMutableData(length: MemoryLayout<Float>.size)!
  private var stalls = [Double]()
  /// A loop jumps without a message.
  private var quiet = false
  /// What follows at the end of the file or at B.
  private struct Lap: Equatable {
    enum Kind { case points, file, list }
    var kind: Kind, start: Double, end: Double
  }
  /// Copies of the film that already wait at the start of the loop. If the film had to jump back itself, every round would begin with a pause.
  private var twins = [(item: AVPlayerItem, watch: NSKeyValueObservation)]()
  private var lapOfTwins: Lap?, alone = false, calm = 0.0
  /// The last B, and where it stopped although it should have gone on.
  private var edge = 0.0, halt = -1.0
  private var wake: Timer?
  /// mpv is jumping to the place where Apple was.
  private(set) var handingOver = false
  /// mpv has only taken over for a function that Apple lacks.
  private var borrowed = false, returning = false
  /// Another file was chosen, so this one must not make a sound any more.
  private var closing = false
  /// Whether places in films are kept. mpv must not note its own place, it stands still.
  @Atomic private var saves: Bool? = nil
  private var savesChanged = false
  /// The file that the crop belongs to, and the crop as mpv writes it.
  @Atomic private var cropOf: (path: String, text: String)? = nil
  /// The picture follows somebody. That takes the place of the crop.
  var trail: ProTrail? {
    didSet {
      guard active, shown, trail != oldValue else { return }
      setPlace()
      if (trail == nil) != (oldValue == nil) || trail?.shape != oldValue?.shape { player.onVideoReconfig() }
    }
  }

  init(_ player: PlayerCore) {
    self.player = player
    super.init()
  }

  /// The sound that Apple plays now.
  var soundTrack: CMPersistentTrackID? { active ? reel?.sounds[sound] : nil }

  // MARK: - For the effects

  /// The film that Apple plays now.
  var film: ProReel? { active ? reel : nil }
  /// It is really moving.
  var goes: Bool { active && shown && hold == false && !ended && !moving && !closing && !finishing }
  /// The part that is played again and again.
  var round: (Double, Double)? { active ? lap.map { ($0.start, $0.end) } : nil }

  func connect(_ tap: ProTap) {
    copies.forEach { tap.add($0) }
    tap.use(item)
  }

  /// A picture that is already on the screen is not handed out again. A jump to the same place helps.
  func nudge() {
    guard active, shown, !goes, !moving, goal == nil, let reel = reel else { return }
    again(min(time, max(0, reel.length - frame / 2)))
  }

  /// The small note in the information about a video.
  var label: String { active ? "Apple" : reason.isEmpty ? "mpv" : "mpv (\(reason))" }
  var holds: Bool { hold != nil }

  // MARK: - Choosing the engine

  /// mpv stops twice while it opens a file: before it reads it and before it chooses the tracks.
  func install() {
    mpv.addHook(.onLoad, hook: MPVHookValue(withBlock: { [weak self] next in
      self?.opening()
      next()
    }))
    mpv.addHook(.onPreLoaded, hook: MPVHookValue(withBlock: { [weak self] next in
      guard let self = self else { next(); return }
      self.decide(next)
    }))
  }

  private var file: URL? {
    guard let path = mpv.real("path"), path.hasPrefix("/") else { return nil }
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue ? URL(fileURLWithPath: path) : nil
  }

  /// The names of the values of a filter come in any order, so only the numbers are compared.
  private var cropNow: String? {
    filter(Constants.FilterName.crop).flatMap(Self.part).map { "\($0.width):\($0.height):\($0.x ?? -1):\($0.y ?? -1)" }
  }

  /// A crop belongs to one video. When the next one opens it goes, unless mpv has just read it from its notes about this very file.
  private func dropCrop() {
    guard let path = mpv.real("path"), let crop = cropNow else { cropOf = nil; return }
    if let old = cropOf, old.path != path, old.text == crop {
      mpv.realCommand("vf remove @" + Constants.FilterName.crop)
      cropOf = nil
    } else { cropOf = (path, crop) }
  }

  func noteCrop() { cropOf = mpv.real("path").flatMap { path in cropNow.map { (path, $0) } } }
  func hasCrop(for path: String) -> Bool { cropOf?.path == path }

  /// Apple may already read the file while mpv opens it.
  private func opening() {
    check = nil
    dropCrop()
    guard let url = file, !ProCheck.endings.contains(url.pathExtension.lowercased()) else { return }
    check = ProCheck(url)
  }

  private func decide(_ next: @escaping () -> Void) {
    let early = check
    check = nil
    let answer: (ProVerdict, [ProStream]) -> Void = { [weak self] verdict, streams in
      // The events of the previous file are waiting on the main thread and come first.
      DispatchQueue.main.async {
        self?.settle(verdict, streams)
        next()
      }
    }
    guard let url = file else { answer(.mpv("Internet"), []); return }
    if UserDefaults.standard.bool(forKey: "ProOnlyMpv") { answer(.mpv("set that way"), []); return }
    let format = mpv.real("file-format") ?? "", streams = readStreams()
    guard !ProCheck.isDirect(format) else { answer(.mpv("Format"), streams); return }
    // A wrong ending confuses Apple, so it is told what mpv has found.
    let type = ProCheck.type(of: format, url)
    let look = type != nil ? ProCheck(url, type: type) : early ?? ProCheck(url)
    look.judge(format: format, length: mpv.real("duration").flatMap(Double.init) ?? .nan, streams: streams) { answer($0, streams) }
  }

  private func readStreams() -> [ProStream] {
    (0..<(mpv.real("track-list/count").flatMap(Int.init) ?? 0)).compactMap { (i: Int) -> ProStream? in
      func field(_ name: String) -> String { mpv.real("track-list/\(i)/\(name)") ?? "" }
      let type = field("type")
      guard type == "video" || type == "audio", field("albumart") != "yes", field("external") != "yes", let id = Int(field("id")) else { return nil }
      return ProStream(id: id, source: Int(field("src-id")) ?? 0, video: type == "video", codec: field("codec"),
                       language: field("lang"), standard: field("default") == "yes")
    }
  }

  private func settle(_ verdict: ProVerdict, _ found: [ProStream]) {
    handingOver = false
    guard player.info.state.active else { return }
    var why = ""
    reel = nil
    borrowed = false
    if case .apple(let new) = verdict {
      if let only = special(new, found) { why = only }
      else if let need = need { why = need; borrowed = true; reel = new }
      else { take(new, found); return }
    } else if case .mpv(let text) = verdict { why = text }
    streams = found
    reason = why
    sound = 0
    player.log("mpv plays this file: \(why)")
    // Filters for the picture need frames in the main memory.
    if mpv.real("hwdec") == "auto", !(mpv.real("vf") ?? "").isEmpty { mpv.realSet("file-local-options/hwdec", "auto-copy") }
    if let pause = hold {
      hold = nil
      mpv.realSet("pause", pause ? "yes" : "no")
    }
  }

  private func take(_ new: ProReel, _ found: [ProStream]) {
    reset()
    reel = new
    streams = found
    reason = ""
    sound = firstSound()
    picture = found.first { $0.video && $0.standard }?.id ?? found.first { $0.video }?.id ?? 0
    if hold == nil { hold = mpv.real("pause") == "yes" }
    mpv.realSet("pause", "yes")
    mpv.realSet("file-local-options/track-auto-selection", "no")
    keepPlace()
    active = true
    player.log("Apple plays this file: \(new.codec) \(new.size), \(new.sounds.count) sounds")
    if player.mainWindow.loaded { player.mainWindow.videoView.stopDisplayLink() }
    build()
  }

  private func keepPlace() {
    saves = mpv.real("save-position-on-quit") == "yes"
    savesChanged = false
    mpv.realSet("file-local-options/save-position-on-quit", "no")
  }

  private func reset() {
    serial &+= 1
    limit?.invalidate()
    dropTwins()
    wake?.invalidate()
    (watch, watches, alone, wake, edge, halt) = (nil, [], false, nil, 0, -1)
    notes.forEach { NotificationCenter.default.removeObserver($0) }
    notes = []
    (loaded, primed, shown, ended, moving, inside) = (false, false, false, false, false, true)
    (goal, before, marked, late, chapter) = (nil, nil, nil, nil, -1)
    (stalls, finishing, returning, closing, quiet) = ([], false, false, false, false)
  }

  /// The same choice that mpv makes: the option, the last choice for the same tracks, the language, the mark in the file.
  private func firstSound() -> Int {
    let sounds = streams.filter { !$0.video && reel?.sounds[$0.id] != nil }
    guard let option = mpv.real("aid"), option != "no" else { return 0 }
    if let id = Int(option), sounds.contains(where: { $0.id == id }) { return id }
    if let last = chosen, last.key == layout { return last.sound }
    for wanted in (mpv.real("alang") ?? "").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !wanted.isEmpty {
      if let hit = sounds.first(where: { $0.language.lowercased().hasPrefix(wanted) }) { return hit.id }
    }
    return (sounds.first { $0.standard } ?? sounds.first)?.id ?? 0
  }

  private var layout: String { streams.map { "\($0.id) \($0.video) \($0.codec) \($0.language)" }.joined(separator: "|") }

  /// Settings that change how a file is opened and that Apple doesn't know.
  private func special(_ new: ProReel, _ found: [ProStream]) -> String? {
    if mpv.real("vid") == "no" { return "picture off" }
    if ["end", "length"].contains(where: { (mpv.real($0) ?? "none") != "none" }) { return "only a part" }
    let direct = (mpv.real("audio-spdif") ?? "").split(separator: ",").map { String($0.prefix(3)) }
    if found.contains(where: { !$0.video && direct.contains(String($0.codec.prefix(3))) }) { return "sound straight to the amplifier" }
    if !new.hasPicture, (mpv.real("replaygain") ?? "no") != "no" { return "ReplayGain" }
    return nil
  }

  /// Functions that only mpv has. The picture of Apple's engine is never changed.
  private var need: String? {
    for name in ["brightness", "contrast", "saturation", "gamma", "hue"] where (mpv.real(name).flatMap(Double.init) ?? 0) != 0 { return "picture controls" }
    if mpv.real("deinterlace") == "yes" { return "interlaced" }
    if abs(mpv.real("audio-delay").flatMap(Double.init) ?? 0) > 0.0005 { return "audio delay" }
    if !(mpv.real("af") ?? "").isEmpty { return "audio filter" }
    let own = [Constants.FilterName.crop, Constants.FilterName.flip, Constants.FilterName.mirror]
    if mpv.getFilters(MPVProperty.vf).contains(where: { !own.contains($0.label ?? "") }) { return "video filter" }
    return nil
  }

  // MARK: - Apple's player

  private func build() {
    guard let reel = reel else { return }
    let item = AVPlayerItem(asset: reel.asset), av = AVQueuePlayer(), id = serial
    // The first sound track as in mpv, not the one in the language of the system.
    av.appliesMediaSelectionCriteriaAutomatically = false
    av.insert(item, after: nil)
    av.allowsExternalPlayback = false
    // IINA itself keeps the display awake, if it should.
    av.preventsDisplaySleepDuringVideoPlayback = false
    av.actionAtItemEnd = .pause
    self.item = item
    self.av = av
    dress(item)
    player.magic.turned(item)
    let step: () -> Void = { [weak self] in
      DispatchQueue.main.async { if let self = self, self.serial == id { self.proceed() } }
    }
    watch = observe(item)
    watches = [av.observe(\.timeControlStatus) { [weak self] _, _ in
      DispatchQueue.main.async { if let self = self, self.serial == id { self.checkRate() } }
    }, av.observe(\.currentItem) { [weak self] _, _ in
      DispatchQueue.main.async { if let self = self, self.serial == id { self.turn() } }
    }]
    if reel.hasPicture { watches.append(screen.prepare(av).observe(\.isReadyForDisplay) { _, _ in step() }) }
    let center = NotificationCenter.default
    notes = [
      center.addObserver(forName: Notification.Name("AVPlayerItemDidPlayToEndTimeNotification"), object: nil, queue: .main) { [weak self] note in
        if let self = self, self.serial == id, self.item === (note.object as AnyObject?) { self.finish(byItself: true) }
      },
      center.addObserver(forName: Notification.Name("AVPlayerItemFailedToPlayToEndTimeNotification"), object: nil, queue: .main) { [weak self] note in
        if let self = self, self.serial == id, self.item === (note.object as AnyObject?) { self.handOver("read error") }
      }
    ]
    setSound()
    setDevice()
    wait(8, "Apple does not answer") { [weak self] in self?.shown == false }
  }

  private func observe(_ one: AVPlayerItem) -> NSKeyValueObservation {
    let id = serial
    return one.observe(\.status) { [weak self] one, _ in
      DispatchQueue.main.async { if let self = self, self.serial == id { self.statusChanged(one) } }
    }
  }

  private func statusChanged(_ one: AVPlayerItem) {
    if one === item { proceed(); return }
    guard twins.contains(where: { $0.item === one }) else { return }
    if one.status == .readyToPlay { chooseSound(one) } else if one.status == .failed { alone = true; dropTwins() }
  }

  private func wait(_ seconds: Double, _ why: String, _ bad: @escaping () -> Bool) {
    limit?.invalidate()
    let id = serial, timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
      if let self = self, self.serial == id, self.active, bad() { self.handOver(why) }
    }
    RunLoop.main.add(timer, forMode: .common)
    limit = timer
  }

  /// mpv has opened the file and knows where to start.
  func begin() {
    guard active, !loaded else { return }
    loaded = true
    if goal == nil, let start = mpv.real("time-pos").flatMap(Double.init), start > 0 { goal = start }
    if let why = late { handOver(why); return }
    proceed()
  }

  /// Goes on until the first picture is there.
  private func proceed() {
    guard active, loaded, let item = item, let reel = reel else { return }
    if item.status == .failed || av?.status == .failed { handOver("error \((item.error as NSError?)?.code ?? 0)"); return }
    guard item.status == .readyToPlay else { return }
    if shown {
      // A copy that was not ready yet when somebody wanted to jump.
      if goal != nil, !moving { pump() }
      return
    }
    if !primed {
      primed = true
      chooseSound(item)
      if let first = goal, first > 0.0005 { pump(); return }
      goal = nil
    }
    guard !moving, goal == nil else { return }
    if reel.hasPicture, !screen.ready {
      wait(2.5, "picture stays black") { [weak self] in self?.shown == false }
      return
    }
    reveal()
  }

  private func reveal() {
    guard let reel = reel else { return }
    shown = true
    limit?.invalidate()
    setPlace()
    if reel.hasPicture { screen.show() } else { screen.clear() }
    player.magic.changed()
    if returning {
      returning = false
      choose("no", "no")
      mpv.realSet("file-local-options/track-auto-selection", "no")
      player.mainWindow.videoView.stopDisplayLink()
    } else if reel.hasPicture { player.onVideoReconfig() }
    fence()
    run()
    mpv.seekEnded()
    noteChapter()
    if reel.hasPicture {
      wait(1.5, "picture stays black") { [weak self] in
        guard let self = self else { return false }
        return !self.screen.ready && self.player.mainWindow.window?.occlusionState.contains(.visible) == true
      }
    }
  }

  private func run() {
    go()
    player.magic.ran()
  }

  private func go() {
    turn()
    guard active, shown, let av = av else { return }
    guard hold == false, !ended, !closing else { av.pause(); return }
    guard !moving else { return }
    if inside, let points = loop, time >= points.1 - 0.001 { goal = points.0; pump(); return }
    if goal == nil, let end = reel?.length, time >= end - 0.002 { finish(); return }
    prepareTwins()
    let speed = Float(mpv.getDouble(MPVOption.PlaybackControl.speed))
    if av.rate != speed { av.playImmediately(atRate: speed > 0 ? speed : 1) }
  }

  /// The system may stop a player on its own, for example after the Mac was asleep.
  private func checkRate() {
    guard active, shown, hold == false, !ended, !moving, !finishing, let av = av, av.timeControlStatus == .paused else { return }
    let id = serial
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      guard let self = self, self.serial == id, self.active, self.hold == false, !self.ended, !self.moving, !self.finishing,
            let av = self.av, av.timeControlStatus == .paused else { return }
      let now = ProcessInfo.processInfo.systemUptime
      self.stalls = self.stalls.filter { now - $0 < 6 } + [now]
      if self.stalls.count > 4 { self.handOver("Apple stands still") } else { self.run() }
    }
  }

  // MARK: - Time

  private var frame: Double { reel.map { $0.rate > 1 ? 1 / $0.rate : 0.04 } ?? 0.04 }

  var time: Double {
    if let goal = goal { return goal }
    guard let reel = reel, let now = av?.currentTime().seconds, now.isFinite else { return 0 }
    return min(max(0, now), reel.length)
  }

  private func stamp(_ second: Double) -> CMTime {
    // Rounded up, otherwise the start of a picture would show the one before it.
    CMTime(value: Int64((second * 1_000_000).rounded(.up)), timescale: 1_000_000)
  }

  func jump(to second: Double) {
    guard active, let reel = reel, second.isFinite else { return }
    // Like mpv: behind the end the next file follows.
    if second >= reel.length, shown, hold == false {
      goal = nil
      if let points = loop, second > points.1 { inside = false }
      finish()
      return
    }
    let from = time
    ended = false
    quiet = false
    goal = min(max(0, second), max(0, reel.length - frame / 2))
    guard shown else {
      // The first picture may be on its way already.
      if primed { pump() }
      return
    }
    before = from
    mpv.seekStarted()
    pump()
  }

  /// Only one jump at a time. When it arrives and the goal has moved on, the next one follows.
  private func pump() {
    turn()
    guard !moving, let to = goal, let item = item, item.status == .readyToPlay else { return }
    moving = true
    let id = serial
    av?.actionAtItemEnd = .pause
    item.forwardPlaybackEndTime = .invalid
    item.seek(to: stamp(to), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self = self, self.serial == id else { return }
        self.moving = false
        // The goal has moved on, or the next copy of a loop has taken over just now.
        if let next = self.goal, next != to || self.item !== item { self.pump(); return }
        self.goal = nil
        self.arrive()
      }
    }
  }

  private func arrive() {
    guard shown else { proceed(); return }
    fence()
    run()
    player.magic.jumped()
    if quiet { quiet = false; player.syncUI(.time) } else { mpv.seekEnded() }
    noteChapter()
  }

  private func step(_ count: Int) {
    turn()
    guard active, shown, let item = item else { return }
    setPaused(true)
    av?.pause()
    av?.actionAtItemEnd = .pause
    goal = nil
    if count < 0 { ended = false }
    item.forwardPlaybackEndTime = .invalid
    item.step(byCount: count)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      guard let self = self, self.active else { return }
      self.fence()
      self.player.syncUI(.time)
      self.noteChapter()
    }
  }

  // MARK: - Loops and the end

  /// A and B in the right order, if both are set.
  private var loop: (Double, Double)? {
    guard let a = mpv.real("ab-loop-a").flatMap(Double.init), let b = mpv.real("ab-loop-b").flatMap(Double.init), a != b,
          mpv.real("ab-loop-count") != "0" else { return nil }
    return (min(a, b), max(a, b))
  }

  /// Apple's player stops exactly at B. As with mpv this only counts when it has not passed B before.
  private func fence() {
    guard let item = item, let reel = reel else { return }
    let points = loop
    inside = points.map { time <= $0.1 + 0.001 } ?? true
    var end = CMTime.invalid
    if inside, let points = points, points.1 < reel.length {
      end = stamp(points.1)
      edge = points.1
    }
    if item.forwardPlaybackEndTime.isValid || end.isValid { item.forwardPlaybackEndTime = end }
  }

  private func loopChanged() {
    guard active, shown, !moving else { return }
    turn()
    // B was set a moment ago at the place where the film is now.
    if let points = loop, hold == false, time > points.1 - 0.02, time - points.1 < 0.3 { again(points.0) } else { fence(); run() }
  }

  /// Where it goes on after the end, if it goes round.
  private var lap: Lap? {
    guard let reel = reel else { return nil }
    if inside, let points = loop { return Lap(kind: .points, start: points.0, end: min(points.1, reel.length)) }
    if let left = mpv.real("loop-file"), left != "no", left != "0" { return Lap(kind: .file, start: 0, end: reel.length) }
    guard (mpv.real("loop-playlist") ?? "no") != "no", mpv.getInt(MPVProperty.playlistCount) == 1, mpv.real("keep-open") != "always" else { return nil }
    return Lap(kind: .list, start: 0, end: reel.length)
  }

  /// The settings may also hold a number of rounds.
  private func count(_ lap: Lap) {
    let name = lap.kind == .points ? "ab-loop-count" : "loop-file"
    guard lap.kind != .list, let left = mpv.real(name).flatMap(Int.init), left > 0 else { return }
    mpv.realSet(name, left > 1 || lap.kind == .points ? "\(left - 1)" : "no")
  }

  private func prepareTwins() {
    guard let av = av, let reel = reel, !alone else { return }
    defer { av.actionAtItemEnd = twins.isEmpty ? .pause : .advance }
    let lap = self.lap, now = ProcessInfo.processInfo.systemUptime
    if lap != lapOfTwins {
      dropTwins()
      (lapOfTwins, calm) = (lap, now + 0.15)
    }
    guard let wanted = lap else { return }
    // A or B may still be moving under the mouse.
    guard now >= calm else { later(0.17); return }
    let speed = max(0.01, mpv.getDouble(MPVOption.PlaybackControl.speed)), left = (wanted.end - time) / speed
    // A long film needs its copy only shortly before the end.
    if twins.isEmpty, left > 12 { later(left - 8); return }
    // Short rounds need more copies, because each one takes a moment to get ready.
    let number = min(4, max(1, Int((1.2 * speed / max(0.05, wanted.end - wanted.start)).rounded(.up))))
    while twins.count < number {
      let one = copy(wanted, reel)
      guard av.canInsert(one, after: nil) else { break }
      twins.append((one, observe(one)))
      av.insert(one, after: nil)
    }
  }

  private func later(_ seconds: Double) {
    wake?.invalidate()
    let id = serial, timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
      if let self = self, self.serial == id { self.run() }
    }
    RunLoop.main.add(timer, forMode: .common)
    wake = timer
  }

  private func copy(_ lap: Lap, _ reel: ProReel) -> AVPlayerItem {
    let one = AVPlayerItem(asset: reel.asset)
    dress(one)
    if lap.end < reel.length { one.forwardPlaybackEndTime = stamp(lap.end) }
    if lap.start > 0.0005 { one.seek(to: stamp(lap.start), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil) }
    return one
  }

  private func dropTwins() {
    av?.actionAtItemEnd = .pause
    let old = twins
    twins = []
    lapOfTwins = nil
    for one in old { av?.remove(one.item) }
  }

  /// The copy that waited is playing now.
  private func turn() {
    guard active, let av = av, let reel = reel, av.currentItem !== item else { return }
    let lap = lapOfTwins, start = lap?.start ?? edge
    if let i = twins.firstIndex(where: { $0.item === av.currentItem }) {
      (item, watch) = (twins[i].item, twins[i].watch)
      twins.removeFirst(i + 1)
      if let lap = lap { for _ in 0...i { count(lap) } }
    } else if av.currentItem == nil {
      // No copy was left: the app was busy for too long, or the loop was switched off in the last moment.
      let one = copy(lap ?? Lap(kind: .file, start: start, end: reel.length), reel)
      twins = []
      (item, watch) = (one, observe(one))
      av.insert(one, after: nil)
      if let lap = lap { count(lap) }
    } else { return }
    player.magic.turned(item)
    inside = true
    player.log("Next round at \(av.currentTime().seconds)")
    guard goal == nil else { return }
    if time < start - 0.1 { again(start); return }
    run()
    noteChapter()
    player.syncUI(.time)
  }

  private func again(_ second: Double) {
    quiet = true
    goal = second
    pump()
  }

  /// The end of the file or point B.
  private func finish(byItself: Bool = false) {
    let last = item
    turn()
    guard active, shown, !ended, !finishing, !moving, item === last else { return }
    if let lap = lap {
      if byItself, !twins.isEmpty, av?.actionAtItemEnd == .advance {
        // The next copy starts by itself. This is only for the case that it doesn't.
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
          guard let self = self, self.serial == id, self.active, self.hold == false, !self.moving else { return }
          self.turn()
          if self.item === last, self.av?.rate == 0 { self.dropTwins(); self.count(lap); self.again(lap.start) }
        }
        return
      }
      count(lap)
      again(lap.start)
      return
    }
    if byItself, let reel = reel, time < reel.length - 0.05, abs(time - halt) > 0.02 {
      // It stopped at B, but the loop was switched off just before.
      halt = time
      again(time)
      return
    }
    let keep = mpv.real("keep-open") ?? "no", round = (mpv.real("loop-playlist") ?? "no") != "no"
    let more = mpv.getInt(MPVProperty.playlistPos) + 1 < mpv.getInt(MPVProperty.playlistCount)
    if keep == "always" || keep == "yes" && !more && !round {
      ended = true
      av?.pause()
      setPaused(true)
      player.syncUI(.time)
      return
    }
    finishing = true
    mpv.realCommand("playlist-next force")
  }

  // MARK: - Chapters

  private func findChapter() -> Int {
    let now = time + 0.0005
    return (player.info.chapters.lastIndex { $0.time.second <= now }) ?? -1
  }

  /// Tells the list when the next chapter begins.
  private func noteChapter() {
    let list = player.info.chapters
    guard active, !list.isEmpty else { return }
    let now = findChapter()
    if now != chapter { chapter = now; player.chapterChanged() }
    guard list.indices.contains(now + 1), hold == false, let av = av, av.rate > 0 else { return }
    let id = serial, left = (list[now + 1].time.second - time) / Double(av.rate)
    DispatchQueue.main.asyncAfter(deadline: .now() + max(0.02, left + 0.01)) { [weak self] in
      if let self = self, self.serial == id, self.active, self.findChapter() != self.chapter { self.noteChapter() }
    }
  }

  private func turnChapter(_ count: Int) {
    let list = player.info.chapters, now = findChapter()
    guard !list.isEmpty else { return }
    var count = count
    // Far enough inside a chapter the way back leads to its beginning.
    if count < 0, list.indices.contains(now), time - list[now].time.second > 5 { count += 1 }
    let next = max(0, now + count)
    if next >= list.count { jump(to: reel?.length ?? 0) } else { jump(to: list[next].time.second) }
  }

  // MARK: - Sound

  private func setSound() {
    guard let av = av else { return }
    let level = max(0, mpv.getDouble(MPVOption.Audio.volume)) / 100
    // The same curve as mpv, so that both engines are equally loud.
    let power = Float(level * level * level)
    av.volume = min(1, power)
    // Switching off the only track is not enough to make it silent.
    av.isMuted = mpv.getFlag(MPVOption.Audio.mute) || sound == 0
    louder.mutableBytes.storeBytes(of: max(1, power), as: Float.self)
    if power > 1 { copies.forEach(dress) }
  }

  private var copies: [AVPlayerItem] { [item].compactMap { $0 } + twins.map { $0.item } }

  private func dress(_ one: AVPlayerItem) {
    player.magic.dressed(one)
    if mpv.real("audio-pitch-correction") == "no" { one.audioTimePitchAlgorithm = .varispeed }
    if one.audioMix == nil, mpv.getDouble(MPVOption.Audio.volume) > 100 || item?.audioMix != nil { one.audioMix = ObjcUtils.louder(one.asset, factor: louder) }
  }

  private func setDevice() {
    guard let name = mpv.real("audio-device"), let slash = name.firstIndex(of: "/") else { av?.audioOutputDeviceUniqueID = nil; return }
    let known = player.getAudioDevices().contains { $0.name == name }
    av?.audioOutputDeviceUniqueID = known ? String(name[name.index(after: slash)...]) : nil
  }

  private func chooseSound(_ item: AVPlayerItem) {
    guard let reel = reel else { return }
    let wanted = reel.sounds[sound]
    if let group = reel.asset.mediaSelectionGroup(forMediaCharacteristic: .audible), group.options.count > 1 {
      let option = group.options.first { one in
        let number = (one.propertyList() as? [String: Any])?["MediaSelectionOptionsPersistentID"] as? Int
        return number != nil && number == wanted.map { Int($0) }
      }
      if let option = option { item.select(option, in: group) }
    }
    for track in item.tracks where track.assetTrack?.mediaType == .audio && track.isEnabled != (track.assetTrack?.trackID == wanted) {
      track.isEnabled.toggle()
    }
    // IINA Pro shows no subtitles, not even those that a film switches on by itself.
    if let group = reel.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) { item.select(nil, in: group) }
    for track in item.tracks {
      if let kind = track.assetTrack?.mediaType, [AVMediaType.subtitle, .closedCaption, .text].contains(kind) { track.isEnabled = false }
    }
    setSound()
  }

  private func select(_ id: Int) {
    guard id == 0 || reel?.sounds[id] != nil, id != sound else { return }
    sound = id
    chosen = (layout, id)
    turn()
    copies.filter { $0.status == .readyToPlay }.forEach(chooseSound)
    DispatchQueue.main.async { [player] in player.aidChanged() }
  }

  // MARK: - Change of engine

  /// The tracks that mpv plays, only for this file. Otherwise it would keep "no picture" for every file that follows.
  private func choose(_ picture: String, _ sound: String) {
    mpv.realSet("file-local-options/vid", picture)
    mpv.realSet("file-local-options/aid", sound)
  }

  /// mpv goes on at the same place.
  private func handOver(_ why: String) {
    guard active else { return }
    guard loaded else { late = why; return }
    let wasEnded = ended, pause = hold ?? false
    // While it stands still, the picture must stay the same. mpv would take the next one.
    let at = pause ? (time / frame + 0.01).rounded(.down) * frame : time
    player.log("mpv takes over at \(at): \(why)")
    av?.pause()
    active = false
    hold = nil
    reason = why
    reset()
    player.magic.left()
    screen.freeze()
    av = nil
    item = nil
    if player.mainWindow.loaded { player.mainWindow.videoView.displayActive() }
    if mpv.real("hwdec") == "auto", !(mpv.real("vf") ?? "").isEmpty { mpv.realSet("file-local-options/hwdec", "auto-copy") }
    mpv.realSet("file-local-options/save-position-on-quit", saves == true ? "yes" : "no")
    handingOver = true
    choose(picture > 0 ? "\(picture)" : "auto", sound > 0 ? "\(sound)" : "no")
    mpv.realCommand("seek \(at) absolute+exact")
    if !pause, !wasEnded { mpv.realSet("pause", "no") }
  }

  /// mpv shows its first picture, so Apple's last one can go.
  func mpvIsReady() {
    handingOver = false
    if !active { player.magic.changed() }
    guard !active, player.mainWindow.loaded, !screen.isHidden else { return }
    let id = serial
    // Drawn once more, so that the picture of mpv is really there.
    player.mainWindow.videoView.videoLayer.update(force: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
      if let self = self, self.serial == id, !self.active { self.screen.clear() }
    }
  }

  /// The function that needed mpv is switched off again.
  private func comeBack() {
    guard !active, reel != nil, player.info.state.loaded, player.info.state != .loaded else { return }
    let at = mpv.real("time-pos").flatMap(Double.init) ?? 0
    player.log("Apple goes on at \(at)")
    borrowed = false
    reset()
    hold = mpv.real("pause") == "yes"
    mpv.realSet("pause", "yes")
    sound = mpv.real("aid").flatMap(Int.init) ?? 0
    picture = mpv.real("vid").flatMap(Int.init) ?? picture
    reason = ""
    active = true
    returning = true
    loaded = true
    goal = at
    keepPlace()
    build()
  }

  /// Another file comes next.
  func hush() {
    guard active else { return }
    closing = true
    av?.pause()
  }

  /// The file is closed. Its last picture stays until the next one is ready.
  func leave() {
    guard active || av != nil else { return }
    active = false
    let seen = shown
    av?.pause()
    reset()
    player.magic.left()
    if seen { screen.freeze() } else { screen.drop() }
    if !player.info.state.active { screen.clear(); player.magic.cleared() }
    // The setting was changed while mpv had another value for this file only.
    if savesChanged, let saves = saves { savesChanged = false; mpv.realSet("save-position-on-quit", saves ? "yes" : "no") }
    av = nil
    item = nil
  }

  /// Nothing follows any more.
  func rest() {
    leave()
    reel = nil
    if player.mainWindow.loaded { screen.clear(); player.magic.cleared() }
  }

  // MARK: - Settings of mpv

  static let watched: Set<String> = [
    "volume", "mute", "speed", "ab-loop-a", "ab-loop-b", "ab-loop-count", "loop-file", "loop-playlist", "keep-open", "playlist-count", "vf", "af", "video-rotate", "video-aspect-override", "video-zoom",
    "video-pan-x", "video-pan-y", "panscan", "video-margin-ratio-bottom", "audio-device", "audio-delay", "deinterlace", "brightness",
    "contrast", "saturation", "gamma", "hue"]

  func changed(_ name: String) {
    guard active else {
      if borrowed, need == nil { comeBack() }
      return
    }
    if let why = need { borrowed = true; handOver(why); return }
    switch name {
    case "volume", "mute": setSound()
    case "speed": run(); noteChapter()
    case "ab-loop-a", "ab-loop-b", "ab-loop-count": loopChanged()
    case "loop-file", "loop-playlist", "keep-open", "playlist-count": run()
    case "audio-device": setDevice()
    case "vf", "video-rotate", "video-aspect-override":
      guard shown else { return }
      setPlace()
      player.onVideoReconfig()
    case "video-zoom", "video-pan-x", "video-pan-y", "panscan", "video-margin-ratio-bottom": setPlace()
    default: break
    }
  }

  // MARK: - Place of the picture

  /// The picture as mpv would hand it to the window, before it is turned.
  private var stored: (width: Double, height: Double, crop: CGRect) {
    guard let reel = reel, reel.hasPicture else { return (0, 0, .zero) }
    var width = Double(reel.size.width), height = Double(reel.size.height)
    if let text = mpv.real("video-aspect-override"), let ratio = Self.ratio(text), ratio > 0 {
      if ratio > width / height { width = height * ratio } else { height = width / ratio }
    }
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    let (w, h) = coded
    if let cut = filter(Constants.FilterName.crop), let part = Self.part(cut), w > 0, h > 0, part.width >= 1, part.height >= 1 {
      let cw = min(part.width, w), ch = min(part.height, h)
      let x = max(0, min(part.x ?? (w - cw) / 2, w - cw)), y = max(0, min(part.y ?? (h - ch) / 2, h - ch))
      crop = CGRect(x: x / w, y: y / h, width: cw / w, height: ch / h)
    }
    if let trail = trail {
      let side = reel.turn % 180 != 0, u = trail.part(time, side ? height / width : width / height)
      switch reel.turn {
      case 90: crop = CGRect(x: u.minY, y: 1 - u.maxX, width: u.height, height: u.width)
      case 180: crop = CGRect(x: 1 - u.maxX, y: 1 - u.maxY, width: u.width, height: u.height)
      case 270: crop = CGRect(x: 1 - u.maxY, y: u.minX, width: u.height, height: u.width)
      default: crop = u
      }
    }
    return (width, height, crop)
  }

  /// Width of the whole picture divided by its height, before it is turned. nil: mpv plays.
  var shape: Double? {
    guard active else { return nil }
    let s = stored
    return s.height > 0 ? s.width / s.height : nil
  }

  /// Size in the file, without the shape of the pixels.
  private var coded: (Double, Double) {
    for i in 0..<max(0, mpv.real("track-list/count").flatMap(Int.init) ?? 0) where mpv.real("track-list/\(i)/type") == "video" {
      if let w = mpv.real("track-list/\(i)/demux-w").flatMap(Double.init), let h = mpv.real("track-list/\(i)/demux-h").flatMap(Double.init), w > 0, h > 0 { return (w, h) }
    }
    return (Double(reel?.size.width ?? 0), Double(reel?.size.height ?? 0))
  }

  private func filter(_ label: String) -> MPVFilter? { mpv.getFilters(MPVProperty.vf).first { $0.label == label } }

  static func ratio(_ text: String) -> Double? {
    let parts = text.split(whereSeparator: { $0 == ":" || $0 == "/" }).compactMap { Double($0) }
    return parts.count == 2 && parts[1] != 0 ? parts[0] / parts[1] : parts.count == 1 ? parts[0] : nil
  }

  static func part(_ filter: MPVFilter) -> (width: Double, height: Double, x: Double?, y: Double?)? {
    // mpv numbers values that were given without a name.
    func value(_ name: String, _ place: Int) -> Double? { (filter.params?[name] ?? filter.params?["@\(place)"]).flatMap { Double($0) } }
    guard let w = value("w", 0), let h = value("h", 1) else { return nil }
    return (w, h, value("x", 2), value("y", 3))
  }

  func setPlace() {
    // Until the first picture is there the last film is still seen, and that one stays as it is.
    guard let reel = reel, active, shown, reel.hasPicture else { return }
    var (width, height, crop) = stored, flat = filter(Constants.FilterName.mirror) != nil, upside = filter(Constants.FilterName.flip) != nil
    // Cutting and mirroring happen before the picture is set upright.
    switch reel.turn {
    case 90: crop = CGRect(x: 1 - crop.maxY, y: crop.minX, width: crop.height, height: crop.width)
    case 180: crop = CGRect(x: 1 - crop.maxX, y: 1 - crop.maxY, width: crop.width, height: crop.height)
    case 270: crop = CGRect(x: crop.minY, y: 1 - crop.maxX, width: crop.height, height: crop.width)
    default: break
    }
    if reel.turn % 180 != 0 { swap(&width, &height); swap(&flat, &upside) }
    func number(_ name: String) -> Double { mpv.real(name).flatMap(Double.init) ?? 0 }
    screen.place = ProScreen.Place(
      size: CGSize(width: width, height: height), crop: crop, turn: Int(number("video-rotate")), mirror: flat, flip: upside, zoom: number("video-zoom"),
      x: number("video-pan-x"), y: number("video-pan-y"), scan: number("panscan"), margin: number("video-margin-ratio-bottom"))
  }

  // MARK: - Answers in place of mpv

  /// The value of a property that mpv can't know while Apple plays. nil: ask mpv.
  func value(_ name: String) -> Any? {
    if name == "pause" { return hold }
    guard active, let reel = reel else { return nil }
    switch name {
    case "time-pos", "time-pos/full", "playback-time", "playback-time/full": return time
    case "duration", "duration/full": return reel.length
    case "time-remaining", "time-remaining/full": return max(0, reel.length - time)
    case "playtime-remaining", "playtime-remaining/full": return max(0, reel.length - time) / max(0.01, mpv.getDouble("speed"))
    case "percent-pos": return time / reel.length * 100
    case "eof-reached": return ended
    case "core-idle": return hold == true || ended || !shown
    case "paused-for-cache", "seeking": return false
    case "aid": return sound
    case "vid": return reel.hasPicture ? picture : 0
    case "chapter": return player.info.chapters.isEmpty ? nil : findChapter()
    case "width", "video-params/w": return Int(coded.0)
    case "height", "video-params/h": return Int(coded.1)
    case "dwidth", "video-params/dw", "video-out-params/dw": let s = stored; return Int((s.width * Double(s.crop.width)).rounded())
    case "dheight", "video-params/dh", "video-out-params/dh": let s = stored; return Int((s.height * Double(s.crop.height)).rounded())
    case "video-params/rotate", "video-out-params/rotate": return (reel.turn + (mpv.real("video-rotate").flatMap(Int.init) ?? 0)) % 360
    case "container-fps", "estimated-vf-fps": return reel.rate
    case "video-bitrate": return Int(reel.pictureBits)
    case "audio-bitrate": return Int(reel.soundBits)
    case "hwdec-current": return "Apple"
    case "save-position-on-quit": return saves
    default: return nil
    }
  }

  // MARK: - Commands in place of mpv

  func setPaused(_ on: Bool) {
    let old = hold
    hold = on
    guard active, old != on else { return }
    ProMain.now { [self] in
      if !on, ended { ended = false; goal = 0; pump() }
      run()
      noteChapter()
      // As with mpv the window hears about it a moment later.
      DispatchQueue.main.async { [self] in
        if active, let now = hold, player.info.state != .loaded { player.pauseChanged(now) }
      }
    }
  }

  /// Sets a property. false: mpv has to do it.
  func set(_ name: String, _ value: String) -> Bool {
    if name == "pause" {
      guard holds else { return false }
      setPaused(value == "yes")
      return true
    }
    guard active else { return false }
    switch name {
    case "time-pos", "playback-time":
      if let second = Double(value) { ProMain.now { self.jump(to: second) } }
    case "percent-pos":
      if let part = Double(value) { ProMain.now { self.jump(to: (self.reel?.length ?? 0) * part / 100) } }
    case "chapter":
      if let number = Int(value) { ProMain.now { self.turnChapter(number - self.findChapter()) } }
    case "save-position-on-quit":
      saves = value == "yes"
      savesChanged = true
    case "aid", "audio": ProMain.now { self.select(value == "no" ? 0 : Int(value) ?? self.sound) }
    case "vid", "video":
      guard Int(value) != picture else { return true }
      ProMain.now { self.handOver("video track") }
      return false
    default: return false
    }
    return true
  }

  private static let prefixes: Set<String> = [
    "no-osd", "osd-auto", "osd-bar", "osd-msg", "osd-msg-bar", "raw", "expand-properties", "repeatable", "nonrepeatable", "async", "sync"]

  /// A line from the keyboard settings. nil: mpv has to do it.
  func line(_ text: String) -> Bool? {
    guard holds else { return nil }
    let parts = text.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let words = parts.map { $0.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) } }
    if parts.count == 1 { return command(words[0]) }
    var good = true
    for (i, part) in parts.enumerated() { good = (command(words[i]) ?? (mpv.realCommand(part) >= 0)) && good }
    return good
  }

  /// Commands that mean the running file. nil: mpv has to do it.
  func command(_ words: [String]) -> Bool? {
    guard holds else { return nil }
    let all = Array(words.drop { Self.prefixes.contains($0) })
    guard let name = all.first else { return nil }
    let a = Array(all.dropFirst())
    if ["set", "cycle", "add", "cycle-values"].contains(name), a.first == "pause" {
      if name == "cycle-values" { return nil }
      setPaused(name == "set" ? a.last != "no" : hold != true)
      return true
    }
    guard active else { return nil }
    switch name {
    case "seek":
      guard let amount = a.first.flatMap(Double.init) else { return false }
      let flags = Set(a.dropFirst().flatMap { $0.split(separator: "+").map(String.init) }), length = reel?.length ?? 0
      ProMain.now { [self] in
        if flags.contains("absolute-percent") { jump(to: length * amount / 100) }
        else if flags.contains("absolute") { jump(to: amount < 0 ? length + amount : amount) }
        else { jump(to: time + (flags.contains("relative-percent") ? length * amount / 100 : amount)) }
      }
    case "revert-seek":
      if let flag = a.first, flag.hasPrefix("mark") { marked = time; return true }
      guard let back = marked ?? before else { return false }
      ProMain.now { self.jump(to: back) }
    case "frame-step": ProMain.now { self.step(1) }
    case "frame-back-step": ProMain.now { self.step(-1) }
    case "ab-loop":
      // Zero would mean that no point is set.
      let now = String(format: "%.6f", max(0.000001, time))
      if mpv.real("ab-loop-a") == "no" { mpv.realSet("ab-loop-a", now) }
      else if mpv.real("ab-loop-b") == "no" { mpv.realSet("ab-loop-b", now) }
      else { mpv.realSet("ab-loop-a", "no"); mpv.realSet("ab-loop-b", "no") }
      ProMain.now { self.loopChanged() }
    case "screenshot", "screenshot-to-file": ProMain.now { self.screenshot() }
    case "write-watch-later-config": ProMain.now { self.savePlace() }
    case "loadfile", "loadlist":
      // mpv does the same before it opens another file.
      if saves == true, a.count < 2 || a[1] == "replace" { ProMain.now { self.savePlace() } }
      return nil
    case "quit-watch-later":
      RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) }
    case "sub-seek", "sub-step": break
    case "audio-add", "video-add":
      ProMain.now { self.handOver("external file") }
      return nil
    case "set": return a.count > 1 && set(a[0], a[1]) ? true : nil
    case "add", "cycle":
      guard let property = a.first else { return nil }
      let down = a.last == "down", number = a.count > 1 ? Double(a[1]) ?? 1 : 1
      switch property {
      case "chapter": ProMain.now { self.turnChapter(down ? -1 : Int(number)) }
      case "time-pos", "playback-time": ProMain.now { self.jump(to: self.time + number) }
      case "percent-pos": ProMain.now { self.jump(to: self.time + (self.reel?.length ?? 0) * number / 100) }
      case "aid", "audio":
        let list = streams.filter { !$0.video && reel?.sounds[$0.id] != nil }.map(\.id) + [0]
        let i = list.firstIndex(of: sound) ?? 0
        ProMain.now { self.select(list[(i + (down || number < 0 ? list.count - 1 : 1)) % list.count]) }
      case "vid", "video":
        ProMain.now { self.handOver("video track") }
        return nil
      default: return nil
      }
    default: return nil
    }
    return true
  }

  // MARK: - Files

  /// Takes mute out of the places that were saved by earlier versions. Done once, before the first film.
  static let forgetMute: Void = {
    let key = "ProMuteForgotten"
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    let files = (try? FileManager.default.contentsOfDirectory(at: Utility.watchLaterURL, includingPropertiesForKeys: nil)) ?? []
    for file in files {
      guard let text = try? String(contentsOf: file, encoding: .utf8), text.contains("mute=") else { continue }
      let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate]
      let lines = text.components(separatedBy: "\n").filter { !$0.hasPrefix("mute=") }
      guard (try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)) != nil else { continue }
      if let date = date { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path) }
    }
    UserDefaults.standard.set(true, forKey: key)
  }()

  /// mpv writes the settings of the film for the next time, but it knows neither the place nor the sound track.
  private func savePlace() {
    guard let reel = reel, mpv.realCommand("write-watch-later-config") >= 0 else { return }
    let file = Utility.watchLaterURL.appendingPathComponent(Utility.mpvWatchLaterMd5(reel.asset.url.path))
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
    // The place has to be the first line.
    var lines = ["start=" + String(format: "%.6f", ended ? 0 : pro_resume_time(time, reel.length, false))]
    if let last = chosen, last.key == layout { lines.append("aid=" + (last.sound == 0 ? "no" : "\(last.sound)")) }
    lines += text.components(separatedBy: "\n").filter { line in !line.isEmpty && !["start=", "vid=", "aid="].contains { line.hasPrefix($0) } }
    try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
  }

  func screenshot() {
    guard let reel = reel, active, reel.hasPicture, let folder = mpv.real("screenshot-dir") else { player.screenshotFailed(); return }
    let maker = AVAssetImageGenerator(asset: reel.asset), at = stamp(time), place = screen.place
    // Right after a stop the screen can be one picture ahead. What is saved and what is seen should be the same.
    if hold == true, goal == nil { av?.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero) }
    maker.appliesPreferredTrackTransform = true
    maker.requestedTimeToleranceBefore = .zero
    maker.requestedTimeToleranceAfter = .zero
    let wanted = mpv.real("screenshot-format") ?? "png", format = ["jpg", "jpeg"].contains(wanted) ? "jpg" : "png"
    let pattern = mpv.real("screenshot-template") ?? "%F-%n", source = player.info.currentURL, second = time
    let base = URL(fileURLWithPath: NSString(string: folder).expandingTildeInPath, isDirectory: true)
    DispatchQueue.global(qos: .userInitiated).async { [player] in
      do {
        let image = try maker.copyCGImage(at: at, actualTime: nil)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let target = Self.free(pattern, source, second, base, format)
        guard let out = CGImageDestinationCreateWithURL(target as CFURL, (format == "jpg" ? "public.jpeg" : "public.png") as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, place.applied(to: image), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        DispatchQueue.main.async { player.screenshotCallback(target) }
      } catch {
        player.log("Cannot take a screenshot: \(error.localizedDescription)", level: .error)
        player.screenshotFailed()
      }
    }
  }

  /// The first free name for the pattern of the settings, with the same signs as in mpv.
  static func free(_ pattern: String, _ source: URL?, _ second: Double, _ folder: URL, _ ending: String) -> URL {
    var number = 1
    while true {
      let (name, counts) = fill(pattern, source, second, number)
      let url = URL(fileURLWithPath: name.hasPrefix("/") ? name : folder.appendingPathComponent(name).path).appendingPathExtension(ending)
      if !FileManager.default.fileExists(atPath: url.path) { return url }
      if !counts { return free(pattern + "-%n", source, second, folder, ending) }
      number += 1
    }
  }

  static func fill(_ pattern: String, _ source: URL?, _ second: Double, _ number: Int) -> (String, Bool) {
    var out = "", counts = false, rest = Substring(pattern)
    let total = Int(second), clock = String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    while let sign = rest.popFirst() {
      guard sign == "%" else { out.append(sign); continue }
      var kind = rest.popFirst() ?? "%", digits = 4
      if kind == "#" { kind = rest.popFirst() ?? "n" }
      if kind == "0" { digits = rest.popFirst()?.wholeNumberValue ?? 4; kind = rest.popFirst() ?? "n" }
      switch kind {
      case "n":
        counts = true
        let text = String(number)
        out += String(repeating: "0", count: max(0, digits - text.count)) + text
      case "f": out += source?.lastPathComponent ?? "Video"
      case "F": out += source?.deletingPathExtension().lastPathComponent ?? "Video"
      case "p": out += clock.replacingOccurrences(of: ":", with: "_")
      case "P": out += (clock + String(format: ".%03d", Int(second * 1000) % 1000)).replacingOccurrences(of: ":", with: "_")
      case "t":
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        let codes: [Character: String] = ["Y": "yyyy", "m": "MM", "d": "dd", "H": "HH", "M": "mm", "S": "ss", "y": "yy"]
        format.dateFormat = codes[rest.popFirst() ?? "Y"] ?? "yyyy"
        out += format.string(from: Date())
      case "x": out += source?.deletingLastPathComponent().path ?? ""
      case "%": out += "%"
      default: out += "_"
      }
    }
    return (out, counts)
  }
}

// MARK: - The picture

/// Shows Apple's picture inside the video view. Only its place, size and direction change, never the picture itself.
final class ProScreen: NSView {
  struct Place: Equatable {
    var size = CGSize.zero
    /// The visible part of the upright picture, counted from its upper left corner.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Turned to the right by the user.
    var turn = 0
    var mirror = false, flip = false
    var zoom = 0.0, x = 0.0, y = 0.0, scan = 0.0
    /// Free part of the window below the picture.
    var margin = 0.0

    var plain: Bool { crop == CGRect(x: 0, y: 0, width: 1, height: 1) && turn == 0 && !mirror && !flip }

    var transform: CGAffineTransform {
      CGAffineTransform(scaleX: mirror ? -1 : 1, y: flip ? -1 : 1).concatenating(CGAffineTransform(rotationAngle: -CGFloat(turn) * .pi / 180))
    }

    func applied(to image: CGImage) -> CGImage {
      guard !plain else { return image }
      let w = CGFloat(image.width), h = CGFloat(image.height)
      guard let cut = image.cropping(to: CGRect(x: crop.minX * w, y: crop.minY * h, width: crop.width * w, height: crop.height * h).integral) else { return image }
      let side = turn % 180 != 0, width = side ? cut.height : cut.width, height = side ? cut.width : cut.height
      let space = cut.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
      guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return cut }
      context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
      context.concatenate(transform)
      context.draw(cut, in: CGRect(x: -CGFloat(cut.width) / 2, y: -CGFloat(cut.height) / 2, width: CGFloat(cut.width), height: CGFloat(cut.height)))
      return context.makeImage() ?? cut
    }
  }

  var place = Place() {
    didSet { if place != oldValue { quietly(arrange) } }
  }
  /// Draws the film with its effects, on top of Apple's picture and in the same place.
  var pane: ProPane? {
    didSet {
      quietly {
        if oldValue !== pane { oldValue?.layer.removeFromSuperlayer() }
        if let new = pane { frameLayer.addSublayer(new.layer) }
        arrange()
      }
    }
  }
  private let frameLayer = CALayer()
  private var now: AVPlayerLayer?
  private var next: AVPlayerLayer?

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.addSublayer(frameLayer)
    autoresizingMask = [.width, .height]
    isHidden = true
  }

  required init?(coder: NSCoder) { fatalError() }

  /// The view behind it still gets the mouse and dropped files.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    quietly(arrange)
  }

  override func layout() {
    super.layout()
    quietly(arrange)
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    quietly(arrange)
  }

  private func quietly(_ work: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    work()
    CATransaction.commit()
  }

  var ready: Bool { (next ?? now)?.isReadyForDisplay == true }
  /// Where the seen part of the film lies.
  var picture: CGRect { frameLayer.frame }

  /// A layer for the next film. It stays invisible until its first picture is there.
  func prepare(_ player: AVPlayer) -> AVPlayerLayer {
    let new = AVPlayerLayer(player: player)
    new.videoGravity = .resize
    quietly {
      next?.removeFromSuperlayer()
      if frameLayer.bounds.isEmpty { frameLayer.frame = bounds.isEmpty ? CGRect(x: 0, y: 0, width: 640, height: 360) : bounds }
      new.frame = frameLayer.bounds
      new.opacity = 0
      frameLayer.insertSublayer(new, at: 0)
    }
    next = new
    isHidden = false
    return new
  }

  func show() {
    guard let new = next else { return }
    quietly {
      forget(now)
      now = new
      next = nil
      new.opacity = 1
      layer?.backgroundColor = CGColor(gray: 0, alpha: 1)
      arrange()
    }
  }

  /// The last picture stays where it is.
  func freeze() {
    now?.player?.pause()
    drop()
  }

  func drop() {
    quietly { forget(next); next = nil }
    if now == nil { isHidden = true }
  }

  func clear() {
    quietly {
      forget(now)
      now = nil
      if next == nil { isHidden = true }
      layer?.backgroundColor = nil
    }
  }

  private func forget(_ old: AVPlayerLayer?) {
    old?.removeFromSuperlayer()
    (old?.player as? AVQueuePlayer)?.removeAllItems()
    old?.player = nil
  }

  private func arrange() {
    guard let film = now, bounds.width > 0, bounds.height > 0, place.size.width > 0, place.size.height > 0, place.crop.width > 0, place.crop.height > 0 else { return }
    let seen = CGSize(width: place.size.width * place.crop.width, height: place.size.height * place.crop.height), side = place.turn % 180 != 0
    let w = side ? seen.height : seen.width, h = side ? seen.width : seen.height
    let room = CGRect(x: 0, y: bounds.height * place.margin, width: bounds.width, height: bounds.height * (1 - place.margin))
    let fit = min(room.width / w, room.height / h), fill = max(room.width / w, room.height / h)
    let scale = (fit + (fill - fit) * place.scan) * pow(2, place.zoom)
    var size = CGSize(width: w * scale, height: h * scale)
    // Less than a point at the edge only comes from rounding the window.
    if abs(size.width - room.width) < 1.5, abs(size.height - room.height) < 1.5 { size = room.size }
    frameLayer.frame = CGRect(x: room.midX - size.width / 2 + place.x * size.width, y: room.midY - size.height / 2 - place.y * size.height, width: size.width, height: size.height)
    // Without a reason nothing is cut off, so that the system draws the film as directly as in QuickTime Player.
    frameLayer.masksToBounds = place.crop != CGRect(x: 0, y: 0, width: 1, height: 1)
    layer?.masksToBounds = place.zoom != 0 || place.scan != 0 || place.x != 0 || place.y != 0
    let flat = side ? CGSize(width: size.height, height: size.width) : size
    for one in [film, pane?.layer].compactMap({ $0 as CALayer? }) {
      one.setAffineTransform(.identity)
      one.anchorPoint = CGPoint(x: place.crop.midX, y: 1 - place.crop.midY)
      one.bounds = CGRect(x: 0, y: 0, width: flat.width / place.crop.width, height: flat.height / place.crop.height)
      one.position = CGPoint(x: size.width / 2, y: size.height / 2)
      one.setAffineTransform(place.transform)
    }
    let dense = window?.backingScaleFactor ?? 2
    pane?.resize(CGSize(width: film.bounds.width * dense, height: film.bounds.height * dense))
  }
}
