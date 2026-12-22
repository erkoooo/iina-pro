import AppKit
let a = CommandLine.arguments
func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton) {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)?.post(tap: .cghidEventTap); usleep(60000)
}
switch a[1] {
case "click", "right":
  let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!), right = a[1] == "right"
  post(.mouseMoved, p, .left)
  post(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left)
  post(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left)
case "drag":
  let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!), q = CGPoint(x: Double(a[4])!, y: Double(a[5])!)
  post(.mouseMoved, p, .left); post(.leftMouseDown, p, .left); usleep(300000)
  for i in 1...20 { let t = Double(i) / 20; post(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), .left) }
  usleep(400000); post(.leftMouseUp, q, .left)
case "service":
  let board = NSPasteboard.withUniqueName()
  board.writeObjects([URL(fileURLWithPath: a[2]) as NSURL])
  NSUpdateDynamicServices(); sleep(2)
  print("service:", NSPerformService("Prompt hinzufügen mit IINA Pro", board))
default: break
}
