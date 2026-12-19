import AppKit

/// The memory layer. Remembers every focus session, where it was left, what was parked and what pulled you away,
/// and uses it: picks a task back up, shows parked thoughts at the break, says how long tasks really take,
/// notices drifting, and sums up the day. All of it stays in one file on this Mac.
@MainActor
final class Companion {
    private(set) var sessions: [Session] = []
    private let model: Model
    private let store: MemoryStore
    private var canSave = true                           // false when the file could be neither read nor copied
    private let say: (String, String) -> Void          // message, symbol
    var showLater: (([String], String) -> Void)?       // notes, task they were parked during
    var showRecap: ((Recap) -> Void)?
    var showWeekly: ((Insights) -> Void)?
    var locked: () -> Bool = { false }                  // focus mode decides which apps are allowed

    private var current: Int?                            // index of the open session
    private var usage: [String: TimeInterval] = [:]      // seconds in each app during this task
    private var early: [String: TimeInterval] = [:]      // the same, in its first three minutes: the task's own apps
    private var front: (id: String, since: Date)?
    private var startedAt = Date()
    private var drift: (key: String, since: Date)?
    private var lastNudge = Date.distantPast
    private var tick: Timer?
    private var parkedSince = 0

    var driftCheck: Bool {
        get { model.defaults.object(forKey: "driftCheck") as? Bool ?? true }
        set { model.defaults.set(newValue, forKey: "driftCheck") }
    }
    var recapHour: Int? {      // nil: no automatic recap
        get { model.defaults.object(forKey: "recapHour") == nil ? 18 : (model.defaults.integer(forKey: "recapHour") < 0 ? nil : model.defaults.integer(forKey: "recapHour")) }
        set { model.defaults.set(newValue ?? -1, forKey: "recapHour") }
    }
    var weeklyCard: Bool { model.defaults.object(forKey: "weeklyCard") as? Bool ?? true }
    /// Sites by host and apps by exact name (Settings, Memory).
    private var distractions: [String] { model.defaults.stringArray(forKey: "distractionSites") ?? defaultDistractions }
    var hasSessions: Bool { !sessions.isEmpty }

    /// Past task names for the task box to offer, best first. Worked out again after each change to the memory.
    private var ranked: [String]?
    var rankedNames: [String] {
        if let ranked { return ranked }
        let r = rankedTaskNames(sessions, now: Date())
        ranked = r
        return r
    }

    init(model: Model, say: @escaping (String, String) -> Void) {
        self.model = model
        self.say = say
        store = MemoryStore(url: Model.dataDir.appendingPathComponent("memory.json"))
        load()
        // A session left open by a quit or crash: carry on if that task is still running, otherwise close it.
        if let i = sessions.indices.last, sessions[i].outcome == .open {
            if model.core.phase != .idle, model.core.kind == .focus, model.core.task == sessions[i].task { current = i }
            else { sessions[i].outcome = .stopped; sessions[i].ended = sessions[i].ended ?? Date(); save() }
        }
        model.usualFor = { [weak self] task in self.flatMap { usualMinutes(for: task, in: $0.sessions, now: Date()) } }
        model.rankedNames = { [weak self] in self?.rankedNames ?? [] }
        model.onFocusStart = { [weak self] t, m in self?.began(t, minutes: m) }
        model.onFocusEnd = { [weak self] how, spent in self?.ended(how, spent: spent) }
        model.onFocusReopen = { [weak self] more, unspent in self?.reopened(more: more, unspent: unspent) }
        model.onWaitingDone = { [weak self] task in self?.finishedFromBreak(task) }
        model.onPauseChange = { [weak self] paused in self?.paused(paused) }
        // Launch found a long finished break and took its task up again, paused: its session carries on.
        if let unspent = model.reopenedAtLaunch { reopened(more: 0, unspent: unspent) }
        tick = Timer.scheduledTimer(withTimeInterval: min(5, max(1, 5 * scale * 4)), repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.every5s() } }
        if let app = NSWorkspace.shared.frontmostApplication { activated(app) }
    }

    // MARK: Sessions

    private func began(_ task: String, minutes: Int) {
        let before = lastPlace(for: task, in: sessions, now: Date())
        sessions.append(Session(task: task, started: Date(), planned: minutes))
        current = sessions.count - 1
        usage = [:]; early = [:]; drift = nil; startedAt = Date()
        parkedSince = model.later.count
        if let app = NSWorkspace.shared.frontmostApplication, app != .current { front = (app.bundleIdentifier ?? "", Date()) }
        save()
        // Picking a task back up: reopen what it had open. Then, if it matters, how long it usually takes.
        let usual = estimateNote(chosen: minutes, usual: usualMinutes(for: task, in: Array(sessions.dropLast()), now: Date()))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.model.core.task == task else { return }
            if let snap = before?.snapshot, self.model.defaults.object(forKey: "reopen") as? Bool ?? true {
                let r = Places.reopen(snap)
                var told = [String]()
                if r.tabs > 0 { told.append("\(r.tabs) tab\(r.tabs == 1 ? "" : "s")") }
                if r.files > 0 { told.append("\(r.files) file\(r.files == 1 ? "" : "s")") }
                let last = snap.last.map { " Last: \($0)" } ?? ""
                if !told.isEmpty || !last.isEmpty {
                    self.say(told.isEmpty ? "Where you left it.\(last)" : "Reopened \(told.joined(separator: " and ")).\(last)", "arrow.uturn.backward")
                    if let usual { DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { if self.model.core.task == task { self.say(usual + ".", "clock.arrow.circlepath") } } }
                    return
                }
            }
            if let usual { self.say(usual + ".", "clock.arrow.circlepath") }
        }
    }

    private func ended(_ how: Outcome, spent: Int) {
        guard let i = current, sessions.indices.contains(i) else { return }
        noteFront()
        // Spent is more than 0 before only for a session carried on from time's up: the timer never holds that time.
        sessions[i] = closeSession(sessions[i], how, spent: spent, at: Date())
        sessions[i].snapshot = snapshot()
        closeDrift()
        current = nil
        save()
        // The break is the right time for what was put aside.
        let parked = sessions[i].parked
        if (how == .done || how == .rested), !parked.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.showLater?(self?.model.later ?? parked, self?.sessions[i].task ?? "") }
        }
    }

    /// The task a break closed carries on: the same session, counted once. After a break with time left, planned stays and
    /// the minutes from before the break come off spent, as the timer holds them again (so they are added once, at the end).
    /// From time's up, planned grows by `more`. If that session is gone, a new one starts.
    private func reopened(more: Int, unspent: Int) {
        guard current == nil, let i = sessions.indices.last, sessions[i].task == model.core.task, sessions[i].outcome != .open else {
            began(model.core.task, minutes: more > 0 ? more : max(1, Int((model.core.total / 60).rounded()))); return
        }
        sessions[i] = reopenSession(sessions[i], more: more, unspent: unspent)
        current = i
        drift = nil
        if let app = NSWorkspace.shared.frontmostApplication, app != .current { front = (app.bundleIdentifier ?? "", Date()) }
        save()
        if more == 0, model.core.phase == .running { paused(false) }      // like a pause: bring back what the break closed
    }

    /// "Finish <task>" from its break: the session the break closed counts as done.
    private func finishedFromBreak(_ task: String) {
        guard current == nil, let i = sessions.indices.last, sessions[i].task == task, sessions[i].outcome == .rested else { return }
        sessions[i].outcome = .done
        save()
    }

    private func paused(_ paused: Bool) {
        guard let i = current else { return }
        noteFront()
        if paused { sessions[i].snapshot = snapshot(); closeDrift(); save() }
        else if let snap = sessions[i].snapshot, model.defaults.object(forKey: "reopen") as? Bool ?? true {
            let r = Places.reopen(snap)        // closed during the pause: bring it back
            if r.tabs + r.files > 0 { say("Reopened what you had open.", "arrow.uturn.backward") }
        }
    }

    /// Called for every "later, ..." note.
    func parked(_ note: String) {
        guard let i = current else { return }
        sessions[i].parked.append(note); save()
    }

    func willQuit() {
        guard let i = current else { return }
        noteFront()
        sessions[i].snapshot = snapshot(); save()
    }

    private func snapshot() -> Snapshot {
        // Apps you drifted into are not the task's apps, even if you stayed a while.
        let strayed = Set((current.map { sessions[$0].drifts.map(\.what) } ?? []) + [drift?.key].compactMap { $0 })
        let used = usage.filter { $0.value >= 20 }.sorted { $0.value > $1.value }.map(\.key).filter { id in
            !strayed.contains(NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName ?? id) && !strayed.contains(id)
        }
        return Places.capture(apps: used, front: front?.id, never: never)
    }

    /// Hosts and app names that are never stored (Settings, Memory, Never record).
    private var never: [String] { model.defaults.stringArray(forKey: "neverRecord") ?? [] }

    // MARK: Where was I

    /// Answers "where was I?" and reopens it. Works for the task on now, or the last one.
    func whereWasI() {
        let task = model.core.phase != .idle && !model.isRest ? model.core.task : sessions.last(where: { $0.snapshot != nil })?.task
        guard let task, let s = lastPlace(for: task, in: current.map { Array(sessions[..<$0]) + Array(sessions[($0 + 1)...]) } ?? sessions, now: Date()),
              let snap = s.snapshot else { say("Nothing saved yet. It remembers once a task stops.", "questionmark"); return }
        let r = Places.reopen(snap)
        let what = r.tabs + r.files > 0 ? " Reopened \(r.tabs + r.files)." : ""
        say("\(s.task): \(snap.last ?? "\(snap.tabs.count) tabs, \(snap.files.count) files").\(what)", "arrow.uturn.backward")
        if model.core.phase == .idle { model.draft = s.task }
    }

    var placesToGoBack: [Session] {
        var seen = Set<String>(), out: [Session] = []
        for s in sessions.reversed() where s.snapshot.map({ !$0.isEmpty }) == true && !s.finished && Date().timeIntervalSince(s.started) < 14 * 86400 {
            let k = taskWords(s.task).sorted().joined(separator: " ").ifEmpty(s.task)
            if seen.insert(k).inserted { out.append(s) }
            if out.count == 6 { break }
        }
        return out
    }

    // MARK: Watching

    func activated(_ app: NSRunningApplication) {
        noteFront()
        guard app != .current, let id = app.bundleIdentifier else { return }
        front = (id, Date())
    }

    private func noteFront() {
        guard current != nil, model.core.phase == .running, let f = front else { return }
        let spent = Date().timeIntervalSince(f.since)
        usage[f.id, default: 0] += spent
        if Date().timeIntervalSince(startedAt) < 180 * scale { early[f.id, default: 0] += spent }
        front = (f.id, Date())
    }

    /// Testing only: shrinks every drift wait.
    private let scale = Double(ProcessInfo.processInfo.environment["ONETASK_DRIFT_SCALE"] ?? "") ?? 1
    private static let neverDrift: Set<String> = ["com.apple.finder", "com.apple.systempreferences", "com.apple.loginwindow", "com.apple.ScreenSaver.Engine"]

    private func every5s() {
        noteFront()
        recapIfTime()
        guard driftCheck, current != nil, model.core.phase == .running, !model.isRest, let f = front else { closeDrift(); return }
        // Away from the keyboard is not drifting.
        if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 120, scale == 1 { closeDrift(); return }
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: f.id).first
        var key: String?, limit: TimeInterval = 5 * 60 * scale
        if let app, let site = Places.driftSite(in: app, task: model.core.task, list: distractions) { key = site; limit = 3 * 60 * scale }
        else if !locked(), !Self.neverDrift.contains(f.id), Date().timeIntervalSince(startedAt) > 180 * scale {
            // The task's apps are the ones it was started in, plus what it used last time.
            let home = Set(early.filter { $0.value >= 30 * scale }.map(\.key))
                .union(lastPlace(for: model.core.task, in: Array(sessions.dropLast()), now: Date())?.snapshot?.apps.map(\.id) ?? [])
            if !home.contains(f.id) { key = app?.localizedName ?? f.id }
        }
        guard let key else { closeDrift(); return }
        if drift?.key != key { closeDrift(); drift = (key, Date()) }
        guard let d = drift, Date().timeIntervalSince(d.since) >= limit, Date().timeIntervalSince(lastNudge) > 10 * 60 * scale else { return }
        lastNudge = Date()
        model.peek()
        say("Still on \(model.core.task)? \(max(1, Int(Date().timeIntervalSince(d.since) / scale / 60))) min on \(key).", "fish")   // scaled tests show the minutes they stand for
    }

    private func closeDrift() {
        defer { drift = nil }
        guard let d = drift, let i = current else { return }
        let m = Int(Date().timeIntervalSince(d.since) / 60)
        // Never recorded: a listed app by name, a listed site by its host ("youtube.com" covers YouTube).
        let listed = neverRecords(app: d.key, never) || neverRecords(url: d.key, never)
            || neverRecords(url: d.key.lowercased().replacingOccurrences(of: " ", with: "") + ".com", never)
        if m >= 2, !listed { sessions[i].drifts.append(Drift(at: d.since, what: d.key, minutes: m)); save() }
    }

    // MARK: Recap

    func todayRecap() -> Recap {
        var all = sessions
        // The task on now counts too. Its session holds only what the timer does not (see reopened), so nothing counts twice.
        if let i = current { all[i].spent += Int((model.core.elapsed(now: Date()) / 60).rounded()) }
        return recap(all, day: Date())
    }

    func insightsNow() -> Insights {
        var all = sessions
        if let i = current { all[i].spent += Int((model.core.elapsed(now: Date()) / 60).rounded()) }
        return insights(all, now: Date())
    }

    private func recapIfTime() {
        // Sunday evening: the week instead of the day, when the weekly card is on (at 6 PM if the daily recap is off).
        let weekly = weeklyCard && Calendar.current.component(.weekday, from: Date()) == 1
        guard let hour = recapHour ?? (weekly ? 18 : nil), Calendar.current.component(.hour, from: Date()) >= hour,
              model.core.phase == .idle || model.isRest, !model.setup else { return }
        let day = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
        guard model.defaults.string(forKey: "recapShown") != day else { return }
        if weekly {
            let w = insightsNow()
            guard w.thisWeek >= 10 else { return }
            model.defaults.set(day, forKey: "recapShown")
            showWeekly?(w)
            return
        }
        let r = todayRecap()
        guard r.focused >= 10 else { return }
        model.defaults.set(day, forKey: "recapShown")
        showRecap?(r)
    }

    // MARK: Storage

    private func load() {
        switch store.load(now: Date()) {
        case .read(let s): sessions = s; return
        case .restored(let s): sessions = s; save(); return      // the unreadable file was copied aside first
        case .locked: canSave = false; return                    // could not even be copied: leave it untouched this run
        case .fresh, .missing: break
        }
        // First run with memory, or starting again after an unreadable file: learn from the focus history kept so far.
        let csv = (try? String(contentsOf: Model.historyURL, encoding: .utf8)) ?? ""
        let iso = ISO8601DateFormatter()
        for line in csv.split(separator: "\n").dropFirst() {
            let parts = line.split(separator: ",", maxSplits: 2).map(String.init)
            guard parts.count == 3, let end = iso.date(from: parts[0]), let m = Int(parts[1]) else { continue }
            var task = parts[2]
            if task.hasPrefix("\""), task.hasSuffix("\""), task.count >= 2 { task = String(task.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"") }
            sessions.append(Session(task: task, started: end.addingTimeInterval(Double(-m * 60)), ended: end, planned: m, spent: m, outcome: .done))
        }
        save()
    }

    private func save() {
        ranked = nil
        guard canSave else { return }
        if sessions.count > 3000 { let cut = sessions.count - 3000; sessions.removeFirst(cut); current = current.map { $0 - cut } }
        store.save(sessions, now: Date())
    }

    // MARK: Forgetting

    var recentTasks: [String] { recentTaskNames(sessions) }

    /// Removes every session of this task, with what it had open. The backup forgets it too.
    func forget(_ task: String) {
        let open = current.map { sessions[$0].id }
        sessions = forgetting(task, in: sessions)
        current = open.flatMap { id in sessions.firstIndex { $0.id == id } }     // a forgotten task still running is no longer followed
        if current == nil { usage = [:]; early = [:]; drift = nil }
        save()
        store.rewriteBackup(sessions)
    }

    /// Every session of this task under the new name, the open one too; what they had open and parked stays.
    /// Saved like any other change, so the backup follows its usual daily rule.
    func rename(_ task: String, to new: String) {
        let before = sessions
        sessions = renaming(task, to: new, in: sessions)
        if sessions != before { save() }
    }

    /// Everything remembered, and every copy of it. The timer keeps running, unrecorded.
    func clearAll() {
        sessions = []; current = nil
        usage = [:]; early = [:]; drift = nil
        canSave = true       // asked for by name, so an unreadable file may go too
        save()
        store.removeBackups()
    }
}
