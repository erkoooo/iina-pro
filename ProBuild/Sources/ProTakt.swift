//
//  ProTakt.swift
//  IINA Pro
//
//  Im Takt: clips and pictures that change on the beat of a song.
//

import Accelerate
import AVFoundation
import AVKit
import Cocoa

// MARK: - The beat of a song

struct ProRhythm {
  /// Every beat in seconds, and which of them is the first of a bar.
  var beats = [Double](), first = 0
  var speed: Double { beats.count > 2 ? 60 * Double(beats.count - 1) / (beats[beats.count - 1] - beats[0]) : 0 }

  /// Moments for a change, `every` beats apart, beginning with the first beat of a bar.
  func changes(_ every: Int) -> [Double] { stride(from: every >= 4 ? first : first % max(1, every), to: beats.count, by: max(1, every)).map { beats[$0] } }

  static let rate = 22050.0, hop = 256

  init(beats: [Double] = [], first: Int = 0) { (self.beats, self.first) = (beats, first) }

  init(_ url: URL) throws { self.init(try Self.sound(url)) }

  /// A song as one track of numbers.
  static func sound(_ url: URL) throws -> [Float] {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .audio).first else { throw ProMovieError.unsupported(url.lastPathComponent) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                                                                         AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
    guard reader.canAdd(output) else { throw ProMovieError.unsupported(url.lastPathComponent) }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    var all = [Float]()
    while let piece = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(piece) else { continue }
      let bytes = CMBlockBufferGetDataLength(block), at = all.count
      all.append(contentsOf: [Float](repeating: 0, count: bytes / 4))
      all.withUnsafeMutableBytes { raw in _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes / 4 * 4, destination: raw.baseAddress! + at * 4) }
    }
    if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    return all
  }

  init(_ sound: [Float]) {
    let (hits, low) = Self.hits(sound)
    guard hits.count > 200 else { return }
    let step = Double(Self.hop) / Self.rate, period = Self.period(hits, step)
    var places = Self.follow(hits, period)
    // Silence at the beginning and at the end has no beat.
    let loud = hits.reduce(0, +) / Float(hits.count) * 0.25
    func quiet(_ i: Int) -> Bool { hits[max(0, i - 3)...min(hits.count - 1, i + 3)].max() ?? 0 < loud }
    while let one = places.first, quiet(one) { places.removeFirst() }
    while let one = places.last, quiet(one) { places.removeLast() }
    guard places.count > 4 else { return }
    func bass(_ i: Int) -> Float { low[max(0, i - 2)...min(low.count - 1, i + 3)].max() ?? 0 }
    // Very fast songs are counted at half their speed. If the bass lies between the beats, it was the other half.
    let between = zip(places, places.dropFirst()).map { ($0 + $1) / 2 }
    let on = places.map(bass).reduce(0, +) / Float(places.count), off = between.map(bass).reduce(0, +) / Float(between.count)
    if off > on * 1.15 { places = between }
    // A hit is noticed as soon as it comes into its window, that is a little too early.
    beats = places.map { Double($0) * step + 0.028 }
    // The bar begins where the bass is strongest.
    let sums = (0..<4).map { k -> Float in
      let picks = stride(from: k, to: places.count, by: 4).map { bass(places[$0]) }
      return picks.reduce(0, +) / Float(max(1, picks.count))
    }
    first = sums.indices.max { sums[$0] < sums[$1] } ?? 0
  }

  /// How much louder it gets at every moment, in all pitches together and in the bass alone.
  private static func hits(_ sound: [Float]) -> ([Float], [Float]) {
    let n = 1024, half = n / 2, count = max(0, (sound.count - n) / hop)
    guard count > 8, let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) else { return ([], []) }
    defer { vDSP_destroy_fftsetup(setup) }
    var window = [Float](repeating: 0, count: n), real = [Float](repeating: 0, count: half), imaginary = real, power = real
    vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    // 32 bands that get wider upwards, like the ear hears.
    var edges = [Int]()
    for i in 0...32 { let f = 30 * pow(8000.0 / 30, Double(i) / 32); edges.append(max((edges.last ?? 0) + 1, Int((f / rate * Double(n)).rounded()))) }
    var last = [Float](repeating: 0, count: 32), before = last, all = [Float](repeating: 0, count: count), low = all, part = [Float](repeating: 0, count: n)
    for t in 0..<count {
      sound.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + t * hop, 1, window, 1, &part, 1, vDSP_Length(n)) }
      real.withUnsafeMutableBufferPointer { r in imaginary.withUnsafeMutableBufferPointer { i in
        var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
        part.withUnsafeBufferPointer { $0.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) } }
        vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
      } }
      var sum: Float = 0, deep: Float = 0
      for b in 0..<32 {
        var energy: Float = 0
        for k in edges[b]..<min(half, max(edges[b] + 1, edges[b + 1])) { energy += power[k] }
        let now = log10(1 + 20 * energy / Float(max(1, edges[b + 1] - edges[b]))), up = t > 1 ? max(0, now - max(last[b], before[b])) : 0
        sum += up
        if b < 9 { deep += up }
        before[b] = last[b]
        last[b] = now
      }
      all[t] = sum
      low[t] = deep
    }
    // Loud and quiet parts count the same.
    let r = Int(1.5 * rate / Double(hop))
    var heads = [Double](repeating: 0, count: count + 1)
    for t in 0..<count { heads[t + 1] = heads[t] + Double(all[t]) }
    let mean = Float(heads[count] / Double(count))
    let flat = (0..<count).map { t -> Float in
      let a = max(0, t - r), b = min(count, t + r), local = Float((heads[b] - heads[a]) / Double(b - a))
      return max(0, all[t] - local * 0.8) / max(local, mean * 0.3, 1e-6)
    }
    return (flat, low)
  }

  /// Steps from one beat to the next.
  private static func period(_ hits: [Float], _ step: Double) -> Double {
    let most = Int(2.2 / step), n = hits.count, long = min(n, Int(90 / step)), start = (n - long) / 2
    func like(_ lag: Int) -> Double {
      var sum: Float = 0
      hits.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress! + start, 1, $0.baseAddress! + start + lag, 1, &sum, vDSP_Length(max(1, long - lag))) }
      return Double(sum) / Double(max(1, long - lag))
    }
    let row = (0...most).map { $0 < 2 ? 0 : like($0) }
    var best = 0.5 / step, top = -1.0
    for lag in Int(0.27 / step)...Int(1.1 / step) {
      let t = Double(lag) * step, taste = exp(-0.5 * pow(log2(t / 0.5) / 0.85, 2))
      // A real beat is also there at twice and four times the distance.
      func at(_ x: Double) -> Double { let i = Int(x); return i + 1 < row.count ? row[i] * (1 - x + Double(i)) + row[i + 1] * (x - Double(i)) : 0 }
      let near = [-0.5, 0, 0.5].map { at(Double(lag) * 2 + $0 * 2) }.max() ?? 0
      let value = (row[lag] + 0.6 * near) * taste
      if value > top { (top, best) = (value, Double(lag)) }
    }
    // Between two steps there may be a better value.
    let i = Int(best)
    if i > 1, i + 1 < row.count {
      let a = row[i - 1], b = row[i], c = row[i + 1], d = a - 2 * b + c
      if d < 0 { best += max(-0.5, min(0.5, 0.5 * (a - c) / d)) }
    }
    return best
  }

  /// The best way through all hits with nearly the same distance (after Daniel Ellis, 2007).
  private static func follow(_ hits: [Float], _ period: Double) -> [Int] {
    let n = hits.count, tight = 100.0
    // A little softer, so that hits beside the beat still count.
    let s = max(1.0, period / 32), w = Int(s * 3)
    let kernel = (-w...w).map { Float(exp(-0.5 * pow(Double($0) / s, 2))) }
    var soft = [Float](repeating: 0, count: n)
    for t in 0..<n { var sum: Float = 0; for k in -w...w where t + k >= 0 && t + k < n { sum += hits[t + k] * kernel[k + w] }; soft[t] = sum }
    let scale = max(1e-6, (soft.reduce(0) { $0 + $1 * $1 } / Float(n)).squareRoot())
    var score = soft.map { Double($0 / scale) }, from = [Int](repeating: -1, count: n)
    let near = Int((period / 2).rounded()), far = Int((period * 2).rounded())
    let cost = (0...far).map { d in d < near ? 0 : -tight * pow(log(Double(d) / period), 2) }
    for t in near..<n {
      var best = -Double.infinity, place = -1
      for d in near...far where t - d >= 0 { let v = score[t - d] + cost[d]; if v > best { (best, place) = (v, t - d) } }
      if place >= 0, best > -tight { score[t] += best; from[t] = place }
    }
    guard var t = (max(0, n - far)..<n).max(by: { score[$0] < score[$1] }) else { return [] }
    var all = [Int]()
    while t >= 0 { all.append(t); t = from[t] }
    return all.reversed()
  }
}

// MARK: - The film on the beat

enum ProTaktFilm {
  /// Which clip is seen when, and from where in the clip.
  struct Shot: Equatable { let clip: Int, start: Double, length: Double, at: Double, pace: Double }

  /// `lengths`: how long every clip is, nil for a picture. `whole`: until the song is over, otherwise every clip once.
  static func plan(_ lengths: [Double?], _ rhythm: ProRhythm, every: Int, song: Double, whole: Bool) -> [Shot] {
    guard !lengths.isEmpty else { return [] }
    var marks = rhythm.changes(every)
    if marks.count < 2 { marks = Array(stride(from: 0, to: max(2, song), by: 2)) }
    var at = 0.0, shots = [Shot](), used = lengths.map { _ in 0.0 }, number = 0
    while number + 1 < marks.count || number < lengths.count {
      if !whole, number >= lengths.count { break }
      let a = number < marks.count ? marks[number] : marks[marks.count - 1] + Double(number - marks.count + 1) * 2
      let b = number + 1 < marks.count ? marks[number + 1] : a + 2
      if b > song + 0.05, number > 0 { break }
      let clip = number % lengths.count, need = b - a
      if let long = lengths[clip] {
        // The second time a clip goes on where it stopped. A short one runs a little slower instead of standing still, a very short one runs twice.
        if used[clip] + need > long + 0.02 { used[clip] = 0 }
        let parts = max(1, Int((need / (long * 2)).rounded(.up))), each = need / Double(parts), real = min(each, long)
        for i in 0..<parts { shots.append(Shot(clip: clip, start: used[clip], length: real, at: at + Double(i) * each, pace: each / real)) }
        used[clip] += real
      } else { shots.append(Shot(clip: clip, start: 0, length: need, at: at, pace: 1)) }
      at += need
      number += 1
    }
    return shots
  }

  /// A picture as a short film, because only films can stand next to each other.
  static func film(_ picture: URL) throws -> URL {
    guard let image = ProThumb.small(picture, 1920) ?? ProPicture.load(picture)?.image else { throw ProMovieError.unsupported(picture.lastPathComponent) }
    let k = min(1, 1920 / Double(max(image.width, image.height)))
    let w = max(16, Int((Double(image.width) * k / 2).rounded()) * 2), h = max(16, Int((Double(image.height) * k / 2).rounded()) * 2)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("iinapro-film-" + UUID().uuidString).appendingPathExtension("mov")
    let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000]])
    let pen = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
    var made: CVPixelBuffer?
    guard let pool = pen.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made else { throw CocoaError(.fileWriteUnknown) }
    CVPixelBufferLockBaseAddress(buffer, [])
    if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.itur_709)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    for i in 0..<31 {
      while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
      pen.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    return file
  }

  /// All shots one after another with the song under them. The sounds of the clips are left out.
  static func make(_ shots: [Shot], _ clips: [ProMovie.Clip], song: URL, from begin: Double) throws -> (AVMutableComposition, AVMutableVideoComposition) {
    let out = AVMutableComposition()
    guard !shots.isEmpty, let lane = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
    let size = ProMovie.canvas(clips.map { $0.box.size }), scale = CMTimeScale(60000)
    func time(_ s: Double) -> CMTime { CMTime(value: CMTimeValue((s * 60000).rounded()), timescale: scale) }
    var orders = [AVMutableVideoCompositionInstruction](), rate: Float = 30, end = CMTime.zero
    for shot in shots {
      let clip = clips[shot.clip], at = end, stop = time(shot.at + shot.length * shot.pace), start = clip.range.start + time(shot.start)
      let take = CMTimeRange(start: start, duration: CMTimeMinimum(time(shot.length), clip.range.end - start))
      guard take.duration.seconds > 0.01, stop > at else { continue }
      try lane.insertTimeRange(take, of: clip.video, at: at)
      if abs((stop - at - take.duration).seconds) > 0.0005 { lane.scaleTimeRange(CMTimeRange(start: at, duration: take.duration), toDuration: stop - at) }
      rate = max(rate, clip.video.nominalFrameRate)
      let k = min(size.width / clip.box.width, size.height / clip.box.height), order = AVMutableVideoCompositionInstruction(), layer = AVMutableVideoCompositionLayerInstruction(assetTrack: lane)
      layer.setTransform(clip.video.preferredTransform.concatenating(CGAffineTransform(translationX: -clip.box.minX, y: -clip.box.minY)).concatenating(CGAffineTransform(scaleX: k, y: k))
        .concatenating(CGAffineTransform(translationX: (size.width - clip.box.width * k) / 2, y: (size.height - clip.box.height * k) / 2)), at: at)
      order.timeRange = CMTimeRange(start: at, end: stop)
      order.layerInstructions = [layer]
      orders.append(order)
      end = stop
    }
    guard !orders.isEmpty else { throw ProMovieError.tooShort }
    // Rounding can leave a last bit without an order, and then macOS refuses all of it.
    if lane.timeRange.end > end { lane.removeTimeRange(CMTimeRange(start: end, end: lane.timeRange.end)) }
    let music = AVURLAsset(url: song)
    if let tone = music.tracks(withMediaType: .audio).first, let under = out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
      let part = CMTimeRange(start: time(begin), duration: end).intersection(tone.timeRange)
      if part.duration.seconds > 0 { try under.insertTimeRange(part, of: tone, at: .zero) }
    }
    let edit = AVMutableVideoComposition()
    edit.renderSize = size
    edit.frameDuration = CMTime(value: 1000, timescale: CMTimeScale(min(60, rate) * 1000))
    edit.instructions = orders
    return (out, edit)
  }
}

// MARK: - Window

final class ProTakt: NSObject, NSWindowDelegate {
  private static var current: ProTakt?
  private static let songKey = "ProTaktSong", everyKey = "ProTaktEvery", wholeKey = "ProTaktWhole"

  /// From the menu: the gallery opens for picking clips.
  static func open(_ p: PlayerCore) {
    let picture = ProImageWindow.active?.current
    guard let url = picture ?? p.info.currentURL, url.isFileURL else { NSSound.beep(); return }
    ProGallery.open(url.deletingLastPathComponent(), player: p, kind: picture == nil ? .video : .image, picking: true)
    ProToast.show("Clips der Reihe nach anklicken, dann „Im Takt …“", time: 3)
  }

  static func begin(_ files: [URL]) {
    guard !files.isEmpty else { NSSound.beep(); return }
    if let path = UserDefaults.standard.string(forKey: songKey), FileManager.default.isReadableFile(atPath: path), current == nil { start(files, URL(fileURLWithPath: path)); return }
    if let song = choose() { start(files, song) }
  }

  private static func choose() -> URL? {
    let panel = NSOpenPanel()
    panel.message = "Welches Lied gibt den Takt an?"
    panel.prompt = "Nehmen"
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    guard !AVURLAsset(url: url).tracks(withMediaType: .audio).isEmpty else { ProMedia.notify("In „\(url.lastPathComponent)“ ist kein Ton."); return nil }
    return url
  }

  private static func start(_ files: [URL], _ song: URL) {
    current?.window.close()
    let new = ProTakt(files, song)
    current = new
    new.prepare()
  }

  private let files: [URL]
  private var song: URL, window: ProToolWindow!, rhythm: ProRhythm?, clips = [ProMovie.Clip](), still = [Bool](), temps = [URL](), length = 0.0
  private let screen = AVPlayerView(), name = ProLook.label("", 13, bold: true), info = ProLook.label("", 12, dim: true)
  private let every = NSSegmentedControl(labels: ["1", "2", "4", "8"], trackingMode: .selectOne, target: nil, action: nil)
  private let whole = NSSegmentedControl(labels: ["Jeder Clip einmal", "Bis zum Ende des Lieds"], trackingMode: .selectOne, target: nil, action: nil)
  private var film: (AVMutableComposition, AVMutableVideoComposition)?, save: ProButton!, round = 0

  private init(_ files: [URL], _ song: URL) {
    (self.files, self.song) = (files, song)
    super.init()
    window = ProLook.window(NSSize(width: 860, height: 640), "Im Takt", delegate: self, min: NSSize(width: 640, height: 480))
    window.isMovableByWindowBackground = false
    let stack = ProLook.fill(window), d = UserDefaults.standard
    every.selectedSegment = d.object(forKey: Self.everyKey) as? Int ?? 2
    whole.selectedSegment = d.integer(forKey: Self.wholeKey)
    for one in [every, whole] { one.target = self; one.action = #selector(changed) }
    save = ProButton("Speichern", strong: true, self, #selector(store))
    save.isEnabled = false
    screen.controlsStyle = .inline
    screen.wantsLayer = true
    screen.layer?.cornerRadius = 10
    screen.layer?.masksToBounds = true
    screen.setContentHuggingPriority(.init(1), for: .vertical)
    ProLook.add(stack, ProLook.row([name, ProLook.space(), ProButton("Anderes Lied …", self, #selector(other))]), gap: 8)
    ProLook.add(stack, screen, gap: 10)
    ProLook.add(stack, ProLook.row([ProLook.label("Wechsel alle", 12, dim: true), every, ProLook.label("Schläge", 12, dim: true), ProLook.space(), whole]), gap: 10)
    ProLook.add(stack, ProLook.row([info, ProLook.space(), save]))
    window.makeKeyAndOrderFront(nil)
  }

  private func prepare() {
    name.stringValue = "Lied: " + song.deletingPathExtension().lastPathComponent
    info.stringValue = "Der Takt wird gesucht …"
    save.isEnabled = false
    round += 1
    let mine = round, song = self.song, files = self.files, ready = clips
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      var clips = ready, still = [Bool](), temps = [URL](), trouble: String?
      let rhythm = try? ProRhythm(song), length = AVURLAsset(url: song).duration.seconds
      if clips.isEmpty {
        for file in files {
          do {
            let picture = ProKind.of(file) == .image, use = picture ? try ProTaktFilm.film(file) : file
            if picture { temps.append(use) }
            clips.append(try ProMovie.Clip(use))
            still.append(picture)
          } catch { trouble = error.localizedDescription }
        }
      }
      DispatchQueue.main.async {
        guard let self = self, mine == self.round, Self.current === self else { temps.forEach { try? FileManager.default.removeItem(at: $0) }; return }
        if self.clips.isEmpty { (self.clips, self.still, self.temps) = (clips, still, temps) }
        (self.rhythm, self.length) = (rhythm, length)
        if let trouble = trouble { ProMedia.notify(trouble) }
        self.build()
      }
    }
  }

  @objc private func changed() {
    UserDefaults.standard.set(every.selectedSegment, forKey: Self.everyKey)
    UserDefaults.standard.set(whole.selectedSegment, forKey: Self.wholeKey)
    build()
  }

  private func build() {
    guard let rhythm = rhythm, !clips.isEmpty else { info.stringValue = clips.isEmpty ? "Keiner der Clips lässt sich benutzen" : "Der Takt wird gesucht …"; return }
    let beats = [1, 2, 4, 8][max(0, every.selectedSegment)]
    let shots = ProTaktFilm.plan(clips.indices.map { still[$0] ? nil : clips[$0].range.duration.seconds }, rhythm, every: beats, song: length, whole: whole.selectedSegment == 1)
    do {
      let begin = rhythm.changes(beats).first ?? 0, made = try ProTaktFilm.make(shots, clips, song: song, from: begin)
      film = made
      let item = AVPlayerItem(asset: made.0)
      item.videoComposition = made.1
      screen.player?.pause()
      screen.player = AVPlayer(playerItem: item)
      screen.player?.play()
      let there = Set(shots.map { $0.clip }).count
      info.stringValue = there < clips.count ? "Das Lied reicht nur für \(there) von \(clips.count)" : (rhythm.beats.count > 7 ? "\(Int(rhythm.speed.rounded())) Schläge in der Minute" : "Kein klarer Takt, Wechsel alle 2 Sekunden") + " · \(shots.count) Wechsel · \(ProGlass.time(made.0.duration.seconds))"
      save.isEnabled = true
    } catch { info.stringValue = error.localizedDescription }
  }

  @objc private func other() {
    screen.player?.pause()
    guard let next = Self.choose() else { return }
    song = next
    UserDefaults.standard.set(next.path, forKey: Self.songKey)
    prepare()
  }

  @objc private func store() {
    guard let (movie, edit) = film else { return }
    screen.player?.pause()
    UserDefaults.standard.set(song.path, forKey: Self.songKey)
    do {
      let hold = temps
      temps = []
      let job = try ProJob(movie.copy() as! AVComposition, edit: edit, stem: "Im Takt – " + song.deletingPathExtension().lastPathComponent, folder: try ProProgress.desktop())
      ProProgress.run("Im Takt", job) { [weak self] _ in
        // The window may still show the pictures.
        if let self = self, Self.current === self { self.temps += hold } else { hold.forEach { try? FileManager.default.removeItem(at: $0) } }
      }
    } catch { ProMedia.notify(error.localizedDescription) }
  }

  func windowWillClose(_ notification: Notification) {
    round += 1
    screen.player?.pause()
    screen.player = nil
    temps.forEach { try? FileManager.default.removeItem(at: $0) }
    temps = []
    if Self.current === self { Self.current = nil }
  }
}
