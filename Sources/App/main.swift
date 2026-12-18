import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: Model!
    private var panel: PillPanel!
    private var status: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private let menu = NSMenu()
    private let listener = Listener(), wakePhrase = WakePhrase()
    private var pressTurn = 0, pressed = false, talking = false
    private var optionDown = false, optionTurn = 0, keysAtPress: UInt32 = 0
    private var lastWord = Date(), handsFree = false
    private var lastFront: NSRunningApplication?
    private var focus: FocusGuard!
    private var companion: Companion!
    private var card: CardPanel?
    private var laterBefore = 0, sayTurn = 0, askTurn = 0
    private let testSuite = ProcessInfo.processInfo.environment["ONETASK_SUITE"]
    /// This install's secret. A onetask:// link that carries it (t=...) is trusted; any other could come from a web page.
    private lazy var token = ensureToken(in: Model.dataDir)
    private static let shareKey = "shareDetailsWithAssistants"

    func applicationDidFinishLaunching(_ n: Notification) {
        let defaults = testSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        model = Model(defaults: defaults)
        _ = token
        // What was said is kept only when asked for (defaults key debugVoiceLog). An older log goes.
        if !defaults.bool(forKey: "debugVoiceLog") { try? FileManager.default.removeItem(at: Model.dataDir.appendingPathComponent("heard.txt")) }
        panel = PillPanel(model: model)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        status.button?.target = self
        status.button?.action = #selector(iconClicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.onRightClick = { [weak self] e in
            guard let self, let v = self.panel.contentView else { return }
            NSMenu.popUpContextMenu(self.menu, with: e, for: v)
        }

        model.onLayout = { [weak self] in self?.refresh() }
        model.onTick = { [weak self] in self?.updateStatus() }
        installEditMenu()
        registerHotKey()
        listener.prepare()
        watchOptionKey()
        if testSuite == nil { wakePhrase.watch { [weak self] in MainActor.assumeIsolated { self?.listenHandsFree() } } }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.keepOnScreen() }
        }
        lastFront = NSWorkspace.shared.frontmostApplication
        focus = FocusGuard(model: model) { [weak self] message in
            guard let self, !self.talking, !self.model.setup else { return }
            self.say(message, icon: "lock.fill")
        }
        model.onChange = { [weak self] in self?.timerChanged() }
        companion = Companion(model: model) { [weak self] message, icon in
            guard let self, !self.talking, !self.model.setup else { return }
            self.say(message, icon: icon)
        }
        companion.locked = { [weak self] in self?.focus.locked ?? false }
        companion.showLater = { [weak self] notes, task in self?.showLater(notes, task: task) }
        companion.showRecap = { [weak self] r in self?.showRecap(r) }
        companion.showWeekly = { [weak self] w in self?.showWeekly(w) }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.offerTomorrow() }
            }
        }
        laterBefore = model.later.count
        // Ask once, up front, rather than in the middle of the first locked task.
        if testSuite == nil, focus.enabled, !FirefoxTabs.allowed, !defaults.bool(forKey: "askedAccessibility"),
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: FirefoxTabs.id) != nil {
            defaults.set(true, forKey: "askedAccessibility")
            FirefoxTabs.ask()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app, app != .current { self?.lastFront = app; self?.focus.activated(app); self?.companion.activated(app) } }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.focus.unhidden(app) } }
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.refreshToday(); self?.offerTomorrow() }
        }

        if testSuite == nil, !defaults.bool(forKey: "launchedBefore") {
            defaults.set(true, forKey: "launchedBefore")
            try? SMAppService.mainApp.register()
        } else if testSuite == nil, !defaults.bool(forKey: "loginOff"), SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()       // the app was renamed or moved: keep opening at login
        }
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--start"), args.count > i + 2, let s = Double(args[i + 2]) {
            model.start(task: args[i + 1], minutes: max(1, Int(s / 60)), seconds: s)
        }
        refresh(); updateStatus(); writeState()
        if let i = args.firstIndex(of: "--say") { args[(i + 1)...].enumerated().forEach { n, t in   // for manual testing
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 1.5) { self.hear(t) } } }
        if let i = args.firstIndex(of: "--hear-file"), args.count > i + 1 {       // for testing without a microphone
            listener.onText = { [weak self] in self?.model.talk = $0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in     // once the recogniser is ready
                handsFree = args.contains("--hands-free")
                talking = true; model.talkLive = true; model.talk = "Listening…"
                do { try listener.start(file: URL(fileURLWithPath: args[i + 1])); stopTalking() } catch { print("failed:", error) }
            }
        }
        if args.contains("--places") {      // for testing: counts only, never contents
            let snap = Places.capture(apps: [Places.firefox, Places.chrome], front: Places.firefox)
            print("accessibility:", AXIsProcessTrusted(), "firefox tabs (front window):", Places.firefoxTabs(allWindows: false).count,
                  "all:", Places.firefoxTabs(allWindows: true).count, "snapshot tabs:", snap.tabs.count, "files:", snap.files.count, "last:", snap.last != nil)
            exit(0)
        }
        if args.contains("--mic-status") { print("microphone:", AVCaptureDevice.authorizationStatus(for: .audio).rawValue); exit(0) }   // 3 = allowed
        if let i = args.firstIndex(of: "--draft"), args.count > i + 1 { model.draft = args[i + 1] }
        if args.contains("--setup") { panel.open() }
        if args.contains("--recap") { showRecap(companion.todayRecap()) }
        if args.contains("--later") { showLater(model.later, task: model.core.task) }
        if args.contains("--weekly") { showWeekly(companion.insightsNow()) }
        if args.contains("--insights") { showInsights() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.offerTomorrow() }
    }

    func applicationWillTerminate(_ n: Notification) { companion?.willQuit() }

    // MARK: Memory cards

    private func showCard<V: View>(_ view: V) {
        card?.close()
        let c = CardPanel(view, near: panel.frame)
        card = c
        c.show()
    }

    private func showLater(_ notes: [String], task: String) {
        guard !notes.isEmpty else { return }
        showCard(LaterCard(notes: notes, task: task, start: { [weak self] n in
            guard let self else { return }
            self.card?.close()
            if self.model.core.phase == .idle { self.model.draft = n; self.panel.open() } else { self.model.start(task: n, minutes: self.model.lastMinutes) }
        }, remove: { [weak self] n in
            guard let self else { return }
            var all = self.model.later
            if let i = all.firstIndex(of: n) { all.remove(at: i); self.model.later = all }
            self.laterBefore = all.count
        }, close: { [weak self] in self?.card?.close() }))
    }

    private func showRecap(_ r: Recap) {
        let day = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        showCard(RecapCard(recap: r, day: day, tomorrow: { [weak self] t in
            self?.model.defaults.set(t, forKey: "tomorrowTask")
            self?.model.defaults.set(Self.today, forKey: "tomorrowSetOn")
        }, close: { [weak self] in self?.card?.close() }))
    }

    private var insightsWindow: InsightsWindow?

    private func showWeekly(_ w: Insights) {
        showCard(WeeklyCard(data: w, open: { [weak self] in self?.card?.close(); self?.showInsights() }, close: { [weak self] in self?.card?.close() }))
    }

    /// 1 to 9: the week from the memory, in one window.
    private func showInsights() {
        insightsWindow?.close()
        let w = InsightsWindow(companion.insightsNow()) { [weak self] task, minutes in
            guard let self else { return }
            self.insightsWindow?.close()
            if self.model.core.phase == .idle { self.model.start(task: task, minutes: minutes) } else { self.model.draft = task; self.panel.open() }
        }
        insightsWindow = w
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    /// The timer as it stands, for the MCP server and anything else on this Mac that wants to read it.
    /// It also says whether assistants may see tabs and files. Rewritten whole each time, atomically; nothing in it is only here.
    private func writeState() {
        let state = StateFile(timer: model.core, shareDetails: model.defaults.bool(forKey: Self.shareKey))
        try? encodeState(state)?.write(to: Model.dataDir.appendingPathComponent("state.json"), options: .atomic)
    }

    // MARK: Privacy

    /// Asks in the ring's bubble, with two buttons. No answer in 20 seconds means no.
    private func ask(_ text: String, yes: String, no: String, _ run: @escaping () -> Void) {
        askTurn += 1
        let mine = askTurn
        model.ask = Ask(text: text, yes: yes, no: no) { [weak self] ok in
            guard let self, self.askTurn == mine else { return }
            self.model.ask = nil
            if ok { run() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if let self, self.askTurn == mine, self.model.ask != nil { self.model.ask = nil }
        }
    }

    private func short(_ s: String) -> String { s.count > 60 ? String(s.prefix(59)) + "…" : s }

    /// A link without the token wants to replace the task, start one or park a note: ask first.
    private func confirmLink(_ c: Command) {
        switch c {
        case .start(let task, _):
            let on = model.core.phase != .idle && !model.isRest
            ask(on ? "Switch to \(short(task))?" : "Start \(short(task))?", yes: on ? "Switch" : "Start", no: on ? "Keep" : "No") { [weak self] in self?.carryOut(c) }
        case .later(let note):
            ask("Save for later: \(short(note))?", yes: "Save", no: "Skip") { [weak self] in self?.carryOut(c) }
        default: carryOut(c)
        }
    }

    private func confirmAlert(_ title: String, _ info: String, button: String) -> Bool {
        let a = NSAlert()
        a.messageText = title; a.informativeText = info; a.alertStyle = .warning
        a.addButton(withTitle: button).hasDestructiveAction = true
        a.addButton(withTitle: "Cancel")
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn
    }

    private func forget(_ task: String) {
        guard confirmAlert("Forget “\(task)”?", "Every session of this task goes, with where it was left and its estimates: from the memory, its backup, Start Again and the history log. This cannot be undone.", button: "Forget") else { return }
        companion.forget(task)
        model.forget(task: task)
        if let t = model.defaults.string(forKey: "tomorrowTask"), sameTaskName(t, task) { model.defaults.removeObject(forKey: "tomorrowTask") }
    }

    private func clearAllMemory() {
        guard confirmAlert("Clear all memory?", "Every remembered session goes, with where tasks were left, the Later list, Start Again, the history log and the backups. A running timer is not touched. This cannot be undone.", button: "Clear All") else { return }
        companion.clearAll()
        model.clearKept()
        model.defaults.removeObject(forKey: "tomorrowTask")
        laterBefore = 0
        card?.close()
    }

    /// The never record list, comma separated. Simple on purpose for now.
    private func editNeverRecord() {
        let a = NSAlert()
        a.messageText = "Never Record"
        a.informativeText = "Sites and apps that are never stored from now on, separated by commas. A site also covers its subdomains. For example: bank.com, Messages, 1Password"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = (model.defaults.stringArray(forKey: "neverRecord") ?? []).joined(separator: ", ")
        field.placeholderString = "bank.com, Messages"
        a.accessoryView = field
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        model.defaults.set(neverList(field.stringValue), forKey: "neverRecord")
    }

    private static var today: String { DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none) }

    /// The morning after a recap: the task picked to start with is waiting in the entry box.
    private func offerTomorrow() {
        let d = model.defaults
        guard let t = d.string(forKey: "tomorrowTask"), let on = d.string(forKey: "tomorrowSetOn"), on != Self.today else { return }
        d.removeObject(forKey: "tomorrowTask"); d.removeObject(forKey: "tomorrowSetOn")
        guard model.core.phase == .idle else { return }
        model.draft = t
        say("Start with: \(t). It's waiting in the box.", icon: "sunrise")
    }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { panel.open(under: ringHidden ? underIcon : nil); return false }

    // MARK: Commands from Siri and Shortcuts, e.g. onetask://start?task=Write%20report%20for%2020%20minutes

    func application(_ a: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "onetask" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let text = items.first { $0.name == "task" }?.value ?? ""
            let minutes = items.first { $0.name == "minutes" }?.value.flatMap(Int.init).map { min(max($0, 1), 600) }
            let phase = model.core.phase
            // Any web page or app can open a link. Only one carrying this install's token (the MCP server sends it) acts freely.
            // The rest keep what the Siri shortcuts need, and ask before replacing a task, cancelling one or parking a note.
            let host = url.host ?? "", trusted = tokenMatches(items.first { $0.name == "t" }?.value, token)
            switch linkGate(host, trusted: trusted) {
            case .act: break
            case .ignore: continue
            case .confirm:
                switch host {
                case "begin": if !text.isEmpty { confirmLink(.start(task: String(text.prefix(200)), minutes: minutes)) }
                case "later": if !text.isEmpty { confirmLink(.later(String(text.prefix(300)))) }
                case "cancel":
                    if phase != .idle {
                        ask("Stop \(short(model.core.task)) without finishing?", yes: "Stop", no: "Keep") { [weak self] in
                            if let m = self?.model, m.core.phase != .idle { m.cancel() }
                        }
                    }
                default: break
                }
                continue
            }
            switch host {
            // Exact commands, used by the MCP server: no sentence to interpret.
            case "begin": if !text.isEmpty { model.start(task: String(text.prefix(200)), minutes: minutes ?? model.lastMinutes); model.peek() }
            case "add": if phase != .idle { model.extend(minutes: minutes ?? 5) }
            case "less": if phase == .running || phase == .paused { model.shorten(minutes: minutes ?? 5) }
            case "later": if !text.isEmpty { carryOut(.later(String(text.prefix(300)))) }
            case "cancel": if phase != .idle { model.cancel() }
            case "recap": showRecap(companion.todayRecap())
            case "insights": showInsights(); return
            case "listen": listenHandsFree()
            case "start", "say": hear(String(text.prefix(200)), asked: true, untrusted: !trusted)
            case "done": if phase != .idle { model.done() }
            case "pause": if phase == .running { model.togglePause() }
            case "resume": if phase == .paused { model.togglePause() }
            case "more": if phase != .idle { model.extend() }
            case "break": if phase != .idle, !model.isRest { model.startBreak() }
            default: break
            }
        }
        returnFocus()
    }

    /// Acts on a spoken sentence. Clear commands are handled at once; a new task goes through Apple's
    /// on-device model first when that is switched on, with the built-in rules as the fallback.
    /// `asked` means it answers "What's the task?", so a name with a length is enough to switch.
    /// `untrusted` means it came in a link without the token: replacing a task or parking a note is asked about first.
    private func hear(_ text: String, handsFree: Bool = false, asked: Bool = false, untrusted: Bool = false) {
        let rules = interpret(text, active: model.core.phase != .idle)
        // Hands free, the microphone may catch people talking nearby. Without a length, do not start or replace anything,
        // and do not keep what was said.
        if handsFree, case .start(let task, nil) = rules, !startsPlainly(text) {
            if model.core.phase == .idle, task.split(separator: " ").count <= 8 { model.draft = task; panel.open() }
            else { say("No time heard, so nothing changed.") }
            return
        }
        // Only a clear request may replace the task in progress. Anything else is more likely misheard.
        if model.core.phase != .idle, case .start(let task, let minutes) = rules,
           talksAboutTime(text) || !asksToStart(text) && (minutes == nil || !asked && model.core.phase != .finished) {
            noteHeard(text, nil)
            say(talksAboutTime(text) ? "Didn't get that change. Nothing changed." : "Say “start \(task)” to switch.")
            return
        }
        guard case .start = rules else { noteHeard(text, rules); carryOut(rules, untrusted: untrusted); return }
        Task {
            let c = await SmartInterpreter.refine(text, rules: rules, active: model.core.phase != .idle)
            noteHeard(text, c)
            carryOut(c, untrusted: untrusted)
        }
    }

    /// For tracing misreads, and only when the defaults key debugVoiceLog is on: the last 50 spoken sentences and
    /// what was made of them, on this Mac only. Otherwise nothing that was said is written anywhere.
    private func noteHeard(_ text: String, _ c: Command?) {
        guard model.defaults.bool(forKey: "debugVoiceLog") else { return }
        let url = Model.dataDir.appendingPathComponent("heard.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n").suffix(49) ?? []
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \"\(text.replacingOccurrences(of: "\n", with: " "))\"  ->  \(c.map { "\($0)" } ?? "not understood, nothing changed")"
        try? (old.map(String.init) + [line]).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func carryOut(_ c: Command, untrusted: Bool = false) {
        if untrusted, needsConfirm(c, active: model.core.phase != .idle && !model.isRest) { confirmLink(c); return }
        defer { if model.core.phase != .idle { model.peek() } }
        let phase = model.core.phase
        switch c {
        case .start(let task, let minutes): model.start(task: task, minutes: minutes ?? model.lastMinutes)
        case .needsName(let minutes):
            guard phase == .idle else { panel.open(under: underIcon); return }
            model.customMinutes = minutes.map(String.init) ?? ""
            panel.open(under: underIcon)
        case .pause: if phase == .running { model.togglePause() } else if phase == .finished { model.done() }   // "stop" also ends the alarm
        case .resume: if phase == .paused { model.togglePause() }
        case .done: if phase != .idle { model.done() }
        case .more(let m): if phase != .idle { model.extend(minutes: m) }
        case .less(let m): if phase == .running || phase == .paused { model.shorten(minutes: m) }
        case .setLeft(let m): if phase != .idle { model.setLeft(minutes: m) }
        case .setTotal(let m): if phase != .idle { model.setTotal(minutes: m) }
        case .rest(let m): if !model.isRest || phase == .idle { model.startBreak(minutes: m) }
        case .later(let note): model.later.append(note); companion.parked(note); say("Saved for later: \(note)"); return
        case .whereWasI: companion.whereWasI(); return
        case .recap: showRecap(companion.todayRecap()); return
        case .week: showInsights(); return
        case .nothing: break
        }
        switch c {      // show what the change came to
        case .more, .less, .setLeft, .setTotal: if phase != .idle { say("\(model.core.task): \(model.timeText) left") }
        default: break
        }
    }

    /// Opening a link brings this app forward, usually just after the link is handled. Nothing here needs
    /// the app to be active (the panel takes keys without it), so give focus back to whoever had it.
    private func returnFocus(tries: Int = 12) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if NSApp.isActive, !self.model.setup, let front = self.lastFront, !front.isTerminated {
                NSApp.yieldActivation(to: front)
                front.activate(from: .current)
            }
            self.returnFocus(tries: tries - 1)
        }
    }

    private func timerChanged() {
        writeState()
        focus.update(front: NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 } ?? lastFront)
        guard model.core.phase == .idle || model.isRest else { return }
        laterBefore = model.later.count
    }

    // MARK: Ring and menu bar

    private var ringHidden: Bool {
        get { model.defaults.bool(forKey: "pillHidden") }
        set { model.defaults.set(newValue, forKey: "pillHidden"); refresh() }
    }

    /// A hidden ring still appears for the entry box, the dial and the alarm.
    private func refresh() {
        panel.layoutPill()
        if !ringHidden || model.talk != nil || model.ask != nil || model.setup || model.pinned || model.dialShown || model.core.phase == .finished { panel.orderFrontRegardless() }
        else { panel.orderOut(nil) }
    }

    private var underIcon: NSPoint? {
        guard let b = status.button, let w = b.window else { return nil }
        let r = w.convertToScreen(b.convert(b.bounds, to: nil))
        return NSPoint(x: r.midX, y: r.minY)
    }

    private func close() { model.setup = false; model.pinned = false }

    @objc private func iconClicked() {
        if let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else if model.setup || model.pinned { close() }
        else if Date().timeIntervalSince(panel.closedAt) > 0.4 {     // else this same click just closed it
            if model.core.phase == .finished { refresh() } else { panel.open(under: underIcon) }
        }
    }

    // MARK: Tap the shortcut to type, hold it to talk

    private func keyDown() {
        guard !pressed else { return }
        pressed = true
        pressTurn += 1
        let turn = pressTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.pressed, self.pressTurn == turn else { return }
            self.startTalking()
        }
        // Never leave the microphone open if the release is missed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in if self?.pressTurn == turn { self?.keyUp() } }
    }

    private func keyUp() {
        guard pressed else { return }
        pressed = false
        if talking { stopTalking() } else if model.talk == nil { hotKeyPressed() }
    }

    // MARK: Hold the right Option key on its own to talk

    private static let rightOption: UInt = 0x40        // device bit inside modifierFlags
    private static var keysTyped: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }

    /// Watching modifier keys needs no permission, unlike watching ordinary typing.
    private func watchOptionKey() {
        guard testSuite == nil else { return }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in MainActor.assumeIsolated { self?.flagsChanged(e) } }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in MainActor.assumeIsolated { self?.flagsChanged(e) }; return e }
    }

    private func flagsChanged(_ e: NSEvent) {
        let held = e.modifierFlags.intersection([.option, .command, .control, .shift, .function])
        let alone = held == .option && e.modifierFlags.rawValue & Self.rightOption != 0
        guard alone != optionDown else { return }
        optionDown = alone
        optionTurn += 1
        guard alone else { if talking, !pressed { stopTalking() }; return }
        let turn = optionTurn
        keysAtPress = Self.keysTyped
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            // Option plus a letter types a special character. That is not a request to talk.
            guard let self, self.optionTurn == turn, !self.talking, Self.keysTyped == self.keysAtPress else { return }
            self.pressTurn += 1
            self.startTalking()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            if let self, self.optionTurn == turn, self.talking { self.stopTalking() }
        }
    }

    /// Started by a wake phrase or shortcut, so there is no key to let go of: ends after a short silence.
    private func listenHandsFree() {
        guard !talking else { return }
        pressTurn += 1
        startTalking()
        guard talking else { return }
        handsFree = true
        NSSound(named: "Tink")?.play()
        let turn = pressTurn, began = Date()
        lastWord = began
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.talking, self.pressTurn == turn, self.model.talkLive else { t.invalidate(); return }
                let quiet = Date().timeIntervalSince(self.lastWord), spoke = self.lastWord != began
                if quiet > (spoke ? pauseAllowed(after: self.model.talk ?? "", active: self.model.core.phase != .idle) : 7) || Date().timeIntervalSince(began) > 30 { t.invalidate(); self.stopTalking() }
            }
        }
    }

    private func startTalking() {
        model.setup = false; model.pinned = false
        if let p = listener.permissionProblem() { explain(p); return }
        listener.onText = { [weak self] t in if self?.talking == true { self?.model.talk = t; self?.lastWord = Date() } }
        do {
            try listener.start(hints: ["increase", "decrease", "increase time by", "decrease time by", "later", "pause", "resume", "minutes"] + model.recents.compactMap { $0.split(separator: "\t", maxSplits: 1).last.map(String.init) })
            talking = true
            model.talkIcon = "mic.fill"
            model.talkLive = true
            model.talk = "Listening…"
        } catch { explain(error as? Listener.Problem ?? .unavailable("Speech recognition didn't start")) }
    }

    private func stopTalking() {
        guard talking, model.talkLive else { return }      // already wrapping up
        model.talkLive = false
        listener.stop { [weak self] text in
            guard let self else { return }
            self.talking = false
            let handsFree = self.handsFree
            self.handsFree = false
            guard !text.isEmpty else { self.say(handsFree ? "Didn't hear anything." : "Didn't catch that. Hold and try again."); return }
            self.model.talk = text
            let turn = self.pressTurn
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {       // long enough to read what was heard
                if self.pressTurn == turn { self.model.talk = nil }
                self.hear(text, handsFree: handsFree)
            }
        }
    }

    private func explain(_ p: Listener.Problem) {
        switch p {
        case .asking: say("Click Allow, then hold again.")
        case .denied:
            say("Not A Goldfish needs the microphone. Turn it on in Settings.")
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        case .unavailable(let why): say(why)
        }
    }

    private func say(_ message: String, icon: String = "mic.fill") {
        model.talkLive = false
        model.talkIcon = icon
        model.talk = message
        let turn = pressTurn
        sayTurn += 1
        let mine = sayTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if let self, self.sayTurn == mine, self.pressTurn == turn || !self.talking, self.model.talk == message { self.model.talk = nil }
        }
    }

    private func hotKeyPressed() {
        if model.setup { model.setup = false }
        else if model.core.phase == .idle { panel.open(under: ringHidden ? underIcon : nil) }
        else if model.core.phase != .finished { ringHidden.toggle() }
    }

    private func updateStatus() {
        guard let b = status.button else { return }
        let phase = model.core.phase
        b.image = phase == .finished ? NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "Time's up")
            : phase == .paused ? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "Paused")
            : Self.miniRing(phase == .idle ? 0 : model.fractionLeft)
        b.imagePosition = .imageLeading
        b.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let name = model.core.task.count > 22 ? model.core.task.prefix(21) + "…" : model.core.task[...]
        b.title = phase == .idle ? "" : " \(name)  \(phase == .finished ? "+" : "")\(model.timeText)"
    }

    private static func miniRing(_ left: Double) -> NSImage {
        let img = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            func arc(_ f: Double, _ alpha: CGFloat) {
                let p = NSBezierPath()
                p.appendArc(withCenter: NSPoint(x: 7, y: 7), radius: 5.5, startAngle: 90, endAngle: 90 - 359.99 * f, clockwise: true)
                p.lineWidth = 2; NSColor.black.withAlphaComponent(alpha).setStroke(); p.stroke()
            }
            arc(1, left > 0 ? 0.3 : 0.85)
            if left > 0 { arc(left, 1) }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Not A Goldfish"
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let m = model!
        if m.core.phase == .idle {
            item(menu, "New Task…") { [weak self] in self.map { $0.panel.open(under: $0.underIcon) } }
        } else {
            let head = NSMenuItem(title: "\(m.core.task): \(m.core.phase == .finished ? "time's up" : m.timeText + " left")", action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            if m.core.phase != .finished { item(menu, m.core.phase == .paused ? "Resume" : "Pause") { m.togglePause() } }
            item(menu, "Add 5 Minutes") { m.extend() }
            if let less = m.shortenMinutes { item(menu, "Remove \(less) Minute\(less == 1 ? "" : "s")") { m.shorten() } }
            item(menu, m.isRest ? "End Break" : "Done") { m.done() }
            if !m.isRest { item(menu, "Take a \(m.suggestedBreak) Minute Break") { m.startBreak() } }
            item(menu, "Cancel Timer") { m.cancel() }
        }
        if !m.recents.isEmpty {
            let sub = NSMenu()
            for r in m.recents {
                let parts = r.split(separator: "\t", maxSplits: 1).map(String.init)
                guard parts.count == 2, let min = Int(parts[0]) else { continue }
                item(sub, "\(parts[1])  (\(min) min)") { m.start(task: parts[1], minutes: min) }
            }
            submenu(menu, "Start Again", sub)
        }
        let places = companion.placesToGoBack
        if !places.isEmpty {
            let sub = NSMenu()
            for s in places {
                let detail = s.snapshot?.last.map { $0.count > 40 ? String($0.prefix(39)) + "…" : $0 } ?? "\(s.snapshot?.tabs.count ?? 0) tabs"
                item(sub, "\(s.task)  ·  \(detail)") { m.start(task: s.task, minutes: max(1, s.planned)) }
            }
            submenu(menu, "Where Was I?", sub)
        }
        item(menu, "Today’s Recap…") { [weak self] in self.map { $0.showRecap($0.companion.todayRecap()) } }
        item(menu, "Insights…") { [weak self] in self?.showInsights() }
        let later = m.later
        if !later.isEmpty {
            let sub = NSMenu()
            for (n, note) in later.enumerated() {
                item(sub, note) { [weak self] in        // picking one makes it the next task, or just ticks it off during a task
                    var all = m.later; if all.indices.contains(n), all[n] == note { all.remove(at: n); m.later = all }
                    self?.laterBefore = all.count
                    if m.core.phase == .idle, let self { m.draft = note; self.panel.open(under: self.underIcon) }
                }
            }
            sub.addItem(.separator())
            item(sub, "Clear All") { [weak self] in m.later = []; self?.laterBefore = 0 }
            submenu(menu, "Later (\(later.count))", sub)
        }
        menu.addItem(.separator())
        item(menu, "Focus Mode", on: focus.enabled) { [weak self] in self?.focus.enabled.toggle() }
        if focus.locked {
            let sub = NSMenu()
            for app in focus.choices {
                let isOn = focus.allowed.contains(app.bundleIdentifier ?? "")
                item(sub, app.localizedName ?? "App", on: isOn) { [weak self] in self?.focus.toggle(app) }
                if !isOn, focus.allowed.count >= FocusGuard.mostApps { sub.items.last?.action = nil }     // untick one first
            }
            submenu(menu, "Apps for This Task", sub)
        }
        let mem = NSMenu()
        item(mem, "Reopen Tabs and Files", on: m.defaults.object(forKey: "reopen") as? Bool ?? true) {
            m.defaults.set(!(m.defaults.object(forKey: "reopen") as? Bool ?? true), forKey: "reopen")
        }
        item(mem, "Drift Check", on: companion.driftCheck) { [weak self] in self?.companion.driftCheck.toggle() }
        item(mem, "Evening Recap at 6 PM (Week on Sundays)", on: companion.recapHour != nil) { [weak self] in
            guard let c = self?.companion else { return }
            c.recapHour = c.recapHour == nil ? 18 : nil
        }
        // Off: the MCP server gives assistants app names and counts only, never URLs, page titles or file paths.
        item(mem, "Share tabs and files with assistants", on: m.defaults.bool(forKey: Self.shareKey)) { [weak self] in
            m.defaults.set(!m.defaults.bool(forKey: Self.shareKey), forKey: Self.shareKey)
            self?.writeState()
        }
        mem.addItem(.separator())
        item(mem, "Never Record…") { [weak self] in self?.editNeverRecord() }
        let names = companion.recentTasks
        if !names.isEmpty {
            let sub = NSMenu()
            for name in names { item(sub, name) { [weak self] in self?.forget(name) } }
            submenu(mem, "Forget a Task", sub)
        }
        item(mem, "Clear All Memory…") { [weak self] in self?.clearAllMemory() }
        submenu(menu, "Memory", mem)
        item(menu, ringHidden ? "Show Floating Ring" : "Hide Floating Ring") { [weak self] in self?.ringHidden.toggle() }
        let sounds = NSMenu()
        for s in Model.sounds + ["None"] { item(sounds, s, on: s == m.soundName) { m.soundName = s } }
        submenu(menu, "Alarm Sound", sounds)
        item(menu, "Open at Login", on: SMAppService.mainApp.status == .enabled) {
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); m.defaults.set(true, forKey: "loginOff") }
                else { try SMAppService.mainApp.register(); m.defaults.set(false, forKey: "loginOff") }
            } catch { SMAppService.openSystemSettingsLoginItems() }
        }
        if FileManager.default.fileExists(atPath: Model.historyURL.path) {
            item(menu, "Open History") { NSWorkspace.shared.open(Model.historyURL) }
        }
        menu.addItem(.separator())
        let tip = NSMenuItem(title: "Hold right ⌥ to talk, ⌃⌥T to type", action: nil, keyEquivalent: ""); tip.isEnabled = false
        menu.addItem(tip)
        item(menu, "Quit Not A Goldfish") { NSApp.terminate(nil) }
    }

    private func item(_ menu: NSMenu, _ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        let i = NSMenuItem(title: title, action: #selector(runItem(_:)), keyEquivalent: "")
        i.target = self; i.representedObject = run; i.state = on ? .on : .off
        menu.addItem(i)
    }
    private func submenu(_ menu: NSMenu, _ title: String, _ sub: NSMenu) {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = sub; menu.addItem(i)
    }
    @objc private func runItem(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }

    // MARK: Plumbing

    /// Menu bar apps have no Edit menu, and without one copy and paste do nothing in text fields.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu(), holder = NSMenuItem()
        main.addItem(NSMenuItem()); holder.submenu = edit; main.addItem(holder)
        NSApp.mainMenu = main
    }

    /// Carbon hot keys need no Accessibility permission.
    private func registerHotKey() {
        guard testSuite == nil else { return }
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let app = Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue()
            MainActor.assumeIsolated { down ? app.keyDown() : app.keyUp() }
            return noErr
        }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        let err = RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4F545348, id: 1),
                                      GetApplicationEventTarget(), 0, &hotKey)
        if err != noErr { NSLog("OneTask: could not register hot key (%d)", err) }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
