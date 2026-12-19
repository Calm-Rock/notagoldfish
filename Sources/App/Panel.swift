import AppKit
import SwiftUI

/// Always on top, on every Space, over full screen apps, and never steals focus from the app in front.
final class PillPanel: NSPanel {
    let model: Model
    var onRightClick: ((NSEvent) -> Void)?
    /// Set while the panel hangs under the menu bar icon instead of sitting at `home`.
    var dropPoint: NSPoint?
    private(set) var closedAt = Date.distantPast
    /// Centre of the small ring. Every frame is computed from this, so nothing drifts.
    private var home = NSPoint.zero
    private var host: PillHost!
    private var downAt: NSPoint?
    private var downHome = NSPoint.zero
    private var dragged = false

    init(model: Model) {
        self.model = model
        super.init(contentRect: NSRect(origin: .zero, size: PillView.size(model)),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Not A Goldfish"
        host = PillHost(rootView: PillView(m: model))
        host.sizingOptions = []
        host.onHover = { [weak model] in if model?.hover != $0 { model?.hover = $0 } }
        contentView = host

        let v = NSScreen.main?.visibleFrame ?? .zero
        home = NSPoint(x: v.maxX - 30, y: v.maxY - 26)
        if let s = model.defaults.string(forKey: "dot") { home = NSPointFromString(s) }
        else if let s = model.defaults.string(forKey: "frame") {       // position from the older, wider pill
            let f = NSRectFromString(s)
            if f.width > 0 { home = NSPoint(x: f.minX + 18, y: f.midY) }
        }
        keepOnScreen()
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        // Clicking away folds the entry box; the draft is kept. The rename bubble closes unsaved.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isKeyWindow else { return }
            if self.model.renaming != nil { self.model.renameDone?(false) }
            guard self.model.setup || self.model.pinned else { return }
            self.closedAt = Date()
            self.model.setup = false
            self.model.pinned = false
        }
    }

    // MARK: Position

    func layoutPill() {
        if !model.setup, !model.pinned, !model.dialShown { dropPoint = nil }
        let size = PillView.size(model)
        var f = NSRect(x: home.x - size.width / 2, y: home.y - size.height / 2, width: size.width, height: size.height)
        if let p = dropPoint { f.origin = NSPoint(x: p.x - size.width / 2, y: p.y - size.height + PillView.margin - 6) }
        f = clamped(f)
        // Where the dial should grow from, relative to its centre (SwiftUI's y points down).
        let from = dropPoint ?? home
        model.dotOffset = model.dialShown ? CGSize(width: from.x - f.midX, height: f.midY - from.y) : .zero
        if f != frame { setFrame(f, display: true) }
        DispatchQueue.main.async { [weak self] in self?.host.checkHover() }
    }

    private func screenFor(_ p: NSPoint) -> NSScreen? { NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main }

    private func clamped(_ f: NSRect) -> NSRect {
        guard let v = screenFor(dropPoint ?? home)?.visibleFrame else { return f }
        var f = f
        // The invisible shadow margin may hang over the edge.
        let slack = Self.margin(f) - 2
        f.origin.x = min(max(f.minX, v.minX - slack), v.maxX - f.width + slack)
        f.origin.y = min(max(f.minY, v.minY - slack), v.maxY - f.height + slack)
        return f
    }

    /// Width of the invisible shadow border around what is drawn.
    static func margin(_ f: NSRect) -> CGFloat { f.width > PillView.dot + PillView.dotMargin * 2 ? PillView.margin : PillView.dotMargin }

    func keepOnScreen() {
        if let v = screenFor(home)?.visibleFrame {
            let r = PillView.dot / 2 + 2
            home.x = min(max(home.x, v.minX + r), v.maxX - r)
            home.y = min(max(home.y, v.minY + r), v.maxY - r)
        }
        layoutPill()
    }

    // MARK: Drag from anywhere except text fields. A click without a drag still reaches the buttons.

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .keyDown:
            // Tab, or Right arrow at the end of the name, takes the grey completion.
            if model.setup, e.keyCode == 48 || e.keyCode == 124, e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
               model.completion != nil, let field = firstResponder as? NSTextView, field.string == model.draft,
               e.keyCode == 48 || (field.selectedRanges.first?.rangeValue.location ?? 0) >= (field.string as NSString).length {
                model.acceptCompletion()
                DispatchQueue.main.async { [weak self] in
                    if let f = self?.firstResponder as? NSTextView { f.setSelectedRange(NSRange(location: (f.string as NSString).length, length: 0)) }
                }
                return
            }
        case .rightMouseDown:
            if !model.setup, model.renaming == nil { onRightClick?(e); return }
        case .leftMouseDown:
            dragged = false
            let hit = contentView?.hitTest(e.locationInWindow)
            downAt = hit is NSTextView || hit is NSTextField || dropPoint != nil ? nil : NSEvent.mouseLocation
            downHome = home
        case .leftMouseDragged:
            if let downAt {
                let p = NSEvent.mouseLocation, dx = p.x - downAt.x, dy = p.y - downAt.y
                if dragged || hypot(dx, dy) > 3 {
                    dragged = true
                    home = NSPoint(x: downHome.x + dx, y: downHome.y + dy)
                    layoutPill()
                    return
                }
            }
        case .leftMouseUp:
            if dragged {
                dragged = false; downAt = nil
                keepOnScreen()
                model.defaults.set(NSStringFromPoint(home), forKey: "dot")
                // Release far outside, so a button under the pointer does not fire.
                if let away = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -9999, y: -9999), modifierFlags: [],
                                                 timestamp: e.timestamp, windowNumber: windowNumber, context: nil,
                                                 eventNumber: e.eventNumber, clickCount: 1, pressure: 0) { super.sendEvent(away) }
                return
            }
            // An agent's bubble: a click goes to its terminal.
            if let t = model.talkTap, model.talk == t.text, model.ask == nil, !model.setup, model.renaming == nil {
                model.talkTap = nil; model.talk = nil
                t.run()
                return
            }
            if downAt != nil, model.core.phase == .idle, !model.setup, !model.dialShown, model.ask == nil { open(); return }   // a question's buttons get their click
        default: break
        }
        super.sendEvent(e)
    }

    /// Opens the entry box, or the dial if a timer is on. With a point, it hangs from there (the menu bar icon).
    func open(under point: NSPoint? = nil) {
        dropPoint = point
        if model.core.phase == .idle { model.setup = true } else { model.pinned = true }
        layoutPill()
        makeKeyAndOrderFront(nil)
    }
}

/// Reacts to the first click and to hover even when another app is in front.
final class PillHost: NSHostingView<PillView> {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a); area = a
        DispatchQueue.main.async { [weak self] in self?.checkHover() }
    }
    func checkHover() {
        guard let window else { return }
        // The shadow margin is not part of the dial.
        let edge = PillPanel.margin(window.frame) - 3
        onHover?(window.isVisible && window.frame.insetBy(dx: edge, dy: edge).contains(NSEvent.mouseLocation))
    }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); if e.trackingArea === area { checkHover() } }
    override func mouseMoved(with e: NSEvent) { super.mouseMoved(with: e); checkHover() }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); if e.trackingArea === area { onHover?(false) } }
}
