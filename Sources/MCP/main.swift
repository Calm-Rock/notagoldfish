import Foundation

// goldfish-mcp: a Model Context Protocol server for Not A Goldfish.
// Speaks JSON-RPC over stdin and stdout. Reads the app's memory on this Mac and sends commands through
// its onetask:// links, so an assistant can start a task, check the timer or ask how the week went.
// Nothing goes over the network.

let version = "1.0.0"
let dataDir: URL = {
    if let d = ProcessInfo.processInfo.environment["GOLDFISH_DATA"] { return URL(fileURLWithPath: d) }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        .appendingPathComponent(ProcessInfo.processInfo.environment["ONETASK_SUITE"] ?? "OneTask")
}()
let stateURL = dataDir.appendingPathComponent("state.json")

// MARK: Reading the app

func loadSessions() -> [Session] {
    guard let d = try? Data(contentsOf: dataDir.appendingPathComponent("memory.json")) else { return [] }
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    var all = (try? dec.decode([Session].self, from: d)) ?? []
    // The task on now counts with the time spent so far.
    if let i = all.indices.last, all[i].outcome == .open, let c = loadState(), c.phase != .idle, c.kind == .focus, c.task == all[i].task {
        all[i].spent = Int((c.elapsed(now: Date()) / 60).rounded())
    }
    return all
}

func loadState() -> TimerCore? {
    guard let d = try? Data(contentsOf: stateURL) else { return nil }
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    return try? dec.decode(TimerCore.self, from: d)
}

func later() -> [String] {
    ((try? String(contentsOf: dataDir.appendingPathComponent("later.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}

func appRunning() -> Bool {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", "OneTask"]
    p.standardOutput = FileHandle.nullDevice
    try? p.run(); p.waitUntilExit()
    return p.terminationStatus == 0
}

func statusText() -> String {
    guard let c = loadState() else { return appRunning() ? "No timer yet." : "Not A Goldfish is not running. Starting a task opens it." }
    let notes = later()
    let parked = notes.isEmpty ? "" : "\nParked for later: \(notes.count)"
    switch c.phase {
    case .idle: return "No timer running." + parked
    case .finished: return "Time's up on \(c.task)." + parked
    case .running, .paused:
        let left = c.remaining(now: Date())
        let kind = c.kind == .focus ? "Focusing on" : "On a break:"
        return "\(kind) \(c.task)\(c.phase == .paused ? " (paused)" : "")\n\(clock(left)) left of \(Int((c.total / 60).rounded())) min, \(Int((c.elapsed(now: Date()) / 60).rounded())) min done" + parked
    }
}

// MARK: Commands, through the app's own links

func send(_ host: String, _ query: [String: String] = [:]) -> String {
    var u = URLComponents(); u.scheme = "onetask"; u.host = host
    if !query.isEmpty { u.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name } }
    guard let url = u.url else { return "Bad command." }
    let before = (try? FileManager.default.attributesOfItem(atPath: stateURL.path)[.modificationDate]) as? Date
    let wasRunning = appRunning()
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g"] + (ProcessInfo.processInfo.environment["GOLDFISH_APP"].map { ["-a", $0] } ?? []) + [url.absoluteString]   // testing: a given copy
    do { try p.run(); p.waitUntilExit() } catch { return "Could not reach Not A Goldfish: \(error.localizedDescription)" }
    // Wait for the app to write the new state (it has to launch first if it was closed).
    let deadline = Date().addingTimeInterval(wasRunning ? 2 : 8)
    while Date() < deadline {
        let now = (try? FileManager.default.attributesOfItem(atPath: stateURL.path)[.modificationDate]) as? Date
        if now != nil, now != before { break }
        Thread.sleep(forTimeInterval: 0.1)
    }
    Thread.sleep(forTimeInterval: 0.15)
    return statusText()
}

// MARK: Tools

struct Tool { let name: String; let description: String; let properties: [String: [String: Any]]; let required: [String]; let readOnly: Bool
    let run: ([String: Any]) -> (String, Bool) }

func str(_ a: [String: Any], _ k: String) -> String? { (a[k] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
func int(_ a: [String: Any], _ k: String) -> Int? { (a[k] as? Int) ?? (a[k] as? Double).map { Int($0) } ?? (a[k] as? String).flatMap { Int($0) } }
let minutesProp: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 600]

func dayName(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "EEE d MMM, HH:mm"; return f.string(from: d)
}

let tools: [Tool] = [
    Tool(name: "get_status", description: "What the timer is doing now: the task, time left, paused or not, and how many thoughts are parked.",
         properties: [:], required: [], readOnly: true) { _ in (statusText(), false) },

    Tool(name: "start_task", description: "Start focusing on a task. Replaces the task on now. If this task was worked on before, the app reopens the tabs and files it had open.",
         properties: ["task": ["type": "string", "description": "What to work on, e.g. \"Write the Q3 report\""],
                      "minutes": minutesProp.merging(["description": "How long. Leave out to use the last length. Call usual_time first for an honest number."]) { $1 }],
         required: ["task"], readOnly: false) { a in
        guard let t = str(a, "task") else { return ("A task name is needed.", true) }
        var q = ["task": t]; if let m = int(a, "minutes") { q["minutes"] = String(m) }
        return (send("begin", q), false)
    },

    Tool(name: "pause", description: "Pause the running timer.", properties: [:], required: [], readOnly: false) { _ in (send("pause"), false) },
    Tool(name: "resume", description: "Resume a paused timer.", properties: [:], required: [], readOnly: false) { _ in (send("resume"), false) },
    Tool(name: "finish_task", description: "Mark the task on now as done. Counts as finished in the memory and insights.",
         properties: [:], required: [], readOnly: false) { _ in (send("done"), false) },
    Tool(name: "cancel_task", description: "Stop the timer without marking the task done.", properties: [:], required: [], readOnly: false) { _ in (send("cancel"), false) },
    Tool(name: "take_break", description: "End the focus block and start a break.", properties: [:], required: [], readOnly: false) { _ in (send("break"), false) },
    Tool(name: "add_time", description: "Add minutes to the timer.", properties: ["minutes": minutesProp], required: [], readOnly: false) { a in
        (send("add", ["minutes": String(int(a, "minutes") ?? 5)]), false)
    },
    Tool(name: "remove_time", description: "Take minutes off the timer.", properties: ["minutes": minutesProp], required: [], readOnly: false) { a in
        (send("less", ["minutes": String(int(a, "minutes") ?? 5)]), false)
    },
    Tool(name: "park_thought", description: "Save a stray thought for later without breaking focus. It comes back at the break.",
         properties: ["note": ["type": "string", "description": "The thought, e.g. \"Pay the hosting bill\""]], required: ["note"], readOnly: false) { a in
        guard let n = str(a, "note") else { return ("A note is needed.", true) }
        _ = send("later", ["task": n])
        return ("Parked: \(n)\nParked for later: \(later().count)", false)
    },

    Tool(name: "list_parked", description: "The thoughts parked for later.", properties: [:], required: [], readOnly: true) { _ in
        let n = later(); return (n.isEmpty ? "Nothing parked." : n.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"), false)
    },

    Tool(name: "today_recap", description: "Today in short: time focused, what got done, what is unfinished, what was parked and where attention drifted.",
         properties: [:], required: [], readOnly: true) { _ in
        let r = recap(loadSessions(), day: Date())
        return (r.isEmpty ? "Nothing focused on yet today." : recapText(r, day: "Today"), false)
    },

    Tool(name: "weekly_insights", description: "The last 7 days against the 7 before: focus by day, best hours, estimate accuracy, drift, finish rate, tasks that keep coming back, switching, parked thoughts, and one suggestion.",
         properties: [:], required: [], readOnly: true) { _ in
        let i = insights(loadSessions(), now: Date())
        let f = DateFormatter(); f.dateFormat = "EEE"
        var out = [weeklyText(i), "", "Focus by day (last 7): " + i.days.suffix(7).map { "\(f.string(from: $0.day)) \(hoursText($0.minutes))" }.joined(separator: ", ")]
        if !i.estimates.isEmpty { out.append("Estimates:\n" + i.estimates.prefix(6).map { "- " + estimateText($0) }.joined(separator: "\n")) }
        if !i.drifts.isEmpty { out.append("Drift this week:\n" + i.drifts.prefix(6).map { "- \($0.what): \(hoursText($0.minutes))" }.joined(separator: "\n")) }
        if !i.comebacks.isEmpty { out.append("Keeps coming back:\n" + i.comebacks.prefix(6).map { "- \($0.task): \($0.days) days, \(hoursText($0.minutes))" }.joined(separator: "\n")) }
        out.append("Switches this week: \(i.switchesThisWeek) (today \(i.switchesToday))")
        out.append("Parked in 30 days: \(i.parked), later started: \(i.parkedStarted)")
        return (out.joined(separator: "\n"), false)
    },

    Tool(name: "where_was_i", description: "Where a task was left: the last window, open tabs and files. Leave out the task for the most recent one. Starting the task with start_task reopens them.",
         properties: ["task": ["type": "string"]], required: [], readOnly: true) { a in
        let all = loadSessions()
        guard let task = str(a, "task") ?? all.last(where: { $0.snapshot.map { !$0.isEmpty } == true })?.task,
              let s = lastPlace(for: task, in: all, now: Date()), let snap = s.snapshot else { return ("Nothing saved for that task yet.", false) }
        var out = ["\(s.task), \(dayName(s.ended ?? s.started)) (\(s.outcome.rawValue), \(s.spent) min)"]
        if let l = snap.last { out.append("Last: \(l)") }
        if !snap.apps.isEmpty { out.append("Apps: " + snap.apps.map(\.name).joined(separator: ", ")) }
        out += snap.tabs.map { "Tab: \($0.title) <\($0.url)>" }
        out += snap.files.map { "File: \($0)" }
        return (out.joined(separator: "\n"), false)
    },

    Tool(name: "usual_time", description: "How long a task like this really takes, from finished sessions in the last 90 days.",
         properties: ["task": ["type": "string"]], required: ["task"], readOnly: true) { a in
        guard let t = str(a, "task") else { return ("A task name is needed.", true) }
        guard let u = usualMinutes(for: t, in: loadSessions(), now: Date()) else { return ("Not enough history for \"\(t)\" yet (needs 3 finished sessions).", false) }
        return ("Tasks like \"\(t)\" usually take \(u.minutes) min (from \(u.count) finished sessions).", false)
    },

    Tool(name: "history", description: "Past focus sessions, newest first.",
         properties: ["days": ["type": "integer", "minimum": 1, "maximum": 90, "description": "How far back, default 7"],
                      "query": ["type": "string", "description": "Only tasks like this"]], required: [], readOnly: true) { a in
        let days = min(max(int(a, "days") ?? 7, 1), 90), q = str(a, "query")
        let list = loadSessions().filter { Date().timeIntervalSince($0.started) < Double(days) * 86400 && (q == nil || taskSimilarity(q!, $0.task) >= 0.34) }.suffix(60).reversed()
        guard !list.isEmpty else { return ("No sessions in the last \(days) days\(q.map { " like \"\($0)\"" } ?? "").", false) }
        return (list.map { "\(dayName($0.started))  \($0.task)  \($0.spent)/\($0.planned) min  \($0.outcome.rawValue)" + ($0.drifts.isEmpty ? "" : "  drift: " + $0.drifts.map { "\($0.what) \($0.minutes)m" }.joined(separator: ", ")) }.joined(separator: "\n"), false)
    },

    Tool(name: "open_insights", description: "Open the Insights window on the Mac.", properties: [:], required: [], readOnly: false) { _ in
        _ = send("insights"); return ("Opened Insights.", false)
    },
]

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
                   "instructions": "Not A Goldfish is a focus timer on this Mac with a memory. Use get_status before changing the timer, usual_time before choosing a length, and park_thought for anything the user wants to remember without switching tasks."])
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

setvbuf(stdout, nil, _IONBF, 0)
while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let d = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) else {
        if !line.isEmpty { write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]) }
        continue
    }
    if let batch = obj as? [[String: Any]] { batch.forEach(handle) } else if let m = obj as? [String: Any] { handle(m) }
}
