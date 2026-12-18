import AppKit
// A clean, staged desktop for recording the drift nudge: a report being written, then a video site, then back.
// Region (AppKit coords): x 40, y 40, 1280 x 800 on a 1440 x 900 screen.
let R = NSRect(x: 40, y: 40, width: 1280, height: 800)
let paper = NSColor(red: 0.906, green: 0.925, blue: 0.910, alpha: 1), ink = NSColor(red: 0.086, green: 0.129, blue: 0.122, alpha: 1)
let soft = NSColor(red: 0.373, green: 0.439, blue: 0.420, alpha: 1), mist = NSColor(red: 0.812, green: 0.859, blue: 0.835, alpha: 1)
let t0 = Date()
func now() -> Double { Date().timeIntervalSince(t0) }

final class Backdrop: NSView {
    override func draw(_ r: NSRect) {
        paper.setFill(); bounds.fill()
        mist.setStroke()
        for k in 0..<3 {
            let p = NSBezierPath(); p.lineWidth = 1.2
            let y = 620 - CGFloat(k) * 26
            p.move(to: NSPoint(x: -20, y: y)); p.curve(to: NSPoint(x: 1300, y: y + 40), controlPoint1: NSPoint(x: 400, y: y + 70), controlPoint2: NSPoint(x: 900, y: y - 60)); p.stroke()
            let q = NSBezierPath(); q.lineWidth = 1.2
            let z = 150 - CGFloat(k) * 26
            q.move(to: NSPoint(x: -20, y: z)); q.curve(to: NSPoint(x: 1300, y: z + 30), controlPoint1: NSPoint(x: 500, y: z - 60), controlPoint2: NSPoint(x: 900, y: z + 70)); q.stroke()
        }
    }
}

let report = """
Q3 report

Revenue grew 18% over the quarter, led by the new annual plans. Churn held at 2.1%, the lowest since launch.

What worked: the onboarding rewrite cut time to first task from nine minutes to four. Support tickets fell by a third.

What we change next: pricing for teams, and a slower, clearer launch for the mobile app.
"""

final class Doc: NSView {
    var typed = 0.0
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        let n = min(report.count, Int(typed))
        let text = String(report.prefix(n))
        let lines = text.components(separatedBy: "\n")
        var y: CGFloat = 30
        for (i, l) in lines.enumerated() {
            let head = i == 0
            let a: [NSAttributedString.Key: Any] = [.font: head ? NSFont.systemFont(ofSize: 20, weight: .semibold) : NSFont.systemFont(ofSize: 13),
                                                    .foregroundColor: head ? ink : NSColor(white: 0.2, alpha: 1)]
            let s = NSAttributedString(string: l, attributes: a)
            let rect = s.boundingRect(with: NSSize(width: bounds.width - 72, height: 400), options: [.usesLineFragmentOrigin])
            s.draw(with: NSRect(x: 36, y: y, width: bounds.width - 72, height: rect.height + 4), options: [.usesLineFragmentOrigin])
            y += max(rect.height, head ? 26 : 16) + (head ? 12 : 4)
        }
    }
}

final class Video: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        NSColor(white: 0.97, alpha: 1).setFill(); bounds.fill()
        let v = NSRect(x: 18, y: 16, width: bounds.width - 36, height: (bounds.width - 36) * 9 / 16)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: v, xRadius: 12, yRadius: 12).addClip()
        NSColor(red: 0.12, green: 0.10, blue: 0.20, alpha: 1).setFill(); v.fill()
        let t = now()
        for (k, c) in [NSColor.systemPurple, .systemPink, .systemOrange, .systemTeal].enumerated() {
            let a = t * 0.5 + Double(k) * 1.7
            let cx = v.midX + CGFloat(cos(a)) * v.width * 0.28, cy = v.midY + CGFloat(sin(a * 1.3)) * v.height * 0.25
            NSGradient(starting: c.withAlphaComponent(0.7), ending: c.withAlphaComponent(0))!.draw(in: NSBezierPath(ovalIn: NSRect(x: cx - 160, y: cy - 160, width: 320, height: 320)), relativeCenterPosition: .zero)
        }
        NSColor(white: 1, alpha: 0.25).setFill(); NSRect(x: v.minX, y: v.maxY - 5, width: v.width, height: 5).fill()
        NSColor.systemRed.setFill(); NSRect(x: v.minX, y: v.maxY - 5, width: v.width * CGFloat(0.31 + t * 0.004), height: 5).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSAttributedString(string: "Lo-fi beats to study to", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor(white: 0.1, alpha: 1)]).draw(at: NSPoint(x: 18, y: v.maxY + 12))
        NSAttributedString(string: "2.4M watching · Recommended for you", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor(white: 0.45, alpha: 1)]).draw(at: NSPoint(x: 18, y: v.maxY + 34))
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let back = NSWindow(contentRect: R, styleMask: .borderless, backing: .buffered, defer: false)
back.contentView = Backdrop(); back.isReleasedWhenClosed = false
let doc = NSWindow(contentRect: NSRect(x: 420, y: 326, width: 430, height: 300), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
doc.title = "Q3 report"; let docView = Doc(); doc.contentView = docView; doc.isReleasedWhenClosed = false
let vid = NSWindow(contentRect: NSRect(x: 590, y: 306, width: 395, height: 286), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
vid.title = "Lo-fi beats to study to - YouTube"; let vidView = Video(); vid.contentView = vidView; vid.isReleasedWhenClosed = false

let A = Double(CommandLine.arguments.dropFirst().first ?? "") ?? 4      // video opens
let B = Double(CommandLine.arguments.dropFirst(2).first ?? "") ?? 19    // back to work
let END = B + 4
back.level = .floating; for w in [doc, vid] { w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) }
back.orderFrontRegardless(); doc.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
    let t = now()
    if t < A { docView.typed = t * 22 } else if t > B { docView.typed = A * 22 + (t - B) * 22 }
    docView.needsDisplay = true
    if vid.isVisible { vidView.needsDisplay = true }
    if t >= A, t < B, !vid.isVisible { vid.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true) }
    if t >= B, vid.isVisible { vid.orderOut(nil); doc.makeKeyAndOrderFront(nil) }
    if t >= END { exit(0) }
}
app.run()
