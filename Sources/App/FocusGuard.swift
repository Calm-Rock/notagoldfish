import AppKit

/// Focus mode: 30 seconds to open what the task needs, then only those apps (2 to 4, set in Settings) can be used until it ends.
/// Nothing the user had open is ever closed. Other apps are hidden, and opening one leads straight back to the task.
/// Pausing, a break or ten unanswered minutes of time's up let go but keep the apps, so the same task comes back locked as it was.
@MainActor
final class FocusGuard {
    private struct Saved: Codable { var task: String, allowed: [String], hidden: Set<String>, locked: Bool }

    static let settling: TimeInterval = 30
    /// How many apps a locked task keeps.
    var mostApps: Int { focusApps(model.defaults.object(forKey: "focusApps") as? Int) }
    /// Never blocked: needed to answer a system question, take a call or reach a coding agent. The list is in Settings.
    private var exempt: Set<String> { systemAllowed.union(model.defaults.stringArray(forKey: "alwaysAllowed") ?? defaultAlwaysAllowed).union(agentApps()) }
    /// The apps coding agents run in (from their hooks), so an agent's own prompts are never hidden, whatever the list says.
    var agentApps: () -> Set<String> = { [] }
    private var tabMost: Int { tabLimit(model.defaults.object(forKey: "tabLimit") as? Int) }
    private var closesTabs: Bool { model.defaults.string(forKey: "tabOverLimit") == TabOverflow.close.rawValue }

    private let model: Model
    private let tell: (String) -> Void
    private let testOnly = ProcessInfo.processInfo.environment["ONETASK_GUARD_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
    private let isTest = ProcessInfo.processInfo.environment["ONETASK_SUITE"] != nil
    private var saved: Saved? { didSet { model.defaults.set(saved.flatMap { try? JSONEncoder().encode($0) }, forKey: "focusGuard") } }
    private var on = false, turn = 0, skip: String?
    private var used: [String] = []       // apps used while settling, latest last
    private var current: String?          // the allowed app used last
    private var place: String?            // the permitted app the user was last really in, always allowed ones included
    private var lastTold = Date.distantPast
    private var tabTimer: Timer?
    private var asked: Set<String> = [], scriptable: Set<String> = []     // browsers asked about, and those that may be controlled
    private var byID: [String: TabLimit] = [:], byCount: [String: CountLimit] = [:]
    private var lastLists: [String: [String: [String]]] = [:]             // browser: window: addresses, in tab order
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
        if wanted { if let s = saved, s.task == model.core.task, s.locked {
            on = true; current = s.allowed.last
            if let front = NSWorkspace.shared.frontmostApplication { remember(front) }
            watchTabs()
        } else { skip = model.core.task } }
    }

    /// Kept through time's up until the alarm gives up, so more time on the same task carries on with no gap.
    private var wanted: Bool { enabled && focusWanted(model.core, now: Date()) && (!isTest || testOnly != nil) }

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
        used = []; place = nil
        if let front { note(front); remember(front) }
        let mine = turn
        // After the dial has shown the new task.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { [weak self] in
            if let self, self.turn == mine { self.tell("Open the \(self.mostApps) apps you need. Locking in \(Int(Self.settling - 4)) seconds.") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settling) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.saved?.allowed = Array(self.used.suffix(self.mostApps))
            self.lock()
            let names = self.allowed.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName }
            let place = self.place.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName ?? knownAppNames[$0] }
            self.tell(lockedText(apps: names, place: place))
        }
    }

    private func lock() {
        saved?.locked = true
        if current.map({ allowed.contains($0) }) != true { current = allowed.last }
        if let p = place, !fits(p) { place = nil }          // used while settling but not kept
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
        app.activationPolicy == .regular && app != .current && app.bundleIdentifier.map { !exempt.contains($0) } == true
    }
    private func guards(_ app: NSRunningApplication) -> Bool { isApp(app) && testOnly?.contains(app.bundleIdentifier!) ?? true }

    private func note(_ app: NSRunningApplication) {
        guard isApp(app), let id = app.bundleIdentifier else { return }
        used.removeAll { $0 == id }
        used.append(id)
    }

    /// Whether an app is somewhere the user may be: kept (or, while settling, used) or always allowed, but not Finder, System Settings or this app.
    private func fits(_ id: String) -> Bool { isPlace(id, allowed: locked ? allowed : used, exempt: exempt, me: Bundle.main.bundleIdentifier) }
    private func remember(_ app: NSRunningApplication) {
        if app.activationPolicy == .regular, app != .current, let id = app.bundleIdentifier, fits(id) { place = id }
    }

    /// The task got a new name: the same block carries on, locked to the same apps, with no new 30 s to settle.
    func renamed(_ old: String, to new: String) {
        if let s = saved, sameTaskName(s.task, old) { saved?.task = new }
        if let s = skip, sameTaskName(s, old) { skip = new }
    }

    /// Call when another app comes to the front.
    func activated(_ app: NSRunningApplication) {
        guard on, let id = app.bundleIdentifier else { return }
        if !locked { note(app) }
        remember(app)
        guard locked else { return }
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

    /// Back to where the user was. Opens nothing if none of it is running (never Finder): macOS brings up the next app.
    private func goBack(from app: NSRunningApplication) {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        guard let id = backTo(place: place, current: current, allowed: allowed, exempt: exempt, me: Bundle.main.bundleIdentifier, running: running),
              let target = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL else { return }
        NSWorkspace.shared.openApplication(at: target, configuration: .init())
    }

    /// From the menu: a wrong pick can be swapped, but never more than the setting allows at once.
    func toggle(_ app: NSRunningApplication) {
        guard locked, let id = app.bundleIdentifier else { return }
        if allowed.contains(id) { saved?.allowed.removeAll { $0 == id }; if current == id { current = allowed.last }; if place == id { place = nil }; saved?.hidden.insert(id); hide(app) }
        else if allowed.count < mostApps {
            saved?.allowed.append(id); saved?.hidden.remove(id); app.unhide(); current = id; place = id; goBack(from: app)
        }
        watchTabs()
    }
    var choices: [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter(isApp).sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") } }

    // MARK: Browser tabs

    private func stopTabs() {
        tabTimer?.invalidate(); tabTimer = nil
        asked = []; scriptable = []; byID = [:]; byCount = [:]; lastLists = [:]
        stopFirefox()
    }
    private func stopFirefox() { foxTimer?.invalidate(); foxTimer = nil; foxTabs = TabLimit(); fox = FirefoxTabs(); foxAsked = false }

    /// Limits the tabs of every allowed browser, unless the limit is off in Settings.
    private func watchTabs() {
        guard locked, tabMost > 0 else { stopTabs(); return }
        for id in allowed where Places.scripted.contains(id) && !asked.contains(id) {
            asked.insert(id)
            // macOS asks the user once whether the app may control the browser. Asked off the main thread, as it waits for the answer.
            let mine = turn, name = Places.name(of: id)
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                DispatchQueue.main.async {
                    guard self.turn == mine, self.locked else { return }
                    if status == noErr { self.scriptable.insert(id); self.checkTabs(id) }
                    else if status == -600 { self.asked.remove(id) }        // not running: asked once it is in front
                    else { self.tell("Can't limit \(name) tabs until you allow it in Privacy, Automation.") }
                }
            }
        }
        if tabTimer == nil {
            tabTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFront() } }
        }
        guard allowed.contains(FirefoxTabs.id) else { stopFirefox(); return }
        guard foxTimer == nil else { return }
        foxTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFirefox() } }
    }

    private func checkFront() {
        guard locked, tabMost > 0, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, allowed.contains(id) else { return }
        if scriptable.contains(id) { checkTabs(id) } else if Places.scripted.contains(id), !asked.contains(id) { watchTabs() }
    }

    private func checkTabs(_ id: String) {
        guard locked, !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return }
        if Places.chromium.contains(id) { checkByID(id) } else { checkByCount(id) }
    }

    private var scripts: [String: NSAppleScript] = [:]
    private func run(_ key: String, _ source: String) -> NSAppleEventDescriptor? {
        if scripts[key] == nil { scripts[key] = NSAppleScript(source: source) }
        var error: NSDictionary?
        guard let reply = scripts[key]?.executeAndReturnError(&error), error == nil else { return nil }
        return reply
    }
    private static func strings(_ d: NSAppleEventDescriptor) -> [String] {
        d.descriptorType == typeAEList ? (0..<d.numberOfItems).flatMap { d.atIndex($0 + 1).map(strings) ?? [] } : d.stringValue.map { [$0] } ?? []
    }

    /// Chrome, Edge and Brave number their tabs. Private windows are skipped.
    private func checkByID(_ id: String) {
        guard byID[id] == nil || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id else { return }
        let list = """
            set out to {}
            tell application id "\(id)"
            repeat with w in windows
            set m to "normal"
            try
            set m to (mode of w as text)
            end try
            if m is not "incognito" then
            repeat with t in tabs of w
            set end of out to (id of t as text)
            end repeat
            end if
            end repeat
            end tell
            return out
            """
        guard let reply = run("list " + id, list) else { return }
        let ids = Self.strings(reply).filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
        var limit = byID[id] ?? TabLimit(most: tabMost)
        limit.most = tabMost
        let over = closesTabs ? limit.extra(in: ids) : limit.unwarned(in: ids)
        byID[id] = limit
        guard !over.isEmpty else { return }
        guard closesTabs else { tell(overLimitText(ids.count)); return }
        for tab in over {
            NSAppleScript(source: """
                tell application id "\(id)"
                repeat with w in windows
                repeat with t in tabs of w
                if (id of t as text) is "\(tab)" then
                close t
                return
                end if
                end repeat
                end repeat
                end tell
                """)?.executeAndReturnError(nil)
        }
        tell("\(tabMost) tabs is the limit. Close one first.")
    }

    /// Safari and Arc tabs have no number, so their count is followed, and a new tab is found by where it was added.
    /// Arc's private windows are skipped; Safari does not say which of its windows are private.
    private func checkByCount(_ id: String) {
        guard byCount[id] == nil || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id else { return }
        let normal = id == Places.arc ? "set p to false\ntry\nset p to incognito of w\nend try\nif p is not true then" : "if true then"
        let list = """
            set out to {}
            tell application id "\(id)"
            repeat with w in windows
            try
            set wid to (id of w as text)
            \(normal)
            repeat with t in tabs of w
            set u to URL of t
            if u is missing value then set u to ""
            set end of out to wid & (ASCII character 9) & (u as text)
            end repeat
            end if
            end try
            end repeat
            end tell
            return out
            """
        guard let reply = run("count " + id, list) else { return }
        var lists: [String: [String]] = [:]
        for line in Self.strings(reply) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { lists[parts[0], default: []].append(parts[1]) }
        }
        let n = lists.values.reduce(0) { $0 + $1.count }
        var limit = byCount[id] ?? CountLimit(most: tabMost)
        limit.most = tabMost
        let grew = limit.opened(n)
        byCount[id] = limit
        let before = lastLists[id] ?? [:]
        lastLists[id] = lists
        guard grew else { return }
        let added = lists.lazy.compactMap { w in insertedIndex(old: before[w.key] ?? [], new: w.value).map { (window: w.key, index: $0) } }.first
        if closesTabs, let added, closeTab(id, window: added.window, number: added.index + 1) {
            lastLists[id]?[added.window]?.remove(at: added.index)
            tell("\(tabMost) tabs is the limit. Close one first.")
        } else {
            tell(overLimitText(n))
        }
    }

    private func closeTab(_ id: String, window: String, number: Int) -> Bool {
        var error: NSDictionary?
        NSAppleScript(source: """
            tell application id "\(id)"
            repeat with w in windows
            if (id of w as text) is "\(window.replacingOccurrences(of: "\"", with: ""))" then
            close tab \(number) of w
            return
            end if
            end repeat
            end tell
            """)?.executeAndReturnError(&error)
        return error == nil
    }

    private func checkFirefox() {
        guard locked, tabMost > 0, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == FirefoxTabs.id else { return }
        guard FirefoxTabs.allowed else {        // starts working by itself once allowed; never asks by itself
            if !foxAsked { foxAsked = true; tell("Allow Accessibility (Settings, Memory) to limit Firefox tabs.") }
            return
        }
        guard let ids = fox.list(strayed: { tell("That window is locked. You're on: \(model.core.task)") }) else { return }
        foxTabs.most = tabMost
        let over = closesTabs ? foxTabs.extra(in: ids) : foxTabs.unwarned(in: ids)
        guard let last = over.last else { return }
        if closesTabs { fox.close(last); tell("\(tabMost) tabs is the limit. Close one first.") }     // one at a time, the next check takes the rest
        else { tell(overLimitText(ids.count)) }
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
