import AppKit
import AVKit
import UniformTypeIdentifiers
let a = CommandLine.arguments
func bitmap(_ path: String) -> NSBitmapImageRep? { (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { NSBitmapImageRep(data: $0) } }
func pixel(_ r: NSBitmapImageRep, _ x: Double, _ y: Double) -> [Int] {
  var p = [Int](repeating: 0, count: 5)
  r.getPixel(&p, atX: min(r.pixelsWide - 1, max(0, Int(x * Double(r.pixelsWide)))), y: min(r.pixelsHigh - 1, max(0, Int(y * Double(r.pixelsHigh)))))
  return Array(p[0..<3])
}
/// The test clips: are the four colours in their places, and which picture is it?
func look(_ path: String) -> String {
  guard let r = bitmap(path) else { return "KEIN-FOTO F-1" }
  let q = [pixel(r, 0.25, 0.25), pixel(r, 0.75, 0.25), pixel(r, 0.25, 0.65), pixel(r, 0.75, 0.65)]
  func kind(_ c: [Int]) -> String {
    if c.max()! < 30 { return "0" }
    if c.max()! - c.min()! < 40 { return "g" }
    return ["R", "G", "B"][c.firstIndex(of: c.max()!)!]
  }
  let seen = q.map(kind).joined()
  var n = 0
  for b in 0..<8 { n = n << 1 | (pixel(r, (Double(b) + 0.5) / 8, 0.945)[1] > 120 ? 1 : 0) }
  return (seen == "RGBg" ? "BILD" : seen == "0000" ? "SCHWARZ" : "ANDERS-" + seen) + " F\(n)"
}
func capture(_ options: [String]) {
  let p = Process()
  p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  p.arguments = options
  try? p.run()
  p.waitUntilExit()
}
func n(_ i: Int) -> Double { Double(a[i]) ?? 0 }
func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left, _ clicks: Int64 = 1) {
  let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)
  e?.setIntegerValueField(.mouseEventClickState, value: clicks)
  e?.post(tap: .cghidEventTap); usleep(40000)
}
/// Something colourful for behind all windows.
final class Paint: NSView {
  override func draw(_ r: NSRect) {
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.55, blue: 0.35, alpha: 1), NSColor(srgbRed: 0.95, green: 0.95, blue: 0.9, alpha: 1), NSColor(srgbRed: 0.2, green: 0.75, blue: 1, alpha: 1), NSColor(srgbRed: 0.45, green: 0.3, blue: 0.95, alpha: 1),
                        NSColor(srgbRed: 0.1, green: 0.5, blue: 0.25, alpha: 1)])?.draw(in: bounds, angle: 12)
    for i in 0..<60 { NSColor(white: i % 2 == 0 ? 0 : 1, alpha: 0.22).setFill(); NSBezierPath(ovalIn: NSRect(x: CGFloat(i * 97 % 1900), y: CGFloat(i * 211 % 1000), width: 90, height: 60)).fill() }
  }
}
switch a[1] {
case "move":
  let p = CGPoint(x: n(2), y: n(3))
  for i in stride(from: 24.0, through: 0, by: -4) { post(.mouseMoved, CGPoint(x: p.x - i, y: p.y - i / 3)) }
case "add":
  // A click with the command key, adds one more file to the selection.
  let p = CGPoint(x: n(2), y: n(3))
  post(.mouseMoved, p)
  for t in [CGEventType.leftMouseDown, .leftMouseUp] {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
    e?.flags = .maskCommand
    e?.setIntegerValueField(.mouseEventClickState, value: 1)
    e?.post(tap: .cghidEventTap); usleep(60000)
  }
case "default":
  let done = DispatchSemaphore(value: 0)
  for e in a[3...] {
    guard let type = UTType(filenameExtension: e) else { continue }
    NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: a[2]), toOpen: type) { error in print("default", e, error?.localizedDescription ?? "ok"); done.signal() }
    _ = done.wait(timeout: .now() + 8)
  }
case "click", "right", "double":
  let p = CGPoint(x: n(2), y: n(3)), right = a[1] == "right"
  post(.mouseMoved, p)
  for k in 1...(a[1] == "double" ? 2 : 1) {
    post(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left, Int64(k))
    post(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left, Int64(k))
  }
case "drag", "hold":
  let p = CGPoint(x: n(2), y: n(3)), q = CGPoint(x: n(4), y: n(5))
  post(.mouseMoved, p); post(.leftMouseDown, p); usleep(300000)
  for i in 1...25 { let t = Double(i) / 25; post(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)) }
  usleep(a[1] == "hold" ? 2500000 : 500000); post(.leftMouseUp, q)
case "media":
  // The keys of the keyboard: 16 play, 17 next, 18 previous
  for down in [true, false] {
    NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(a[1])! << 16 | (down ? 0xa : 0xb) << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    usleep(60000)
  }
case "scroll":
  post(.mouseMoved, CGPoint(x: n(2), y: n(3)))
  for _ in 0..<abs(Int(n(4))) {
    CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: n(4) > 0 ? 1 : -1, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); usleep(40000)
  }
case "win":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list where w[kCGWindowOwnerName as String] as? String == "IINA Pro" {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:], t = w[kCGWindowName as String] as? String ?? ""
    // The faint bar is no window of its own for a person.
    if b["Height"] == 28, (w[kCGWindowAlpha as String] as? Double ?? 1) <= 0.5 { continue }
    let line = "\(Int(b["X"] ?? 0)) \(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0)) \(Int(b["Height"] ?? 0))"
    if a.count < 3 { print(line, w[kCGWindowLayer as String] ?? "", t) } else if t.contains(a[2]) { print(line); break }
  }
case "look":
  if a.count == 3 { print(look(a[2])); break }
  try? FileManager.default.removeItem(atPath: "/tmp/look.png")
  capture(["-x", "-R\(a[2]),\(a[3]),\(a[4]),\(a[5])", "/tmp/look.png"])
  print(look("/tmp/look.png"))
case "photo":
  // Only the largest window of a program, without anything in front of it: photo <program> <file>
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  let own = list.filter { $0[kCGWindowOwnerName as String] as? String == a[2] && $0[kCGWindowLayer as String] as? Int == 0 }
  func area(_ w: [String: Any]) -> Double { let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]; return (b["Width"] ?? 0) * (b["Height"] ?? 0) }
  guard let w = own.max(by: { area($0) < area($1) }), let id = w[kCGWindowNumber as String] as? Int else { print("kein Fenster"); break }
  capture(["-x", "-o", "-l\(id)", a[3]])
  print("Fenster", w[kCGWindowBounds as String] ?? "", bitmap(a[3]).map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "kein Foto")
case "compare":
  // Two photos of the same picture: mean and largest difference, corners and edges left out.
  guard let x = bitmap(a[2]), let y = bitmap(a[3]) else { print("FEHLT"); break }
  var sum = 0.0, worst = 0, count = 0.0, far = 0.0, place = (0.0, 0.0)
  for j in 0..<180 { for i in 0..<320 {
    let u = 0.03 + 0.94 * (Double(i) + 0.5) / 320, v = 0.05 + 0.9 * (Double(j) + 0.5) / 180
    let p = pixel(x, u, v), q = pixel(y, u, v), d = max(abs(p[0] - q[0]), abs(p[1] - q[1]), abs(p[2] - q[2]))
    sum += Double(d); count += 1; if d > 12 { far += 1 }; if d > worst { worst = d; place = (u, v) }
  } }
  print(String(format: "Mittel %.2f, groesste %d bei %.2f/%.2f, deutlich anders %.2f %%", sum / count, worst, place.0, place.1, far / count * 100))
case "film":
  // The first picture of a film in Apple's own view, the one that QuickTime Player uses: film <file> <seconds>
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let asset = AVURLAsset(url: URL(fileURLWithPath: a[2])), size = asset.tracks(withMediaType: .video).first?.naturalSize ?? NSSize(width: 640, height: 360)
  let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 320, y: 200), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
  let view = AVPlayerView(frame: NSRect(origin: .zero, size: size))
  view.controlsStyle = .none
  view.player = AVPlayer(url: URL(fileURLWithPath: a[2]))
  window.contentView = view
  window.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)
  DispatchQueue.main.asyncAfter(deadline: .now() + n(3)) { exit(0) }
  app.run()
case "colours":
  guard let r = bitmap(a[2]) else { print("FEHLT"); break }
  print((0..<12).map { i in pixel(r, (Double(i) + 0.5) / 12, 0.2).map(String.init).joined(separator: ",") }.joined(separator: " "))
case "match":
  // Is this picture exactly this part of the film? match <film> <x> <y> <width> <height> <picture>, counted in the upright film.
  // A picture may stand in for a film that only mpv can read.
  let asset = AVURLAsset(url: URL(fileURLWithPath: a[2])), maker = AVAssetImageGenerator(asset: asset), track = asset.tracks(withMediaType: .video).first
  maker.appliesPreferredTrackTransform = true
  guard let film = a[2].hasSuffix(".png") ? bitmap(a[2])?.cgImage : try? maker.copyCGImage(at: CMTime(value: 1, timescale: 1), actualTime: nil),
        let shot = bitmap(a[7])?.cgImage else { print("FEHLT"); break }
  let upright = track.map { CGRect(origin: .zero, size: $0.naturalSize).applying($0.preferredTransform).standardized.size } ?? CGSize(width: film.width, height: film.height)
  func raw(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: w * h * 4)
    data.withUnsafeMutableBytes { p in
      let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      c?.interpolationQuality = .high
      c?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return data
  }
  let holes = a.count > 8
  let fw = Int(upright.width.rounded()), fh = Int(upright.height.rounded()), all = raw(film, fw, fh), sw = shot.width, sh = shot.height, seen = raw(shot, sw, sh)
  func far(_ dx: Double, _ dy: Double, _ grow: Double) -> Double {
    var sum = 0.0, count = 0.0
    for j in 0..<60 { for i in 0..<80 {
      let u = 0.02 + 0.96 * (Double(i) + 0.37) / 80, v = 0.02 + 0.96 * (Double(j) + 0.41) / 60
      let x = Int(n(3) + dx + n(5) / 2 + (u - 0.5) * n(5) * grow), y = Int(n(4) + dy + n(6) / 2 + (v - 0.5) * n(6) * grow)
      guard x >= 0, y >= 0, x < fw, y < fh else { continue }
      let p = (y * fw + x) * 4, q = (Int(v * Double(sh)) * sw + Int(u * Double(sw))) * 4
      // mpv leaves black holes on machines without a graphics chip.
      if holes, max(seen[q], seen[q + 1], seen[q + 2]) < 14 { continue }
      sum += Double(abs(Int(all[p]) - Int(seen[q])) + abs(Int(all[p + 1]) - Int(seen[q + 1])) + abs(Int(all[p + 2]) - Int(seen[q + 2]))) / 3; count += 1
    } }
    return count > 700 ? sum / count : 999
  }
  var best = (0.0, 0.0, 1.0, far(0, 0, 1))
  let here = best.3
  for grow in [0.97, 0.985, 1, 1.015, 1.03] { for dy in stride(from: -24.0, through: 24, by: 2) { for dx in stride(from: -24.0, through: 24, by: 2) {
    let d = far(dx, dy, grow)
    if d < best.3 - 0.05 { best = (dx, dy, grow, d) }
  } } }
  // One pixel on the screen may hold several of the film.
  let loose = max(2, 1.5 * n(5) / Double(sw)), ok = abs(best.0) <= loose && abs(best.1) <= loose && best.2 == 1 && best.3 < 40
  print(ok ? "GENAU" : here > 900 ? "SCHWARZ" : "DANEBEN", String(format: "verschoben %.0f/%.0f, Größe %.3f, Abstand %.1f statt %.1f", best.0, best.1, best.2, best.3, here), "\(sw)x\(sh)")
case "info":
  let asset = AVURLAsset(url: URL(fileURLWithPath: a[2]))
  for track in asset.tracks {
    guard track.mediaType == .video, let f = track.formatDescriptions.first else { print(track.mediaType.rawValue, track.timeRange.duration.seconds); continue }
    let d = CMVideoFormatDescriptionGetDimensions(f as! CMFormatDescription), shown = CMVideoFormatDescriptionGetPresentationDimensions(f as! CMFormatDescription, usePixelAspectRatio: true, useCleanAperture: true)
    print("\(d.width)x\(d.height) gezeigt \(Int(shown.width.rounded()))x\(Int(shown.height.rounded())), \(String(format: "%.2f", asset.duration.seconds)) s, \(track.nominalFrameRate) Bilder")
  }
case "backdrop":
  // Something colourful behind all windows, to see how glass looks: backdrop <seconds>
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let sheet = NSWindow(contentRect: NSScreen.main!.frame, styleMask: [.borderless], backing: .buffered, defer: false)
  sheet.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
  sheet.ignoresMouseEvents = true
  sheet.contentView = Paint(frame: sheet.frame)
  sheet.orderFrontRegardless()
  DispatchQueue.main.asyncAfter(deadline: .now() + n(2)) { exit(0) }
  app.run()
case "strip":
  // The slim bar below a window: its place, or nothing.
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list where w[kCGWindowOwnerName as String] as? String == "IINA Pro" {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    if b["Height"] == 28, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.5 { print(Int(b["X"] ?? 0), Int(b["Y"] ?? 0), Int(b["Width"] ?? 0)) }
  }
case "faint":
  // The strength of the slim bar below a window in percent, or nothing.
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list where w[kCGWindowOwnerName as String] as? String == "IINA Pro" {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    if b["Height"] == 28 { print(Int(((w[kCGWindowAlpha as String] as? Double ?? 1) * 100).rounded()), Int(b["Y"] ?? 0)) }
  }
case "wins":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list where w[kCGWindowOwnerName as String] as? String == a[2] {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    print(Int(b["X"] ?? 0), Int(b["Y"] ?? 0), Int(b["Width"] ?? 0), Int(b["Height"] ?? 0), w[kCGWindowName as String] ?? "")
  }
case "service":
  let board = NSPasteboard.withUniqueName()
  board.writeObjects(a[2...].map { URL(fileURLWithPath: $0) as NSURL })
  NSUpdateDynamicServices(); sleep(2)
  print("service:", NSPerformService("Assign Prompt and References", board))
case "opens":
  for e in a[2...] { print(e, UTType(filenameExtension: e).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }?.lastPathComponent ?? "-") }
case "icon":
  let image = NSWorkspace.shared.icon(forFile: a[2]), size = NSSize(width: 256, height: 256)
  let out = NSImage(size: size, flipped: false) { r in NSColor(white: 0.75, alpha: 1).setFill(); r.fill(); image.draw(in: r); return true }
  try? NSBitmapImageRep(data: out.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[3]))
case "sounds":
  let base = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/"
  for s in ["dock/drag to trash.aif", "finder/move to trash.aif"] { print(s, FileManager.default.fileExists(atPath: base + s)) }
default: break
}
