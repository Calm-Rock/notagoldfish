import Foundation

// Coding agents around the human's focus block. Claude Code's hooks run `goldfish-mcp hook`, which appends one line
// per event to agents.jsonl; ask_human appends to questions.jsonl. Agents never get a timer of their own: they only
// appear around the human's. Pure, apart from the plain file append, so the app, the MCP server and the tests share it.

// MARK: agents.jsonl

/// One hook event. `app` is the bundle identifier of the app the agent's terminal runs in, when the hook could tell.
struct AgentLine: Codable, Equatable {
    var time: Date
    var session: String
    var folder: String
    var name: String
    var event: String
    var message: String?
    var app: String?
}

/// The Claude Code events followed here. Anything else is not written down.
let agentEvents = ["SessionStart", "UserPromptSubmit", "Notification", "Stop", "SessionEnd"]

/// "/Users/me/code/notagoldfish" -> "notagoldfish".
func folderName(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "agent" }

private func oneLine(_ s: String, _ most: Int) -> String {
    String(s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(most))
}

/// The line for one hook call, from the JSON Claude Code gives on stdin. Nil for events not followed, or input that is not a hook's.
/// Only a Notification keeps its message (what the agent is waiting for); prompts and code are never read.
func hookLine(_ input: Data, now: Date, app: String? = nil) -> AgentLine? {
    guard let o = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
          let event = o["hook_event_name"] as? String, agentEvents.contains(event) else { return nil }
    let session = oneLine(o["session_id"] as? String ?? "", 100), folder = oneLine(o["cwd"] as? String ?? "", 500)
    guard !session.isEmpty || !folder.isEmpty else { return nil }
    let message = event == "Notification" ? (o["message"] as? String).map { oneLine($0, 300) }.flatMap { $0.isEmpty ? nil : $0 } : nil
    return AgentLine(time: now, session: session, folder: folder, name: folderName(folder), event: event, message: message, app: app)
}

/// The app the agent's terminal runs in, from the environment the hook inherits: macOS passes the launching app's
/// identifier down, and terminals name themselves in TERM_PROGRAM.
func terminalApp(_ env: [String: String]) -> String? {
    let known = ["Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2", "vscode": "com.microsoft.VSCode",
                 "WarpTerminal": "dev.warp.Warp-Stable", "ghostty": "com.mitchellh.ghostty", "WezTerm": "com.github.wez.wezterm"]
    guard let id = env["__CFBundleIdentifier"] ?? env["TERM_PROGRAM"].flatMap({ known[$0] }), !id.isEmpty, id.count <= 100,
          id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return nil }
    return id
}

private let lineEncoder: JSONEncoder = {
    let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e
}()
private let lineDecoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

func encodeLine<T: Encodable>(_ v: T) -> Data? { try? lineEncoder.encode(v) }

/// One value per line. A line that does not read is skipped, never the whole file.
func decodeLines<T: Decodable>(_ text: String, as type: T.Type) -> [T] {
    text.split(separator: "\n").compactMap { try? lineDecoder.decode(type, from: Data($0.utf8)) }
}

func readText(_ url: URL) -> String { String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self) }

/// Nil when the log has `over` lines or fewer; otherwise its last `keep` lines.
func trimmedLog(_ text: String, keep: Int, over: Int) -> String? {
    let lines = text.split(separator: "\n")
    guard lines.count > over else { return nil }
    return lines.suffix(keep).joined(separator: "\n") + "\n"
}

/// Appends one line in a single write, so two hooks at once cannot mix their lines. Past `over` lines the file
/// is cut to the last `keep`. Readable by this user only.
func appendLine(_ line: Data, to url: URL, keep: Int = 2000, over: Int = 3000) {
    var d = line; d.append(0x0A)
    let isNew = !FileManager.default.fileExists(atPath: url.path)
    // "a" opens with O_APPEND, and a line well under the buffer size leaves in the one write at fclose.
    guard let f = fopen(url.path, "a") else { return }
    _ = d.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, f) }
    fclose(f)
    if isNew { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    // No line is shorter than 60 bytes, so a smaller file cannot need cutting, and is not read.
    guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > over * 60,
          let cut = trimmedLog(readText(url), keep: keep, over: over) else { return }
    try? Data(cut.utf8).write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

// MARK: Where each agent is

enum AgentState: String { case working, waiting, done, ended }

struct Agent: Equatable {
    var session: String, folder: String, name: String
    var state = AgentState.working
    var since: Date                    // in this state since
    var last: Date                     // its last event
    var message: String?               // what it said when it last waited on you
    var lastPrompt: Date?              // when you last typed to it
    var app: String?
    var waitedToday: TimeInterval = 0
    var turnsToday = 0
}

/// Two hours without an event: the session is over, whatever it was doing.
let agentQuiet: TimeInterval = 2 * 3600

struct WaitSpan: Equatable {
    var from: Date, to: Date
    func overlap(_ a: Date, _ b: Date) -> TimeInterval { max(0, min(to, b).timeIntervalSince(max(from, a))) }
}

/// One session replayed from the log: where it is now, when it waited on you and when it finished a turn.
struct AgentTrack: Equatable { var agent: Agent; var waits: [WaitSpan] = []; var stops: [Date] = [] }

func agentTracks(_ lines: [AgentLine], now: Date) -> [AgentTrack] {
    var tracks: [String: AgentTrack] = [:], order: [String] = []
    func closeWait(_ t: inout AgentTrack, at end: Date) {
        if t.agent.state == .waiting { t.waits.append(WaitSpan(from: t.agent.since, to: max(end, t.agent.since))) }
    }
    func expire(_ t: inout AgentTrack, at time: Date) {
        guard t.agent.state != .ended, time.timeIntervalSince(t.agent.last) > agentQuiet else { return }
        let end = t.agent.last.addingTimeInterval(agentQuiet)
        closeWait(&t, at: end)
        t.agent.state = .ended; t.agent.since = end
    }
    for l in lines {
        let key = l.session.isEmpty ? l.folder : l.session
        if tracks[key] == nil {
            order.append(key)
            tracks[key] = AgentTrack(agent: Agent(session: key, folder: l.folder, name: l.name, since: l.time, last: l.time))
        }
        var t = tracks[key]!
        expire(&t, at: l.time)
        switch l.event {
        case "Notification":
            // Asking again while already waiting is the same wait.
            if t.agent.state != .waiting { t.agent.state = .waiting; t.agent.since = l.time }
            if let m = l.message { t.agent.message = m }
        case "SessionStart", "UserPromptSubmit", "Stop", "SessionEnd":
            closeWait(&t, at: l.time)
            t.agent.state = l.event == "Stop" ? .done : l.event == "SessionEnd" ? .ended : .working
            t.agent.since = l.time
            t.agent.message = nil
            if l.event == "UserPromptSubmit" { t.agent.lastPrompt = l.time }
            if l.event == "Stop" { t.stops.append(l.time) }
        default: break
        }
        t.agent.last = max(t.agent.last, l.time)
        t.agent.folder = l.folder; t.agent.name = l.name
        if let app = l.app { t.agent.app = app }
        tracks[key] = t
    }
    return order.map { k in
        var t = tracks[k]!
        expire(&t, at: now)
        if t.agent.state == .waiting { t.waits.append(WaitSpan(from: t.agent.since, to: max(now, t.agent.since))) }   // still waiting: up to now
        return t
    }
}

/// Every session in the log as it stands now, with today's waiting and finished turns.
func agentStates(_ lines: [AgentLine], now: Date, calendar: Calendar = .current) -> [Agent] {
    let day = calendar.startOfDay(for: now)
    return agentTracks(lines, now: now).map { t in
        var a = t.agent
        a.waitedToday = t.waits.reduce(0) { $0 + $1.overlap(day, now) }
        a.turnsToday = t.stops.filter { $0 >= day && $0 <= now }.count
        return a
    }
}

// MARK: Activity over a stretch of time

/// One folder's agents between two times: turns finished and time spent waiting on you.
struct AgentActivity: Equatable { var name: String; var folder: String; var app: String?; var turns = 0; var waited: TimeInterval = 0 }

/// Folders with any event, wait or finished turn in the stretch, longest waits first.
func agentActivity(_ lines: [AgentLine], from: Date, to: Date, now: Date) -> [AgentActivity] {
    let active = Set(lines.filter { $0.time >= from && $0.time <= to }.map(\.folder))
    var out: [AgentActivity] = []
    for t in agentTracks(lines, now: now) {
        let turns = t.stops.filter { $0 >= from && $0 <= to }.count
        let waited = t.waits.reduce(0) { $0 + $1.overlap(from, to) }
        guard turns > 0 || waited > 0 || active.contains(t.agent.folder) else { continue }
        if let i = out.firstIndex(where: { $0.folder == t.agent.folder }) {
            out[i].turns += turns; out[i].waited += waited; out[i].app = t.agent.app ?? out[i].app
        } else {
            out.append(AgentActivity(name: t.agent.name, folder: t.agent.folder, app: t.agent.app, turns: turns, waited: waited))
        }
    }
    return out.sorted { ($0.waited, $0.turns, $1.name) > ($1.waited, $1.turns, $0.name) }
}

/// "Agents: notagoldfish finished 6 turns, waited on you 14 min in all." Nil without agent activity.
func agentsText(_ acts: [AgentActivity]) -> String? {
    guard !acts.isEmpty else { return nil }
    let busy = acts.filter { $0.turns > 0 }.sorted { ($0.turns, $1.name) > ($1.turns, $0.name) }
    var parts = busy.prefix(3).map { "\($0.name) finished \($0.turns) turn\($0.turns == 1 ? "" : "s")" }
    if busy.count > 3 { parts[parts.count - 1] += " (and \(busy.count - 3) more)" }
    if parts.isEmpty { parts.append(acts.count == 1 ? "\(acts[0].name) was busy" : "\(acts.count) were busy") }
    let waited = Int((acts.reduce(0) { $0 + $1.waited } / 60).rounded())
    return "Agents: " + parts.joined(separator: ", ") + (waited >= 1 ? ", waited on you \(hoursText(waited)) in all." : ".")
}

func agentsDayText(_ lines: [AgentLine], now: Date, calendar: Calendar = .current) -> String? {
    agentsText(agentActivity(lines, from: calendar.startOfDay(for: now), to: now, now: now))
}

/// The last 7 days, today included, as the weekly insights count them.
func agentsWeekText(_ lines: [AgentLine], now: Date, calendar: Calendar = .current) -> String? {
    let from = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
    return agentsText(agentActivity(lines, from: from, to: now, now: now))
}

/// One row of the break card: "waited 12 min, finished 3 turns".
func activityText(_ a: AgentActivity) -> String {
    var parts: [String] = []
    if a.waited >= 30 { parts.append("waited \(hoursText(max(1, Int((a.waited / 60).rounded()))))") }
    if a.turns > 0 { parts.append("finished \(a.turns) turn\(a.turns == 1 ? "" : "s")") }
    return parts.isEmpty ? "busy" : parts.joined(separator: ", ")
}

// MARK: With you, and when to ping

/// A focus task is on, running or paused. The alarm and breaks are not focus.
func focusBlockOn(_ c: TimerCore) -> Bool { c.kind == .focus && (c.phase == .running || c.phase == .paused) }

/// The folder's name and the task share a word: "api-server" and "API docs", or "notagoldfish" and "Fix the goldfish ring"
/// (a task word of four letters or more inside a folder name written as one word).
func folderMatchesTask(_ name: String, _ task: String) -> Bool {
    let f = taskWords(name), t = taskWords(task)
    if !f.isDisjoint(with: t) { return true }
    let squashed = name.lowercased().filter { $0.isLetter || $0.isNumber }
    return t.contains { $0.count >= 4 && squashed.contains($0) }
}

/// Part of the focus block: marked "With me" for this task, typed to during the block or in the ten minutes before it,
/// or named like the task.
func agentWithYou(folder: String, name: String, lastPrompt: Date?, task: String, blockStart: Date?, marked: [String]) -> Bool {
    if marked.contains(folder) { return true }
    if let b = blockStart, let p = lastPrompt, p >= b.addingTimeInterval(-600) { return true }
    return !task.isEmpty && folderMatchesTask(name, task)
}

/// What to say about agents now waiting. Out of focus, or with you, a wait is told at once. During focus any other agent
/// waits quietly, with one gentle word at ten minutes. `nudged` remembers what was said, so each wait is told once.
func agentNudges(before: [Agent], after: [Agent], focusing: Bool, withYou: (Agent) -> Bool,
                 nudged: inout Set<String>, now: Date) -> [(agent: Agent, text: String)] {
    var out: [(agent: Agent, text: String)] = []
    for a in after where a.state == .waiting {
        let key = "\(a.session) \(a.since.timeIntervalSince1970)"
        let was = before.first { $0.session == a.session }
        let fresh = !(was?.state == .waiting && was?.since == a.since)
        if !focusing || withYou(a) {
            if fresh, nudged.insert(key).inserted { out.append((a, "\(a.name) is waiting on you.")) }
        } else if now.timeIntervalSince(a.since) >= 600, nudged.insert(key + " 10").inserted {
            out.append((a, "\(a.name) has been waiting 10 min."))
        }
    }
    return out
}

/// The dot on the ring: agents not part of the focus block that wait on you. Nothing outside focus.
func backgroundWaiting(_ agents: [Agent], focusing: Bool, withYou: (Agent) -> Bool) -> Int {
    focusing ? agents.filter { $0.state == .waiting && !withYou($0) }.count : 0
}

/// One short line under the time: "api is waiting", "api, web waiting", "api +2 waiting".
func waitingLine(_ agents: [Agent]) -> String? {
    var seen = Set<String>()
    let names = agents.filter { $0.state == .waiting }.map(\.name).filter { seen.insert($0).inserted }
    switch names.count {
    case 0: return nil
    case 1: return "\(names[0]) is waiting"
    case 2: return "\(names[0]), \(names[1]) waiting"
    default: return "\(names[0]) +\(names.count - 1) waiting"
    }
}

/// For agents_status and the menu: "api: waiting on you for 6 min (Claude needs your permission to use Bash)".
func agentStatusText(_ a: Agent, now: Date, withYou: Bool) -> String {
    let m = max(0, Int(now.timeIntervalSince(a.since) / 60))
    var s = a.name
    switch a.state {
    case .working: s += m < 1 ? ": working, just started" : ": working for \(hoursText(m))"
    case .waiting: s += ": waiting on you" + (m < 1 ? "" : " for \(hoursText(m))") + (a.message.map { " (\($0))" } ?? "")
    case .done: s += ": finished its turn" + (m < 1 ? " just now" : " \(hoursText(m)) ago")
    case .ended: s += ": ended"
    }
    if withYou { s += ", part of the focus block" }
    if a.turnsToday > 0 { s += ". Today: \(a.turnsToday) turn\(a.turnsToday == 1 ? "" : "s") finished" }
    return s
}

// MARK: questions.jsonl (ask_human)

/// A question asked, or its answer: both are appended, so the server and the app never rewrite each other's lines.
struct QuestionLine: Codable, Equatable {
    var time: Date
    var id: String
    var folder: String
    var name: String
    var question: String?
    var urgency: String?               // "now" or "at_break"
    var answer: String?                // "approved" or "dismissed"
}

enum QuestionStatus: String { case waiting, approved, dismissed }

struct Question: Equatable {
    var id: String, folder: String, name: String, text: String
    var urgency: String
    var asked: Date
    var status = QuestionStatus.waiting
}

/// Questions in the order asked, each with its first answer.
func foldQuestions(_ lines: [QuestionLine]) -> [Question] {
    var out: [Question] = [], at: [String: Int] = [:]
    for l in lines {
        if let q = l.question, at[l.id] == nil {
            at[l.id] = out.count
            out.append(Question(id: l.id, folder: l.folder, name: l.name, text: q, urgency: l.urgency == "now" ? "now" : "at_break", asked: l.time))
        } else if let a = l.answer.flatMap(QuestionStatus.init(rawValue:)), a != .waiting, let i = at[l.id], out[i].status == .waiting {
            out[i].status = a
        }
    }
    return out
}

/// Out of focus a question is shown at once. During focus only an urgent one from an agent that is with you.
func asksNow(urgency: String, focusing: Bool, withYou: Bool) -> Bool { !focusing || (urgency == "now" && withYou) }

// MARK: Setting up the hooks

/// "/Applications/Not A Goldfish.app/x" -> "'/Applications/Not A Goldfish.app/x'", safe for a shell.
func shellQuoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// The block for ~/.claude/settings.json: the five events, each running `command`.
func hooksJSON(command: String) -> String {
    let entry: [[String: Any]] = [["hooks": [["type": "command", "command": command]]]]
    let obj: [String: Any] = ["hooks": Dictionary(uniqueKeysWithValues: agentEvents.map { ($0, entry) })]
    guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
    return String(decoding: d, as: UTF8.self)
}
