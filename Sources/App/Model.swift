import AppKit
import SwiftUI

/// A yes or no question shown in the ring's bubble, e.g. "Switch to Call the bank?" with Switch and Keep.
struct Ask {
    let text: String, yes: String, no: String
    let answer: (Bool) -> Void
}

@MainActor
final class Model: ObservableObject {
    static let presets: [(min: Int, hint: String)] = [
        (5, "Just get started"), (15, "Quick task"), (20, "Short focus"),
        (25, "Focus block"), (50, "Deep work"), (90, "Full deep session"),
    ]
    static let sounds = ["Glass", "Hero", "Ping", "Submarine", "Blow", "Funk", "Sosumi"]

    @Published private(set) var core = TimerCore()
    @Published private(set) var now = Date()
    @Published var setup = false { didSet { if setup != oldValue { onLayout?() } } }
    @Published var talk: String? { didSet { if (talk == nil) != (oldValue == nil) { onLayout?() } } }   // text of the listening bubble
    @Published var ask: Ask? { didSet { if (ask == nil) != (oldValue == nil) { onLayout?() } } }      // a question in the bubble
    /// The rename bubble at the ring: the name being typed, nil when it is closed.
    @Published var renaming: String? { didSet { if (renaming == nil) != (oldValue == nil) { onLayout?() } } }
    /// Opens the rename bubble for the task on now, and closes it: true to save, false to cancel.
    var renameOpen: (() -> Void)?
    var renameDone: ((Bool) -> Void)?
    @Published var talkLive = false
    @Published var talkIcon = "mic.fill"
    /// What clicking the bubble does while it shows this text (an agent's bubble brings its terminal forward).
    var talkTap: (text: String, run: () -> Void)?
    /// Agents not part of the focus block that wait on you: the small dot on the ring.
    @Published var agentDot = 0
    /// "api, web waiting", under the time on the dial.
    @Published var agentLine: String?
    var onChange: (() -> Void)?
    @Published var hover = false { didSet { if hover != oldValue { syncDial() } } }
    @Published var pinned = false { didSet { if pinned != oldValue { syncDial() } } }   // opened from the menu bar
    @Published private(set) var dialShown = false    // window is dial sized
    @Published private(set) var dialOpen = false     // dial has grown; animated
    @Published var dotOffset = CGSize.zero
    private var peeking = false { didSet { if peeking != oldValue { syncDial() } } }
    private var peekTurn = 0
    private var wantsDial = false, dialTurn = 0
    @Published var draft = ""
    @Published var customMinutes = ""
    @Published var nudgeName = 0
    @Published private(set) var lastMinutes: Int
    @Published private(set) var sessionsToday = 0
    /// Set during a break that followed a focus task: the task waiting behind it.
    @Published private(set) var breakFrom: BreakFrom? { didSet { defaults.set(breakFrom.flatMap { try? JSONEncoder().encode($0) }, forKey: "breakFrom") } }
    /// Focus time of the session that the timer does not hold: from before the break of a task carried on from time's up,
    /// so its history row covers both. After a break with time left the timer itself holds the time before.
    private var carried: TimeInterval = 0 { didSet { defaults.set(carried, forKey: "focusCarried") } }
    private var lockWanted = false
    /// Minutes the memory takes back off the session, when launch found a long finished break and took its task up again, paused.
    private(set) var reopenedAtLaunch: Int?

    var onLayout: (() -> Void)?      // panel size may have changed
    /// Memory hooks: a focus task began, ended (how, minutes spent), or was paused or resumed.
    var onFocusStart: ((String, Int) -> Void)?
    var onFocusEnd: ((Outcome, Int) -> Void)?
    /// The session the break closed carries on: minutes more planned, and minutes taken back because the timer holds them again.
    var onFocusReopen: ((Int, Int) -> Void)?
    /// Finished from its break: the session the break closed counts as done.
    var onWaitingDone: ((String) -> Void)?
    /// A break taken at time's up has ended: offer 10 more minutes on its task.
    var onCarryOnOffer: ((BreakFrom) -> Void)?
    var onPauseChange: ((Bool) -> Void)?
    /// How long tasks like this one usually take, from memory.
    var usualFor: ((String) -> Usual?)?
    /// Shown under the presets while typing: (text, minutes to use).
    var hint: (text: String, minutes: Int)? {
        let entry = parseEntry(draft)
        guard entry.task.count >= 3, let u = usualFor?(entry.task) else { return nil }
        let chosen = entry.minutes ?? Int(customMinutes) ?? lastMinutes
        return estimateNote(chosen: chosen, usual: u).map { _ in ("Usually takes you \(u.minutes) min", u.minutes) }
    }
    /// Past task names, best first, from memory.
    var rankedNames: (() -> [String])?
    /// A past name to finish what is being typed, so names converge and estimates and "where was I" match.
    var completion: TaskCompletion? { setup ? completeTask(draft, from: rankedNames?() ?? []) : nil }
    func acceptCompletion() { if let c = completion { draft = c.name } }
    var onTick: (() -> Void)?        // menu bar text may have changed

    let defaults: UserDefaults
    private var lastTask = ""
    private var ringStart: Date?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var playing: NSSound?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        lastMinutes = defaults.object(forKey: "lastMinutes") as? Int ?? 25
        refreshToday()
        if let data = defaults.data(forKey: "state"), let saved = try? JSONDecoder().decode(TimerCore.self, from: data) {
            core = saved
            if core.kind == .focus { lastTask = core.task }
            if core.kind == .rest, core.phase != .idle, let d = defaults.data(forKey: "breakFrom") { breakFrom = try? JSONDecoder().decode(BreakFrom.self, from: d) }
            if core.kind == .focus, core.phase != .idle { carried = defaults.double(forKey: "focusCarried") }
            // A timer that ended long before this launch is history, not an alarm. A task waiting behind a break is not:
            // it comes back paused, with the time it had left. (Observers do not run in init, so this saves by hand.)
            if core.phase != .paused, let end = core.endDate, Date().timeIntervalSince(end) > 600 {
                if let b = breakFrom, let r = resumeAfterBreak(b, now: Date()) {
                    core = r.core
                    core.pause(now: Date())
                    carried = r.carried
                    lastTask = b.task
                    if let row = b.row { _ = takeBack(row) }
                    reopenedAtLaunch = Int((b.focused / 60).rounded())
                    defaults.set(carried, forKey: "focusCarried")
                    persist()
                } else {
                    draft = breakFrom?.task ?? lastTask
                    core.reset()
                    carried = 0
                }
                breakFrom = nil
                defaults.removeObject(forKey: "breakFrom")
            } else if core.phase == .finished { ringStart = Date() }
        }
        lockWanted = focusWanted(core, now: Date())
        syncTimer()
        syncDial()
    }

    // MARK: Derived

    var timeText: String { clock(core.phase == .finished ? core.overtime(now: now).rounded(.down) : core.remaining(now: now)) }
    var fractionLeft: Double { core.fractionLeft(now: now) }
    var isRest: Bool { core.kind == .rest }
    var suggestedBreak: Int { breakMinutes(afterFocus: core.elapsed(now: now) + carried, sessionsToday: sessionsToday + 1) }
    var soundName: String {
        get { defaults.string(forKey: "sound") ?? "Glass" }
        set { defaults.set(newValue, forKey: "sound"); play() }
    }
    var recents: [String] { defaults.stringArray(forKey: "recents") ?? [] }   // "minutes\ttask"

    /// Grows the ring into the dial, or shrinks it back, resizing the window before growing and after shrinking.
    private func syncDial() {
        let want = core.phase == .finished || (core.phase != .idle && (pinned || hover || peeking))
        guard want != wantsDial else { onLayout?(); return }
        wantsDial = want
        dialTurn += 1
        let turn = dialTurn
        func after(_ s: Double, _ run: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in if self?.dialTurn == turn { run() } }
        }
        if want {
            // A short wait, so a pointer just passing over does not open it.
            after(hover && !pinned && !peeking && core.phase != .finished ? 0.12 : 0) { [self] in
                dialShown = true
                onLayout?()
                after(0.02) { withAnimation(.spring(duration: 0.32, bounce: 0.18)) { self.dialOpen = true } }
            }
        } else {
            withAnimation(.easeOut(duration: 0.16)) { dialOpen = false }
            after(0.2) { [self] in dialShown = false; onLayout?() }
        }
    }

    /// Shows the dial for a few seconds, so a misheard command is noticed straight away.
    func peek() {
        peeking = true
        peekTurn += 1
        let turn = peekTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.peekTurn == turn { self?.peeking = false } }
    }

    // MARK: Actions

    /// Starts from the entry row. A preset wins over "35m" typed in the name, which wins over the last length used.
    func submit(minutes: Int? = nil) {
        let entry = parseEntry(draft)
        guard !entry.task.isEmpty else { nudgeName += 1; return }
        let custom = Int(customMinutes).flatMap { (1...maxMinutes).contains($0) ? $0 : nil }
        start(task: entry.task, minutes: minutes ?? entry.minutes ?? custom ?? lastMinutes)
    }

    func start(task: String, minutes: Int, seconds: TimeInterval? = nil) {
        endFocus(.switched)
        logFocus()
        carried = 0
        lastTask = task
        lastMinutes = minutes
        defaults.set(minutes, forKey: "lastMinutes")
        var r = recents.filter { $0.split(separator: "\t", maxSplits: 1).last.map(String.init) != task }
        r.insert("\(minutes)\t\(task)", at: 0)
        defaults.set(Array(r.prefix(6)), forKey: "recents")
        draft = ""; customMinutes = ""
        change { $0.start(task: task, seconds: seconds ?? Double(minutes * 60), now: Date()) }
        onFocusStart?(task, minutes)
    }

    /// A break, like a pause: the focus task waits behind it with the time it had left.
    func startBreak(minutes: Int? = nil) {
        let now = Date(), m = minutes ?? suggestedBreak, c = core
        let from = c.phase != .idle && c.kind == .focus ? c.task : nil, spent = c.elapsed(now: now) + carried
        let left = c.phase == .finished ? 0 : c.remaining(now: now)
        endFocus(c.phase == .finished ? .done : .rested, now: now)
        let row = logFocus()
        carried = 0
        // Set first, so everything told of the change already sees the waiting task.
        breakFrom = from.map { BreakFrom(task: $0, at: now, spent: spent, row: row, left: left, total: c.total) }
        change { $0.start(task: "Break", seconds: Double(m * 60), kind: .rest, now: now) }
    }

    /// The task behind the break on now, if any.
    var waiting: BreakFrom? { isRest && core.phase != .idle ? breakFrom : nil }

    /// The task on now, as renaming means it: running, paused, at time's up, or waiting behind a break.
    var taskOn: String? { !isRest && core.phase != .idle ? core.task : waiting?.task }

    /// Ends the break and goes back to its task. With time left: the same session at once, exactly as it was.
    /// From time's up: 10 minutes more.
    func backToTask() {
        guard let b = waiting else { return }
        if !takeUp(b) { carryOn(b) }
    }

    /// The task a break with time left interrupted, running again with that time, Focus mode locked as it was.
    /// Its history row is taken back, so the session gets one row, with all its minutes, when it really ends.
    private func takeUp(_ b: BreakFrom) -> Bool {
        guard let r = resumeAfterBreak(b, now: Date()) else { return false }
        if let row = b.row { _ = takeBack(row) }
        carried = r.carried
        lastTask = b.task
        change { $0 = r.core }
        onFocusReopen?(0, Int((b.focused / 60).rounded()))
        return true
    }

    /// 10 more minutes on the task a break at its time's up followed, from the break or from the question after it.
    /// Within two minutes of the break starting it is the same session, so it is counted once, with its time added up.
    func carryOn(_ b: BreakFrom) {
        guard core.phase == .idle || waiting == b else { return }
        let same = Date().timeIntervalSince(b.at) < reopenWindow
        if same { carried = b.row.map { takeBack($0) ? b.spent : 0 } ?? b.spent }
        lastTask = b.task
        change { $0.start(task: b.task, seconds: 600, now: Date()) }
        if same { onFocusReopen?(10, 0) } else { onFocusStart?(b.task, 10) }
    }

    /// From a break: the task behind it is finished, as the break recorded it.
    func finishWaiting() {
        guard let b = waiting else { return }
        change { $0.reset() }
        onWaitingDone?(b.task)
    }

    func togglePause() {
        let pausing = core.phase == .running
        change { $0.phase == .paused ? $0.resume(now: Date()) : $0.pause(now: Date()) }
        if !isRest, core.phase != .idle { onPauseChange?(pausing) }
    }
    func extend(minutes: Int = 5) { change { $0.extend(Double(minutes * 60), now: Date()) } }
    func shorten(minutes: Int) { change { $0.shorten(by: Double(minutes * 60), now: Date()) } }
    /// Changes the length of the whole task. Time already spent counts, so 30 minutes with 1 gone, set to 15, leaves 14.
    /// When that much has already been spent, gives that long from now instead.
    func setTotal(minutes: Int) {
        let spent = core.total - core.remaining(now: Date()), left = Double(minutes * 60) - spent
        guard left >= 60 else { setLeft(minutes: minutes); return }
        let change = Double(minutes * 60) - core.total
        self.change { change > 0 ? $0.extend(change, now: Date()) : $0.shorten(by: -change, now: Date()) }
    }
    /// Changes the time left to exactly this much.
    func setLeft(minutes: Int) {
        let change = Double(minutes * 60) - core.remaining(now: Date())
        self.change { change > 0 ? $0.extend(change, now: Date()) : $0.shorten(by: -change, now: Date()) }
    }
    func shorten() { change { $0.shorten(now: Date()) } }
    /// Minutes the minus button would take off right now.
    var shortenMinutes: Int? { core.shortenStep(now: now).map { Int($0 / 60) } }
    /// Done with the task, or with the break. A break never throws its task away: with time left it goes back to it,
    /// and from time's up it ends and offers 10 minutes more.
    func done() {
        if let b = waiting {
            if takeUp(b) { return }
            change { $0.reset() }
            onCarryOnOffer?(b)
            return
        }
        endFocus(.done); logFocus(); change { $0.reset() }
    }
    func cancel() { endFocus(.stopped); draft = lastTask; change { $0.reset() } }

    /// Tells memory that the focus task in progress is over, and how.
    private func endFocus(_ how: Outcome, now: Date = Date()) {
        guard core.phase != .idle, core.kind == .focus else { return }
        // Moving on after the alarm counts as finished.
        onFocusEnd?(how == .switched && core.phase == .finished ? .done : how, Int((core.elapsed(now: now) / 60).rounded()))
    }
    func backToWork() { draft = lastTask; change { $0.reset() }; setup = true }

    private func change(_ body: (inout TimerCore) -> Void) {
        now = Date()
        body(&core)
        if core.kind != .rest || core.phase == .idle { breakFrom = nil }
        if core.phase == .idle { carried = 0 }
        lockWanted = focusWanted(core, now: now)
        playing?.stop()
        ringStart = nil
        setup = false
        if core.phase == .idle || core.phase == .finished { pinned = false }
        persist(); syncTimer()
        syncDial(); onTick?(); onChange?()
    }

    // MARK: Ticking

    private func syncTimer() {
        let live = core.phase == .running || core.phase == .finished
        if live, timer == nil {
            let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)     // keeps counting while a menu is open
            timer = t
            // Stops App Nap from delaying the alarm. The Mac can still sleep normally.
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Timer running")
        } else if !live, timer != nil {
            timer?.invalidate(); timer = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        }
    }

    private func tick() {
        let before = timeText
        let t = Date()
        if core.tick(now: t) {
            now = t; ringStart = t
            setup = false
            persist(); syncDial(); onTick?(); onChange?()
        }
        // Ten minutes of time's up with no answer: Focus mode lets go.
        if focusWanted(core, now: t) != lockWanted { lockWanted.toggle(); onChange?() }
        if let ringStart {
            let ring = isRinging(overtimeSecond: Int(t.timeIntervalSince(ringStart)))
            if ring, playing?.isPlaying != true { play(loop: true) }
            if !ring, playing?.isPlaying == true { playing?.stop() }
        }
        let old = now
        now = t
        if timeText == before { now = old } else { onTick?() }
    }

    private func play(loop: Bool = false) {
        playing?.stop()
        guard soundName != "None" else { return }
        playing = NSSound(named: soundName)
        playing?.loops = loop
        playing?.play()
    }

    // MARK: Storage

    private func persist() { defaults.set(try? JSONEncoder().encode(core), forKey: "state") }

    /// Settled once, on first use, so the folder from before the rename is moved across before anything reads or writes.
    static let folder = settleDataFolder(dataFolders(), canMove: true)

    static var dataDir: URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static var historyURL: URL { dataDir.appendingPathComponent("history.csv") }

    /// Thoughts put aside during a task, one per line.
    private static var laterURL: URL { dataDir.appendingPathComponent("later.txt") }
    var later: [String] {
        get { readLater(Self.laterURL) }
        set { writeLater(newValue, to: Self.laterURL, now: Date()) }
    }

    // MARK: Forgetting

    /// Takes one task out of everything kept outside the memory: Start Again, the entry box and the history log.
    func forget(task: String) {
        defaults.set(recents.filter { r in r.split(separator: "\t", maxSplits: 1).last.map { !sameTaskName(String($0), task) } ?? true }, forKey: "recents")
        if sameTaskName(parseEntry(draft).task, task) { draft = "" }
        if sameTaskName(lastTask, task), core.phase == .idle { lastTask = "" }
        if let csv = try? String(contentsOf: Self.historyURL, encoding: .utf8) {
            try? csvForgetting(task, in: csv).write(to: Self.historyURL, atomically: true, encoding: .utf8)
        }
    }

    /// Renames a task in everything kept here: the timer (only its name: same time, session, alarm and warnings), the task
    /// waiting behind a break and the history row it may take back, the last task, Start Again, the entry box and history.csv.
    func rename(_ old: String, to new: String) {
        var logged = true      // the log holds the new name, so the waiting task's row follows it
        if let csv = try? String(contentsOf: Self.historyURL, encoding: .utf8) {
            let out = csvRenaming(old, to: new, in: csv)
            if out != csv { logged = (try? out.write(to: Self.historyURL, atomically: true, encoding: .utf8)) != nil }
        }
        if !isRest, core.phase != .idle, sameTaskName(core.task, old) { core.task = new; persist() }
        if var b = breakFrom, sameTaskName(b.task, old) {
            b.task = new
            if logged { b.row = b.row.map { csvRenaming(old, to: new, in: $0) } }
            breakFrom = b
        }
        if sameTaskName(lastTask, old) { lastTask = new }
        if sameTaskName(draft, old) { draft = new }
        defaults.set(recentsRenaming(old, to: new, in: recents), forKey: "recents")
    }

    /// The Later list, Start Again, the history log and the agents' log and questions, all gone. The timer itself is left alone.
    func clearKept() {
        defaults.removeObject(forKey: "recents")
        draft = ""
        if core.phase == .idle { lastTask = "" }
        for name in ["later.txt", "history.csv", "heard.txt", "agents.jsonl", "questions.jsonl"] { try? FileManager.default.removeItem(at: Self.dataDir.appendingPathComponent(name)) }
        removeQuarantined(of: Self.laterURL)
    }

    private static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    func refreshToday() {
        sessionsToday = defaults.string(forKey: "day") == Self.day(Date()) ? defaults.integer(forKey: "dayCount") : 0
    }

    /// Records the current focus block, if it lasted at least a minute. Returns the row written.
    @discardableResult private func logFocus() -> String? {
        let end = Date(), spent = core.elapsed(now: end) + carried
        guard core.phase != .idle, core.kind == .focus, spent >= 60 else { return nil }
        refreshToday()
        sessionsToday += 1
        defaults.set(Self.day(end), forKey: "day")
        defaults.set(sessionsToday, forKey: "dayCount")
        let url = Self.historyURL
        let row = "\(ISO8601DateFormatter().string(from: end)),\(Int((spent / 60).rounded())),\(csvField(core.task))\n"
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(row.utf8))
        } else {
            try? ("finished_at,minutes,task\n" + row).write(to: url, atomically: true, encoding: .utf8)
        }
        return row
    }

    /// Takes back the row of a session that carries on, so it gets one row when it really ends. False if the log changed since.
    private func takeBack(_ row: String) -> Bool {
        guard let csv = try? String(contentsOf: Self.historyURL, encoding: .utf8), let rest = csvDroppingLast(row, from: csv),
              (try? rest.write(to: Self.historyURL, atomically: true, encoding: .utf8)) != nil else { return false }
        refreshToday()
        if sessionsToday > 0 { sessionsToday -= 1; defaults.set(sessionsToday, forKey: "dayCount") }
        return true
    }
}
