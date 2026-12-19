import Foundation

// goldfish-mcp: a Model Context Protocol server for Not A Goldfish.
// Speaks JSON-RPC over stdin and stdout. Reads the app's memory on this Mac and sends commands through
// its onetask:// links, so an assistant can start a task, check the timer or ask how the week went.
// Nothing goes over the network.
// Every command carries the install's token from the data folder, so the app knows it is not a link from a web page.
// Tabs, page titles and file paths are given out only when the user switched that on in the app.

let version = "1.1.0"
// The app moves the old OneTask folder across at launch. Until it has, the server reads that one where it is.
let dataDir = settleDataFolder(dataFolders(), canMove: false)
let stateURL = dataDir.appendingPathComponent("state.json")

// MARK: Reading the app

func loadSessions() -> [Session] {
    guard let d = try? Data(contentsOf: dataDir.appendingPathComponent("memory.json")) else { return [] }
    var all = decodeMemory(d) ?? []
    // The task on now counts with the time spent so far.
    if let i = all.indices.last, all[i].outcome == .open, let c = loadState(), c.phase != .idle, c.kind == .focus, c.task == all[i].task {
        // The session holds only focus time the timer does not: after a break with time left the timer holds the time before it.
        all[i].spent += Int((c.elapsed(now: Date()) / 60).rounded())
    }
    return all
}

func loadStateFile() -> StateFile? { (try? Data(contentsOf: stateURL)).flatMap(decodeState) }
func loadState() -> TimerCore? { loadStateFile()?.timer }

/// The user's choice in the app's Settings, "Share tabs and files with assistants". Off unless the app wrote otherwise.
func sharing() -> Bool { loadStateFile()?.shareDetails ?? false }

let laterURL = dataDir.appendingPathComponent("later.txt")
func later() -> [String] { readLater(laterURL) }

// Coding agents: Claude Code's hooks write agents.jsonl, ask_human writes questions.jsonl.
let agentsURL = dataDir.appendingPathComponent("agents.jsonl")
let questionsURL = dataDir.appendingPathComponent("questions.jsonl")
func agentLines() -> [AgentLine] { decodeLines(readText(agentsURL), as: AgentLine.self) }
func allQuestions() -> [Question] { foldQuestions(decodeLines(readText(questionsURL), as: QuestionLine.self)) }
/// The agent this server works for: Claude Code starts it in the project's folder.
let here = FileManager.default.currentDirectoryPath

func appRunning() -> Bool {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", "OneTask"]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run(); p.waitUntilExit()
    return p.terminationStatus == 0
}

/// When the break comes, as plain words.
func breakDue(_ c: TimerCore, now: Date) -> String {
    switch c.phase {
    case .paused: return "The timer is paused with \(clock(c.remaining(now: now))) left."
    case .running:
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return "The break is due at \(f.string(from: c.endDate ?? now)) (in \(Int((c.remaining(now: now) / 60).rounded(.up))) min)."
    default: return ""
    }
}

/// Whether the agent in this folder is part of the focus block on now.
func hereWithYou(_ st: StateFile, now: Date) -> Bool {
    let mine = agentStates(agentLines(), now: now).filter { $0.folder == here }
    return agentWithYou(folder: here, name: folderName(here), lastPrompt: mine.compactMap(\.lastPrompt).max(),
                        task: st.timer.task, blockStart: st.blockStart, marked: st.withYou)
}

func statusText() -> String {
    guard let st = loadStateFile() else { return appRunning() ? "No timer yet." : "Not A Goldfish is not running. Starting a task opens it." }
    let c = st.timer, notes = later()
    let parked = notes.isEmpty ? "" : "\nParked for later: \(notes.count)"
    let waiting = c.kind == .rest && c.phase != .idle ? st.waitingTask.map { "\n" + waitingText($0, left: st.waitingLeft) } ?? "" : ""
    switch c.phase {
    case .idle: return "No timer running." + parked
    case .finished: return (c.kind == .rest ? "The break is over." : "Time's up on \(c.task).") + waiting + parked
    case .running, .paused:
        let left = c.remaining(now: Date())
        let kind = c.kind == .focus ? "Focusing on" : "On a break:"
        return "\(kind) \(c.task)\(c.phase == .paused ? " (paused)" : "")\n\(clock(left)) left of \(Int((c.total / 60).rounded())) min, \(Int((c.elapsed(now: Date()) / 60).rounded())) min done" + waiting + parked
    }
}

// MARK: Commands, through the app's own links

func changedAt(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date }

/// Sends one command, always with this install's token: without it the app treats a link as coming from anywhere
/// and asks the user first. Then waits for the app to rewrite `watch` (and for `ok`, if given).
/// `confirmed` is false when that never happened. With no file to watch it does not wait.
func deliver(_ host: String, _ query: [String: String] = [:], watch: URL? = stateURL, ok: (() -> Bool)? = nil) -> (confirmed: Bool, problem: String?) {
    var query = query
    query["t"] = ensureToken(in: dataDir)
    var u = URLComponents(); u.scheme = "onetask"; u.host = host
    u.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }
    guard let url = u.url else { return (false, "Bad command.") }
    let before = watch.flatMap(changedAt)
    let wasRunning = appRunning()
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g"] + (ProcessInfo.processInfo.environment["GOLDFISH_APP"].map { ["-a", $0] } ?? []) + [url.absoluteString]   // testing: a given copy
    do { try p.run(); p.waitUntilExit() } catch { return (false, "Could not reach Not A Goldfish: \(error.localizedDescription)") }
    guard p.terminationStatus == 0 else { return (false, "Could not reach Not A Goldfish. Is it installed?") }
    guard let watch else { return (true, nil) }
    // Wait for the app to write the change (it has to launch first if it was closed).
    let deadline = Date().addingTimeInterval(wasRunning ? 2 : 8)
    var confirmed = false
    while Date() < deadline, !confirmed {
        let now = changedAt(watch)
        if now != nil, now != before, ok?() ?? true { confirmed = true } else { Thread.sleep(forTimeInterval: 0.1) }
    }
    Thread.sleep(forTimeInterval: 0.15)
    return (confirmed, nil)
}

/// A timer command as a tool result. One that would change nothing is an error with the reason, not a status.
func command(_ host: String, _ query: [String: String] = [:], ok: (() -> Bool)? = nil) -> (String, Bool) {
    let st = loadStateFile()
    if let why = noOpReason(host, st?.timer ?? TimerCore(), waiting: st?.waitingTask, now: Date()) { return (why, true) }
    let r = deliver(host, query, ok: ok)
    if let p = r.problem { return (p, true) }
    return r.confirmed ? (statusText(), false) : ("Not A Goldfish did not confirm this, so it may not have happened.\n" + statusText(), true)
}

// MARK: Tools

struct Tool { let name: String; let description: String; let properties: [String: [String: Any]]; let required: [String]; let readOnly: Bool
    let run: ([String: Any]) -> (String, Bool) }

func str(_ a: [String: Any], _ k: String) -> String? { (a[k] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
func int(_ a: [String: Any], _ k: String) -> Int? { (a[k] as? Int) ?? (a[k] as? Double).map { Int($0) } ?? (a[k] as? String).flatMap { Int($0) } }
func flag(_ a: [String: Any], _ k: String) -> Bool { (a[k] as? Bool) ?? ((a[k] as? String)?.lowercased() == "true") }
let minutesProp: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 600]

func dayName(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "EEE d MMM, HH:mm"; return f.string(from: d)
}

let tools: [Tool] = [
    Tool(name: "get_status", description: "What the timer is doing now: the task, time left, paused or not, and how many thoughts are parked. During a break: the task waiting behind it and the time it has left.",
         properties: [:], required: [], readOnly: true) { _ in (statusText(), false) },

    Tool(name: "start_task", description: "Start focusing on a task. If a task is already running or paused this is an error that names it and its time left, and nothing changes, unless replace is true. If this task was worked on before, the app reopens the tabs and files it had open. Returns the new status.",
         properties: ["task": ["type": "string", "description": "What to work on, e.g. \"Write the Q3 report\""],
                      "minutes": minutesProp.merging(["description": "How long. Leave out to use the last length. Call usual_time first for an honest number."]) { $1 },
                      "replace": ["type": "boolean", "description": "Replace the task on now. Only when the user asked to switch."]],
         required: ["task"], readOnly: false) { a in
        guard let t = str(a, "task").map({ String($0.prefix(200)) }) else { return ("A task name is needed.", true) }
        let c = loadState() ?? TimerCore()
        if taskRunning(c, now: Date()), !flag(a, "replace") {
            return ("Already focusing on \(c.task)\(c.phase == .paused ? " (paused)" : ""), \(clock(c.remaining(now: Date()))) left. Nothing changed. Call again with replace=true only if the user asked to switch.", true)
        }
        var q = ["task": t]; if let m = int(a, "minutes") { q["minutes"] = String(min(max(m, 1), 600)) }
        return command("begin", q) { loadState().map { $0.phase == .running && $0.kind == .focus && $0.task == t } ?? false }
    },

    Tool(name: "pause", description: "Pause the running timer. An error if nothing is running or it is already paused.", properties: [:], required: [], readOnly: false) { _ in command("pause") },
    Tool(name: "resume", description: "Resume a paused timer. During a break that has a task waiting behind it, ends the break and goes back to that task: with the time it had left, or for 10 minutes if the break came at its time's up. An error if there is nothing to resume.", properties: [:], required: [], readOnly: false) { _ in command("resume") },
    Tool(name: "finish_task", description: "Mark the focus task on now as done; counts as finished in the memory and insights. During a break it ends the break and goes back to the task waiting behind it, with the time it had left (a break taken at that task's time's up just ends). An error if no timer is running.",
         properties: [:], required: [], readOnly: false) { _ in command("done") },
    Tool(name: "cancel_task", description: "Stop the timer without marking the task done. An error if no timer is running.", properties: [:], required: [], readOnly: false) { _ in command("cancel") },
    Tool(name: "take_break", description: "Start a break. The task waits behind it with the time it had left, and comes back when the break ends. An error if no task is running or a break is already on.", properties: [:], required: [], readOnly: false) { _ in command("break") },
    Tool(name: "add_time", description: "Add minutes to the timer (5 if left out). An error if no timer is running.", properties: ["minutes": minutesProp], required: [], readOnly: false) { a in
        command("add", ["minutes": String(min(max(int(a, "minutes") ?? 5, 1), 600))])
    },
    Tool(name: "remove_time", description: "Take minutes off the timer (5 if left out), never leaving less than one. An error if no timer is running or a minute or less is left.", properties: ["minutes": minutesProp], required: [], readOnly: false) { a in
        command("less", ["minutes": String(min(max(int(a, "minutes") ?? 5, 1), 600))])
    },
    Tool(name: "rename_task", description: "Give a task its right name, e.g. when voice misheard it. Without task: the task on now (running, paused, at time's up, or waiting behind a break); its timer is not touched. With task: a past task. Every session of that name is renamed, in the memory and the history log; a name that already exists merges the two, so they count as one task for estimates. An error if no task is on, there is no such task, or the name is unchanged.",
         properties: ["new_name": ["type": "string", "description": "The right name, e.g. \"Learn about HubSpot\""],
                      "task": ["type": "string", "description": "A past task to rename. Leave out for the task on now."]],
         required: ["new_name"], readOnly: false) { a in
        guard let typed = str(a, "new_name") else { return ("A new name is needed.", true) }
        let st = loadStateFile(), c = st?.timer ?? TimerCore()
        let on: String? = c.phase == .idle ? nil : c.kind == .focus ? c.task : st?.waitingTask
        var q: [String: String] = [:]
        let old: String
        if let t = str(a, "task") {
            guard let found = loadSessions().last(where: { sameTaskName($0.task, t) })?.task ?? on.flatMap({ sameTaskName($0, t) ? $0 : nil }) else {
                return ("No task named \"\(t)\" in the memory. Nothing changed.", true)
            }
            old = found; q["from"] = found
        } else {
            guard let on else { return ("No task is on, so there is nothing to rename. Pass task to rename a past one.", true) }
            old = on
        }
        guard let new = newTaskName(typed, from: old) else { return ("\(old) already has that name. Nothing changed.", true) }
        q["task"] = new
        let r = deliver("rename", q)
        if let p = r.problem { return (p, true) }
        return r.confirmed ? ("Renamed \(old) to \(new).\n" + statusText(), false)
                           : ("Not A Goldfish did not confirm this, so it may not have happened.\n" + statusText(), true)
    },

    Tool(name: "park_thought", description: "Save a stray thought for later without breaking focus. It comes back at the break. Returns the note and how many are parked, or an error if the app did not save it.",
         properties: ["note": ["type": "string", "description": "The thought, e.g. \"Pay the hosting bill\""]], required: ["note"], readOnly: false) { a in
        guard let n = str(a, "note").map({ String($0.replacingOccurrences(of: "\n", with: " ").prefix(300)) }) else { return ("A note is needed.", true) }
        // Parking never touches state.json: the list itself, later.txt, is the proof.
        let before = later().count
        let r = deliver("later", ["task": n], watch: laterURL) { later().count > before }
        if let p = r.problem { return (p, true) }
        guard r.confirmed else { return ("Not A Goldfish did not save the note, so nothing was parked. Parked for later: \(later().count)", true) }
        return ("Parked: \(n)\nParked for later: \(later().count)", false)
    },

    Tool(name: "list_parked", description: "The thoughts parked for later.", properties: [:], required: [], readOnly: true) { _ in
        let n = later(); return (n.isEmpty ? "Nothing parked." : n.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"), false)
    },

    Tool(name: "today_recap", description: "Today in short: time focused, what got done, what is unfinished, what was parked and where attention drifted.",
         properties: [:], required: [], readOnly: true) { _ in
        var r = recap(loadSessions(), day: Date())
        r.agents = agentsDayText(agentLines(), now: Date())
        return (r.isEmpty ? (["Nothing focused on yet today."] + [r.agents].compactMap { $0 }).joined(separator: "\n") : recapText(r, day: "Today"), false)
    },

    Tool(name: "weekly_insights", description: "The last 7 days against the 7 before: focus by day, best hours, estimate accuracy, drift, finish rate, tasks that keep coming back, switching, parked thoughts, and one suggestion.",
         properties: [:], required: [], readOnly: true) { _ in
        var i = insights(loadSessions(), now: Date())
        i.agents = agentsWeekText(agentLines(), now: Date())
        let f = DateFormatter(); f.dateFormat = "EEE"
        var out = [weeklyText(i), "", "Focus by day (last 7): " + i.days.suffix(7).map { "\(f.string(from: $0.day)) \(hoursText($0.minutes))" }.joined(separator: ", ")]
        if !i.estimates.isEmpty { out.append("Estimates:\n" + i.estimates.prefix(6).map { "- " + estimateText($0) }.joined(separator: "\n")) }
        if !i.drifts.isEmpty { out.append("Drift this week:\n" + i.drifts.prefix(6).map { "- \($0.what): \(hoursText($0.minutes))" }.joined(separator: "\n")) }
        if !i.comebacks.isEmpty { out.append("Keeps coming back:\n" + i.comebacks.prefix(6).map { "- \($0.task): \($0.days) days, \(hoursText($0.minutes))" }.joined(separator: "\n")) }
        out.append("Switches this week: \(i.switchesThisWeek) (today \(i.switchesToday))")
        out.append("Parked in 30 days: \(i.parked), later started: \(i.parkedStarted)")
        return (out.joined(separator: "\n"), false)
    },

    Tool(name: "where_was_i", description: "Where a task was left. Returns the task, when it stopped, the names of the apps it used and how many tabs and files were open. The last window title, page titles, URLs and file paths are returned only if the user turned on \"Share tabs and files with assistants\" in the app's Settings; otherwise it says they are hidden. Leave out the task for the most recent one. Starting the task with start_task reopens them either way.",
         properties: ["task": ["type": "string"]], required: [], readOnly: true) { a in
        let all = loadSessions()
        guard let task = str(a, "task") ?? all.last(where: { $0.snapshot.map { !$0.isEmpty } == true })?.task,
              let s = lastPlace(for: task, in: all, now: Date()), let snap = s.snapshot else { return ("Nothing saved for that task yet.", false) }
        let out = ["\(s.task), \(dayName(s.ended ?? s.started)) (\(s.outcome.rawValue), \(s.spent) min)"] + placeLines(snap, share: sharing())
        return (out.joined(separator: "\n"), false)
    },

    Tool(name: "usual_time", description: "How long a task like this really takes, from finished sessions in the last 90 days.",
         properties: ["task": ["type": "string"]], required: ["task"], readOnly: true) { a in
        guard let t = str(a, "task") else { return ("A task name is needed.", true) }
        guard let u = usualMinutes(for: t, in: loadSessions(), now: Date()) else { return ("Not enough history for \"\(t)\" yet (needs 3 finished sessions).", false) }
        return ("Tasks like \"\(t)\" usually take \(u.minutes) min (from \(u.count) finished sessions).", false)
    },

    Tool(name: "history", description: "Past focus sessions, newest first. Returns for each: when, the task text, minutes spent against planned, how it ended, the apps or sites drifted to, and how many tabs and files were left open. The last window title is added only if the user turned on \"Share tabs and files with assistants\" in the app's Settings; URLs and file paths are never listed here (see where_was_i).",
         properties: ["days": ["type": "integer", "minimum": 1, "maximum": 90, "description": "How far back, default 7"],
                      "query": ["type": "string", "description": "Only tasks like this"]], required: [], readOnly: true) { a in
        let days = min(max(int(a, "days") ?? 7, 1), 90), q = str(a, "query"), share = sharing()
        let list = loadSessions().filter { Date().timeIntervalSince($0.started) < Double(days) * 86400 && (q == nil || taskSimilarity(q!, $0.task) >= 0.34) }.suffix(60).reversed()
        guard !list.isEmpty else { return ("No sessions in the last \(days) days\(q.map { " like \"\($0)\"" } ?? "").", false) }
        var hidden = false
        var out = list.map { s -> String in
            var line = "\(dayName(s.started))  \(s.task)  \(s.spent)/\(s.planned) min  \(s.outcome.rawValue)"
            if !s.drifts.isEmpty { line += "  drift: " + s.drifts.map { "\($0.what) \($0.minutes)m" }.joined(separator: ", ") }
            if let snap = s.snapshot, !snap.isEmpty {
                line += "  left open: \(snap.tabs.count) tabs, \(snap.files.count) files"
                if share, let l = snap.last { line += "  last: \(l)" } else { hidden = true }
            }
            return line
        }
        if hidden, !share { out.append(hiddenDetails) }
        return (out.joined(separator: "\n"), false)
    },

    Tool(name: "open_insights", description: "Open the Insights window on the Mac.", properties: [:], required: [], readOnly: false) { _ in
        let r = deliver("insights", watch: nil)
        return r.problem.map { ($0, true) } ?? ("Opened Insights.", false)
    },

    Tool(name: "ask_human", description: "Ask the user a yes or no question without breaking their focus. They can Approve or Dismiss it. Outside a focus block it is shown at once. During one it waits for their break, unless urgency is \"now\" and this agent is part of what they are focusing on (they typed to it during the block or just before, its folder is named like the task, or they marked it). Returns which happened and when the break is due. Call check_replies later for the answer; do not wait in a loop.",
         properties: ["question": ["type": "string", "description": "One short question, e.g. \"Deploy the fix to staging?\""],
                      "urgency": ["type": "string", "enum": ["now", "at_break"], "description": "at_break (the default), or now when you are blocked on it"]],
         required: ["question"], readOnly: false) { a in
        guard let q = str(a, "question").map({ String($0.replacingOccurrences(of: "\n", with: " ").prefix(300)) }) else { return ("A question is needed.", true) }
        let urgency = str(a, "urgency") == "now" ? "now" : "at_break", now = Date()
        let st = loadStateFile() ?? StateFile(), focusing = focusBlockOn(st.timer)
        let shown = asksNow(urgency: urgency, focusing: focusing, withYou: focusing && hereWithYou(st, now: now))
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        guard let line = encodeLine(QuestionLine(time: now, id: id, folder: here, name: folderName(here), question: q, urgency: urgency)) else { return ("Could not save the question.", true) }
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        appendLine(line, to: questionsURL)
        // The app reads the file itself; the link only tells it to look now. Nothing to wait for.
        let r = deliver("agent", watch: nil)
        var out = shown ? "Shown to the user now." : "The user is focusing on \(st.timer.task), so this waits for their break. \(breakDue(st.timer, now: now))"
        out += "\nQuestion \(id) saved. Call check_replies later to see if it was approved or dismissed."
        if let p = r.problem { out += "\n" + p }
        return (out, false)
    },

    Tool(name: "check_replies", description: "The questions this agent (this project folder) asked with ask_human, newest first, each approved, dismissed or waiting.",
         properties: [:], required: [], readOnly: true) { _ in
        let mine = allQuestions().filter { $0.folder == here }.suffix(20).reversed()
        guard !mine.isEmpty else { return ("No questions from \(folderName(here)) yet.", false) }
        return (mine.map { "\($0.status.rawValue): \($0.text) (asked \(dayName($0.asked)), \($0.id))" }.joined(separator: "\n"), false)
    },

    Tool(name: "agents_status", description: "What each coding agent on this Mac is doing (working, waiting on the user, finished its turn), for how long, what it last waited for, and which are part of the user's focus block, from Claude Code's hooks. Also questions still waiting for the user.",
         properties: [:], required: [], readOnly: true) { _ in
        let now = Date(), st = loadStateFile() ?? StateFile(), focusing = focusBlockOn(st.timer)
        let list = agentStates(agentLines(), now: now).filter { $0.state != .ended }
        var out = [focusing ? "The user is focusing on \(st.timer.task). \(breakDue(st.timer, now: now))" : "The user is not in a focus block."]
        if list.isEmpty {
            out.append(FileManager.default.fileExists(atPath: agentsURL.path) ? "No agents active in the last 2 hours."
                       : "No agent events yet. Set up the hooks: run goldfish-mcp hooks-snippet and add its output to ~/.claude/settings.json.")
        }
        for a in list {
            let mine = focusing && agentWithYou(folder: a.folder, name: a.name, lastPrompt: a.lastPrompt, task: st.timer.task, blockStart: st.blockStart, marked: st.withYou)
            out.append("- " + agentStatusText(a, now: now, withYou: mine).replacingOccurrences(of: ": waiting on you", with: ": waiting on the user"))
        }
        let open = allQuestions().filter { $0.status == .waiting }
        if !open.isEmpty { out.append("Questions waiting for the user:\n" + open.suffix(10).map { "- \($0.name): \($0.text)" }.joined(separator: "\n")) }
        return (out.joined(separator: "\n"), false)
    },
]

// MARK: Claude Code hooks

/// `goldfish-mcp hook`: one line in agents.jsonl for the event on stdin, then a poke so the app looks at once.
/// Quick and quiet: never prints, never fails the agent (always exit 0), no network.
func runHook() -> Never {
    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { exit(0) }      // stdin never closed: give up quietly
    let input = FileHandle.standardInput.readDataToEndOfFile()
    if let line = hookLine(input, now: Date(), app: terminalApp(ProcessInfo.processInfo.environment)), let d = encodeLine(line) {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        appendLine(d, to: agentsURL)
        poke()
    }
    exit(0)
}

/// Tells a running app to read the files again, with this install's token. Does not wait for it, and does not open
/// a closed app: it reads the files when it starts. Nothing is passed to the link's output, so the agent never waits on it.
func poke() {
    guard let t = readToken(in: dataDir), appRunning() else { return }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g"] + (ProcessInfo.processInfo.environment["GOLDFISH_APP"].map { ["-a", $0] } ?? []) + ["onetask://agent?t=\(t)"]
    p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run()
}

/// This binary's absolute path, for the hook command.
func executablePath() -> String {
    let a = CommandLine.arguments[0], fm = FileManager.default
    var path = a
    if !a.contains("/") {       // found on PATH
        path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/\(a)" }.first { fm.isExecutableFile(atPath: $0) } ?? a
    }
    let base = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
    return URL(fileURLWithPath: path, relativeTo: base).absoluteURL.standardizedFileURL.resolvingSymlinksInPath().path
}

// MARK: JSON-RPC over stdio

func write(_ obj: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    d.append(0x0A)
    FileHandle.standardOutput.write(d)
}

func reply(_ id: Any, _ result: [String: Any]) { write(["jsonrpc": "2.0", "id": id, "result": result]) }
func fail(_ id: Any, _ code: Int, _ message: String) { write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]) }

func handle(_ msg: [String: Any]) {
    let method = msg["method"] as? String ?? ""
    guard let id = msg["id"], !(id is NSNull) else { return }       // notifications need no answer
    let params = msg["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let asked = params["protocolVersion"] as? String ?? ""
        reply(id, ["protocolVersion": ["2025-06-18", "2025-03-26", "2024-11-05"].contains(asked) ? asked : "2025-06-18",
                   "capabilities": ["tools": ["listChanged": false]],
                   "serverInfo": ["name": "not-a-goldfish", "title": "Not A Goldfish", "version": version],
                   "instructions": "Not A Goldfish is a focus timer on this Mac with a memory. Use get_status before changing the timer, usual_time before choosing a length, and park_thought for anything the user wants to remember without switching tasks. rename_task fixes a misheard task name without touching the timer. start_task will not replace a running task unless replace is true: pass that only when the user asked to switch. A command that would change nothing comes back as an error with the reason. A break is like a pause: the task waits behind it, and finish_task or resume during the break goes back to it. Tabs, page titles and file paths are shared only if the user allowed it in the app's Settings. Coding agents: to ask the user something during their focus, use ask_human (it waits for their break unless it is urgent and you are part of what they are focusing on), then check_replies later; agents_status says what every agent is doing."])
    case "ping": reply(id, [:])
    case "tools/list":
        reply(id, ["tools": tools.map { t in
            ["name": t.name, "description": t.description,
             "inputSchema": ["type": "object", "properties": t.properties, "required": t.required, "additionalProperties": false],
             "annotations": ["readOnlyHint": t.readOnly, "openWorldHint": false]] as [String: Any]
        }])
    case "tools/call":
        guard let name = params["name"] as? String, let t = tools.first(where: { $0.name == name }) else { fail(id, -32602, "Unknown tool"); return }
        let (text, isError) = t.run(params["arguments"] as? [String: Any] ?? [:])
        reply(id, ["content": [["type": "text", "text": text]], "isError": isError])
    case "resources/list": reply(id, ["resources": []])
    case "prompts/list": reply(id, ["prompts": []])
    default: fail(id, -32601, "Method not found: \(method)")
    }
}

// With no subcommand this is the stdio MCP server.
switch CommandLine.arguments.dropFirst().first {
case "hook"?: runHook()
case "hooks-snippet"?:
    print(hooksJSON(command: shellQuoted(executablePath()) + " hook"))
    FileHandle.standardError.write(Data("Add this to ~/.claude/settings.json (merge it into \"hooks\" if you already have some).\n".utf8))
    exit(0)
default: break
}

setvbuf(stdout, nil, _IONBF, 0)
while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let d = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) else {
        if !line.isEmpty { write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]) }
        continue
    }
    if let batch = obj as? [[String: Any]] { batch.forEach(handle) } else if let m = obj as? [String: Any] { handle(m) }
}
