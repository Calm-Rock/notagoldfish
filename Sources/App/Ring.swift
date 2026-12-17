import AppKit
import SwiftUI

/// The countdown ring. Its colours flow around continuously. Core Animation does the moving,
/// so the app itself does no work per frame.
struct Ring: NSViewRepresentable {
    enum Mood { case idle, focus, ending, rest, alarm }
    var fraction: Double
    var mood: Mood
    var moving: Bool
    var lineWidth: CGFloat

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ v: RingView, context: Context) { v.apply(self) }
}

final class RingView: NSView {
    private let track = CAShapeLayer(), colours = CAGradientLayer(), arc = CAShapeLayer(), holder = CALayer()
    private var spec: Ring?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        track.fillColor = nil
        // Grey that shows on both light and dark backgrounds.
        track.strokeColor = NSColor(white: 0.55, alpha: 0.45).cgColor
        arc.fillColor = nil; arc.strokeColor = NSColor.white.cgColor; arc.lineCap = .round
        colours.type = .conic
        colours.startPoint = CGPoint(x: 0.5, y: 0.5); colours.endPoint = CGPoint(x: 0.5, y: 0)
        holder.addSublayer(colours); holder.mask = arc
        layer?.addSublayer(track); layer?.addSublayer(holder)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    func apply(_ s: Ring) {
        let old = spec
        spec = s
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if old?.mood != s.mood { colours.colors = Self.palette(s.mood).map(\.cgColor) }
        colours.opacity = s.moving ? 1 : 0.45
        arc.strokeEnd = s.mood == .idle ? 1 : s.fraction
        CATransaction.commit()
        if old?.lineWidth != s.lineWidth { needsLayout = true }
        spin(s.moving)
    }

    private func spin(_ on: Bool) {
        let on = on && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !on { colours.removeAnimation(forKey: "flow"); return }
        guard colours.animation(forKey: "flow") == nil else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0; a.toValue = -2 * Double.pi
        a.duration = 4; a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        colours.add(a, forKey: "flow")
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let spec { spin(spec.moving) } }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let w = spec?.lineWidth ?? 3, c = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = CGMutablePath()
        path.addArc(center: c, radius: max(0, min(bounds.width, bounds.height) / 2 - w / 2),
                    startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for l in [track, arc] { l.frame = bounds; l.path = path; l.lineWidth = w }
        holder.frame = bounds
        colours.bounds = CGRect(origin: .zero, size: bounds.size); colours.position = c
        CATransaction.commit()
    }

    private static func palette(_ m: Ring.Mood) -> [NSColor] {
        func c(_ h: Double, _ s: Double = 0.75, _ b: Double = 1) -> NSColor { NSColor(hue: h, saturation: s, brightness: b, alpha: 1) }
        switch m {
        case .idle, .focus:     // the whole rainbow, ending where it began so there is no seam
            return [c(0.97, 0.75), c(0.06, 0.85), c(0.13, 0.85), c(0.35, 0.75, 0.9), c(0.49, 0.8, 0.95), c(0.60, 0.8), c(0.75, 0.65), c(0.87, 0.65), c(0.97, 0.75)]
        case .ending: return [c(0.13), c(0.07, 0.85), c(0.01, 0.7), c(0.07, 0.85), c(0.13)]
        case .rest: return [c(0.42, 0.6, 0.9), c(0.48, 0.7, 0.95), c(0.33, 0.5, 0.9), c(0.42, 0.6, 0.9)]
        case .alarm: return [c(0.02, 0.75), c(0.93, 0.6), c(0.08, 0.8), c(0.02, 0.75)]
        }
    }
}
