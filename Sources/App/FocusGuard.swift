import AppKit

/// Focus mode: 30 seconds to open what the task needs, then only those apps (two at most) can be used until it ends.
/// Nothing the user had open is ever closed. Other apps are hidden, and opening one leads straight back to the task.
@MainActor
final class FocusGuard {
    private struct Saved: Codable { var task: String, allowed: [String], hidden: Set<String>, locked: Bool }

    static let settling: TimeInterval = 30, mostApps = 2
    /// Never blocked: needed to answer a system question, take a call or dictate.
    private static let exempt: Set<String> = ["com.apple.finder", "com.apple.systempreferences", "com.apple.FaceTime", "us.zoom.xos", "com.electron.wispr-flow"]
    nonisolated static let browser = "com.google.Chrome"

    private let model: Model
    private let tell: (String) -> Void
    private let testOnly = ProcessInfo.processInfo.environment["ONETASK_GUARD_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
    private let isTest = ProcessInfo.processInfo.environment["ONETASK_SUITE"] != nil
    private var saved: Saved? { didSet { model.defaults.set(saved.flatMap { try? JSONEncoder().encode($0) }, forKey: "focusGuard") } }
    private var on = false, turn = 0, skip: String?
    private var used: [String] = []       // apps used while settling, latest last
    private var current: String?          // the allowed app used last
    private var lastTold = Date.distantPast
    private var tabs = TabLimit(), tabTimer: Timer?
    private var foxTabs = TabLimit(), fox = FirefoxTabs(), foxTimer: Timer?, foxAsked = false

    var enabled: Bool {
        get { model.defaults.object(forKey: "focusMode") as? Bool ?? true }
        set { model.defaults.set(newValue, forKey: "focusMode"); update(front: NSWorkspace.shared.frontmostApplication) }
    }
    var locked: Bool { on && saved?.locked == true }
    var allowed: [String] { saved?.allowed ?? [] }

    init(model: Model, tell: @escaping (String) -> Void) {
        self.model = model
        self.tell = tell
        if let d = model.defaults.data(forKey: "focusGuard") { saved = try? JSONDecoder().decode(Saved.self, from: d) }
        // Relaunched mid task: carry on if it was locked. Never take over a task that began without focus mode.
        if wanted { if let s = saved, s.task == model.core.task, s.locked { on = true; current = s.allowed.last; watchTabs() } else { skip = model.core.task } }
    }

    private var wanted: Bool { enabled && model.core.phase == .running && !model.isRest && (!isTest || testOnly != nil) }

    /// Call whenever the timer changes.
    func update(front: NSRunningApplication?) {
        if model.core.phase == .idle { skip = nil }
        let want = wanted && skip != model.core.task
        if want, !on || saved?.task != model.core.task { begin(front) } else if !want, on { end() }
        if model.core.phase == .idle { saved = nil }
    }

    private func begin(_ front: NSRunningApplication?) {
        if !on { quiet(true) }
        on = true
        turn += 1
        if saved?.task == model.core.task, saved?.locked == true { lock(); return }     // resumed
        if saved?.locked == true { showHidden() }                                       // switched straight from another task
        saved = Saved(task: model.core.task, allowed: [], hidden: [], locked: false)
        stopTabs()
        used = []
        if let front { note(front) }
        let mine = turn
        // After the dial has shown the new task.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { [weak self] in
            if let self, self.turn == mine { self.tell("Open the \(Self.mostApps) apps you need. Locking in \(Int(Self.settling - 4)) seconds.") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settling) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.saved?.allowed = Array(self.used.suffix(Self.mostApps))
            self.lock()
            let names = self.allowed.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName }
            self.tell("Locked: \(names.isEmpty ? "everything" : names.joined(separator: " + ")) until you finish.")
        }
    }

    private func lock() {
        saved?.locked = true
        if current.map({ allowed.contains($0) }) != true { current = allowed.last }
        let visible = Self.appsWithWindows()
        for app in NSWorkspace.shared.runningApplications where guards(app) && !app.isHidden && visible.contains(app.processIdentifier) {
            guard let id = app.bundleIdentifier, !allowed.contains(id) else { continue }
            app.hide()
            saved?.hidden.insert(id)
        }
        if let front = NSWorkspace.shared.frontmostApplication { activated(front) }
        watchTabs()
    }

    private func end() {
        on = false
        turn += 1
        stopTabs()
        quiet(false)
        showHidden()
    }

    private func showHidden() {
        let front = NSWorkspace.shared.frontmostApplication
        for app in NSWorkspace.shared.runningApplications where app.isHidden {
            if let id = app.bundleIdentifier, saved?.hidden.contains(id) == true { app.unhide() }
        }
        saved?.hidden = []
        // Coming back must not cover what is in front.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if let front, !front.isTerminated { front.activate() } }
    }

    private func isApp(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app != .current && app.bundleIdentifier.map { !Self.exempt.contains($0) } == true
    }
    private func guards(_ app: NSRunningApplication) -> Bool { isApp(app) && testOnly?.contains(app.bundleIdentifier!) ?? true }

    private func note(_ app: NSRunningApplication) {
        guard isApp(app), let id = app.bundleIdentifier else { return }
        used.removeAll { $0 == id }
        used.append(id)
    }

    /// Call when another app comes to the front.
    func activated(_ app: NSRunningApplication) {
        guard on, let id = app.bundleIdentifier else { return }
        guard locked else { note(app); return }
        if allowed.contains(id) { current = id; return }
        guard guards(app) else { return }
        saved?.hidden.insert(id)
        hide(app)
        goBack(from: app)
        guard Date().timeIntervalSince(lastTold) > 1.5 else { return }      // hiding one app can bring up another
        lastTold = Date()
        tell("\(app.localizedName ?? "That app") is locked. You're on: \(model.core.task)")
    }

    /// Call when an app reappears without coming to the front.
    func unhidden(_ app: NSRunningApplication) {
        guard locked, guards(app), let id = app.bundleIdentifier, !allowed.contains(id) else { return }
        hide(app)
    }

    /// An app that is still opening can ignore the request or reappear just after it, so keep checking for a few seconds.
    private func hide(_ app: NSRunningApplication, tries: Int = 15) {
        if !app.isHidden || tries == 15 { app.hide() }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.locked, !app.isTerminated, let id = app.bundleIdentifier, !self.allowed.contains(id) else { return }
            // A full screen app calls itself hidden but stays on screen, so leave its Space as well.
            if tries % 4 == 0, NSWorkspace.shared.frontmostApplication == app { self.goBack(from: app) }
            self.hide(app, tries: tries - 1)
        }
    }

    private func goBack(from app: NSRunningApplication) {
        let running = ([current].compactMap { $0 } + allowed.reversed()).lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        let target = running.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        if let target { NSWorkspace.shared.openApplication(at: target, configuration: .init()) }
    }

    /// From the menu: a wrong pick can be swapped, but never more than two at once.
    func toggle(_ app: NSRunningApplication) {
        guard locked, let id = app.bundleIdentifier else { return }
        if allowed.contains(id) { saved?.allowed.removeAll { $0 == id }; if current == id { current = allowed.last }; saved?.hidden.insert(id); hide(app) }
        else if allowed.count < Self.mostApps {
            saved?.allowed.append(id); saved?.hidden.remove(id); app.unhide(); current = id; goBack(from: app)
        }
        watchTabs()
    }
    var choices: [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter(isApp).sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") } }

    // MARK: Chrome tabs

    private func stopTabs() { stopChrome(); foxTimer?.invalidate(); foxTimer = nil; foxTabs = TabLimit(); fox = FirefoxTabs(); foxAsked = false }
    private func stopChrome() { tabTimer?.invalidate(); tabTimer = nil; tabs = TabLimit() }

    private func watchTabs() {
        watchChrome()
        guard locked, allowed.contains(FirefoxTabs.id) else { foxTimer?.invalidate(); foxTimer = nil; foxTabs = TabLimit(); fox = FirefoxTabs(); return }
        guard foxTimer == nil else { return }
        foxTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFirefox() } }
    }

    private func checkFirefox() {
        guard locked, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == FirefoxTabs.id else { return }
        guard FirefoxTabs.allowed else {        // starts working by itself once allowed
            if !foxAsked { foxAsked = true; FirefoxTabs.ask(); tell("Turn on Not A Goldfish under Accessibility to limit Firefox tabs.") }
            return
        }
        guard let ids = fox.list(strayed: { tell("That window is locked. You're on: \(model.core.task)") }) else { return }
        let extra = foxTabs.extra(in: ids)
        guard let last = extra.last else { return }
        fox.close(last)         // one at a time, the next check takes the rest
        tell("\(TabLimit.most) tabs is the limit. Close one first.")
    }

    private func watchChrome() {
        guard locked, allowed.contains(Self.browser) else { stopChrome(); return }
        guard tabTimer == nil else { return }
        // macOS asks the user once whether the app may control Chrome. Asked off the main thread, as it waits for the answer.
        let mine = turn
        DispatchQueue.global().async {
            let target = NSAppleEventDescriptor(bundleIdentifier: Self.browser)
            let ok = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true) == noErr
            DispatchQueue.main.async {
                guard self.turn == mine, self.locked, self.tabTimer == nil else { return }
                guard ok else { self.tell("Can't limit Chrome tabs until you allow it in Privacy, Automation."); return }
                self.checkTabs()
                self.tabTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkTabs() } }
            }
        }
    }

    private lazy var listTabs = NSAppleScript(source: "tell application id \"\(Self.browser)\" to get id of tabs of windows")

    private func checkTabs() {
        guard locked, !NSRunningApplication.runningApplications(withBundleIdentifier: Self.browser).isEmpty else { return }
        guard tabs.accepted == nil || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.browser else { return }
        var error: NSDictionary?
        guard let reply = listTabs?.executeAndReturnError(&error), error == nil else { return }
        func flat(_ d: NSAppleEventDescriptor) -> [String] {
            d.descriptorType == typeAEList ? (0..<d.numberOfItems).flatMap { d.atIndex($0 + 1).map(flat) ?? [] } : d.stringValue.map { [$0] } ?? []
        }
        let ids = flat(reply).filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
        let extra = tabs.extra(in: ids)
        guard !extra.isEmpty else { return }
        for id in extra {
            NSAppleScript(source: """
                tell application id "\(Self.browser)"
                repeat with w in windows
                repeat with t in tabs of w
                if (id of t as text) is "\(id)" then
                close t
                return
                end if
                end repeat
                end repeat
                end tell
                """)?.executeAndReturnError(nil)
        }
        tell("\(TabLimit.most) tabs is the limit. Close one first.")
    }

    /// macOS lets only a shortcut switch Do Not Disturb. Does nothing if the two shortcuts are not installed.
    private func quiet(_ on: Bool) {
        guard !isTest else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["run", on ? "OneTask Quiet On" : "OneTask Quiet Off"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    private static func appsWithWindows() -> Set<pid_t> {
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(all.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
    }
}
