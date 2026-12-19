import AppKit

/// The coding agents around the focus block. `goldfish-mcp hook` appends Claude Code's events to agents.jsonl and
/// ask_human appends to questions.jsonl; both poke the app with onetask://agent. This reads them, decides when to ping
/// (during focus only agents that are with you get through), and keeps the rest for the break.
/// It never touches an agent's terminal: it only decides when to tell the human, and remembers.
@MainActor
final class AgentDesk {
    static var agentsURL: URL { Model.dataDir.appendingPathComponent("agents.jsonl") }
    static var questionsURL: URL { Model.dataDir.appendingPathComponent("questions.jsonl") }

    private let model: Model
    private(set) var lines: [AgentLine] = []
    private(set) var agents: [Agent] = []
    private(set) var questions: [Question] = []
    private var nudged = Set<String>(), seen = Set<String>()
    private var readAgents: Date?, readQuestions: Date?
    private var started = false
    private var tick: Timer?

    /// The focus block, as the app delegate last told it.
    private(set) var focusing = false
    private(set) var blockStart: Date?
    /// The focus task the "With me" marks belong to. Kept through its breaks.
    private(set) var task = ""
    private(set) var marked: [String] = []
    /// Start of what the break card covers. Nil once the card has been shown.
    var since: Date?

    var bubble: ((String, Agent) -> Void)?
    var ask: ((Question) -> Void)?
    var marksChanged: (() -> Void)?

    init(model: Model) { self.model = model }

    /// Picks up the block and marks the app left in state.json, when the same task is still on.
    func restore(_ s: StateFile, current: TimerCore) {
        guard focusBlockOn(s.timer), focusBlockOn(current), s.timer.task == current.task else { return }
        task = current.task; marked = s.withYou; focusing = true
        blockStart = s.blockStart ?? Date().addingTimeInterval(-current.elapsed(now: Date()))
        since = blockStart
    }

    /// Reads what came in while the app was closed, quietly, then checks again every 20 seconds.
    func start() {
        refresh(force: true)
        tick = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh(force: false) } }
    }

    /// A poke from the hook or the MCP server.
    func reload() { refresh(force: true) }

    private static func modified(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date }

    private func refresh(force: Bool) {
        let now = Date(), first = !started
        started = true
        let a = Self.modified(Self.agentsURL), q = Self.modified(Self.questionsURL)
        if force || a != readAgents { readAgents = a; lines = decodeLines(readText(Self.agentsURL), as: AgentLine.self) }
        if force || q != readQuestions { readQuestions = q; questions = foldQuestions(decodeLines(readText(Self.questionsURL), as: QuestionLine.self)) }
        let before = agents
        agents = agentStates(lines, now: now)
        // At launch nothing is news: what is waiting shows on the ring and in the menu, not in a bubble.
        if !first {
            for n in agentNudges(before: before, after: agents, focusing: focusing, withYou: { self.withYou($0) }, nudged: &nudged, now: now) {
                bubble?(n.text, n.agent)
            }
        }
        for q in questions where q.status == .waiting && seen.insert(q.id).inserted {
            // ask_human opens a closed app, so a question from the last two minutes is still news at launch.
            if (!first || now.timeIntervalSince(q.asked) < 120), showsNow(q) { ask?(q) }
        }
        publish()
    }

    private func publish() {
        let dot = backgroundWaiting(agents, focusing: focusing, withYou: { self.withYou($0) }), line = waitingLine(agents)
        if model.agentDot != dot { model.agentDot = dot }
        if model.agentLine != line { model.agentLine = line }
    }

    func withYou(_ a: Agent) -> Bool {
        agentWithYou(folder: a.folder, name: a.name, lastPrompt: a.lastPrompt, task: task, blockStart: blockStart, marked: marked)
    }

    private func showsNow(_ q: Question) -> Bool {
        let mine = agents.filter { $0.folder == q.folder }
        let with = agentWithYou(folder: q.folder, name: q.name, lastPrompt: mine.compactMap(\.lastPrompt).max(), task: task, blockStart: blockStart, marked: marked)
        return asksNow(urgency: q.urgency, focusing: focusing, withYou: with)
    }

    // MARK: The focus block

    /// Call whenever the timer changes. A new focus block opens the "typed to it" window; a different task drops the marks.
    func focus(_ on: Bool, task newTask: String) {
        let now = Date()
        if on {
            let other = !sameTaskName(newTask, task)
            if other { task = newTask; if !marked.isEmpty { marked = []; marksChanged?() } }
            if !focusing || other { blockStart = now }
            if since == nil { since = now }
        } else { blockStart = nil }
        focusing = on
        publish()
    }

    /// The task got a new name: the same block, with its start and its "With me" marks.
    func renamed(_ old: String, to new: String) {
        guard sameTaskName(task, old) else { return }
        task = new
        publish()
    }

    /// "With me": this folder's pings come through for the rest of this task.
    func mark(_ folder: String) {
        guard !marked.contains(folder) else { return }
        marked.append(folder)
        marksChanged?()
        publish()
    }

    func answer(_ q: Question, approve: Bool) {
        let line = QuestionLine(time: Date(), id: q.id, folder: q.folder, name: q.name, answer: approve ? QuestionStatus.approved.rawValue : QuestionStatus.dismissed.rawValue)
        if let d = encodeLine(line) { appendLine(d, to: Self.questionsURL) }
        refresh(force: true)
    }

    // MARK: For the break and the recap

    /// Since the last break card (or the last hour): agents that waited or finished, and questions still open today.
    func summary() -> (agents: [AgentActivity], questions: [Question]) {
        let now = Date()
        let acts = agentActivity(lines, from: since ?? now.addingTimeInterval(-3600), to: now, now: now).filter { $0.waited >= 30 || $0.turns > 0 }
        let open = questions.filter { $0.status == .waiting && now.timeIntervalSince($0.asked) < 16 * 3600 }
        return (Array(acts.prefix(5)), Array(open.suffix(4)))
    }

    func dayText() -> String? { agentsDayText(lines, now: Date()) }
    func weekText() -> String? { agentsWeekText(lines, now: Date()) }

    /// Brings the app the agent's terminal runs in forward, or the first terminal that is open.
    static func bringForward(_ app: String?) {
        let ids = [app].compactMap { $0 } + ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                                            "com.github.wez.wezterm", "net.kovidgoyal.kitty", "org.alacritty"]
        for id in ids {
            guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first, let url = running.bundleURL else { continue }
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: c, completionHandler: nil)
            return
        }
    }
}
