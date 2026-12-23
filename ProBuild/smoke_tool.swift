import AppKit
import UniformTypeIdentifiers
let a = CommandLine.arguments
func n(_ i: Int) -> Double { Double(a[i]) ?? 0 }
func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left, _ clicks: Int64 = 1) {
  let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)
  e?.setIntegerValueField(.mouseEventClickState, value: clicks)
  e?.post(tap: .cghidEventTap); usleep(40000)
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
case "scroll":
  post(.mouseMoved, CGPoint(x: n(2), y: n(3)))
  for _ in 0..<abs(Int(n(4))) {
    CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: n(4) > 0 ? 1 : -1, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); usleep(40000)
  }
case "win":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list where w[kCGWindowOwnerName as String] as? String == "IINA Pro" {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:], t = w[kCGWindowName as String] as? String ?? ""
    let line = "\(Int(b["X"] ?? 0)) \(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0)) \(Int(b["Height"] ?? 0))"
    if a.count < 3 { print(line, w[kCGWindowLayer as String] ?? "", t) } else if t.contains(a[2]) { print(line); break }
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
  print("service:", NSPerformService("Prompt und Referenzen verbinden", board))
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
