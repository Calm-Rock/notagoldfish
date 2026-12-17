import AppKit

/// Firefox has no scripting, so its tabs are read and closed through macOS Accessibility, which the user allows once.
/// Only the tab strip is looked at, never the page.
@MainActor
final class FirefoxTabs {
    nonisolated static let id = "org.mozilla.firefox"
    static var allowed: Bool { AXIsProcessTrusted() }
    static func ask() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    private var window: AXUIElement?            // the one window this task may use
    private var strip: AXUIElement?
    private var known: [(id: String, tab: AXUIElement)] = [], next = 0

    private func get(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    private func element(_ e: AXUIElement, _ key: String) -> AXUIElement? { get(e, key).map { $0 as! AXUIElement } }
    private func children(_ e: AXUIElement) -> [AXUIElement] { get(e, "AXChildren") as? [AXUIElement] ?? [] }
    private func role(_ e: AXUIElement) -> String { get(e, "AXRole") as? String ?? "" }

    private func findStrip(_ e: AXUIElement, depth: Int = 0) -> AXUIElement? {
        let r = role(e)
        if r == "AXTabGroup", children(e).contains(where: { get($0, "AXSubrole") as? String == "AXTabButton" }) { return e }
        guard depth < 9, r != "AXWebArea" else { return nil }
        for c in children(e) { if let s = findStrip(c, depth: depth + 1) { return s } }
        return nil
    }

    /// The task window's tabs, in the order first seen. Leads back to that window when another one is in front. Nil when there is nothing to check.
    func list(strayed: () -> Void) -> [String]? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.id).first(where: \.isActive) else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        guard let focused = element(ax, "AXFocusedWindow") else { return nil }
        if let w = window, role(w) != "AXWindow" { window = nil; strip = nil }      // it was closed: the next one takes over
        if window == nil {
            guard let s = findStrip(focused) else { return nil }
            window = focused; strip = s
        }
        guard let w = window else { return nil }
        if !CFEqual(w, focused) {
            // Windows without tabs are sign-in pop-ups and dialogs, which the task may need.
            guard findStrip(focused) != nil else { return nil }
            AXUIElementSetAttributeValue(w, "AXMain" as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, "AXRaise" as CFString)
            strayed()
            return nil
        }
        if strip == nil || role(strip!) != "AXTabGroup" { strip = findStrip(w) }
        guard let strip else { return nil }
        let tabs = children(strip).filter { get($0, "AXSubrole") as? String == "AXTabButton" }
        guard !tabs.isEmpty else { return nil }
        known = known.filter { k in tabs.contains { CFEqual($0, k.tab) } }
        for t in tabs where !known.contains(where: { CFEqual($0.tab, t) }) { next += 1; known.append(("\(next)", t)) }
        return known.map(\.id)
    }

    /// Presses the tab's own close button. Firefox hides it on narrow tabs unless they are selected.
    func close(_ id: String) {
        guard let tab = known.first(where: { $0.id == id })?.tab else { return }
        AXUIElementPerformAction(tab, "AXPress" as CFString)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
            if let x = children(tab).last(where: { role($0) == "AXButton" }) { AXUIElementPerformAction(x, "AXPress" as CFString) }
        }
    }
}
