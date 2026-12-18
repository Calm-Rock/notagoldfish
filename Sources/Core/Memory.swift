import Foundation

// The goldfish's memory: every focus session, where it left off, what was parked and what pulled you away.
// Everything here is pure so it can be tested; reading the screen and saving to disk live in the app.

struct AppRef: Codable, Equatable, Hashable { var id: String; var name: String }
struct Tab: Codable, Equatable, Hashable { var browser: String; var title: String; var url: String }

/// What was open for a task when it stopped.
struct Snapshot: Codable, Equatable {
    var apps: [AppRef] = []
    var tabs: [Tab] = []
    var files: [String] = []          // file paths
    var last: String?                 // "Firefox: Q3 report - Google Docs"
    var isEmpty: Bool { apps.isEmpty && tabs.isEmpty && files.isEmpty }
}

enum Outcome: String, Codable { case open, done, stopped, switched, rested }

struct Drift: Codable, Equatable { var at: Date; var what: String; var minutes: Int }

struct Session: Codable, Equatable, Identifiable {
    var id = UUID()
    var task: String
    var started: Date
    var ended: Date?
    var planned: Int                  // minutes chosen at the start
    var spent = 0                     // focused minutes, pauses and overtime excluded
    var outcome = Outcome.open
    var snapshot: Snapshot?
    var parked: [String] = []
    var drifts: [Drift] = []
    var finished: Bool { outcome == .done }
}

// MARK: Matching tasks

private let stopWords: Set<String> = ["a", "an", "the", "my", "our", "to", "for", "of", "on", "and", "with", "in", "at", "some", "this", "that", "do", "work", "task"]

/// "Writing the reports" -> ["write", "report"]. Crude on purpose: predictable, instant, no model.
func taskWords(_ s: String) -> Set<String> {
    Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.compactMap { w -> String? in
        var w = String(w)
        guard !stopWords.contains(w) else { return nil }
        for end in ["ing", "ed", "es", "s"] where w.count > end.count + 2 && w.hasSuffix(end) { w.removeLast(end.count); break }
        if w.count > 3, w.hasSuffix("e") { w.removeLast() }     // "write" and "writ(ing)" meet
        return w
    })
}

/// 0 to 1: how much two task names share.
func taskSimilarity(_ a: String, _ b: String) -> Double {
    let x = taskWords(a), y = taskWords(b)
    guard !x.isEmpty, !y.isEmpty else { return a.lowercased() == b.lowercased() ? 1 : 0 }
    return Double(x.intersection(y).count) / Double(x.union(y).count)
}

private func median(_ v: [Int]) -> Int {
    let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2] + 1) / 2
}

// MARK: Honest estimates

struct Usual: Equatable { var minutes: Int; var count: Int }

/// How long tasks like this really take you, from finished sessions in the last 90 days. Needs three to say anything.
/// `like` can add a smarter similarity (the app uses Apple's on-device sentence embedding when it has one).
func usualMinutes(for task: String, in sessions: [Session], now: Date,
                  like: (String, String) -> Double = taskSimilarity) -> Usual? {
    let recent = sessions.filter { $0.finished && $0.spent >= 3 && now.timeIntervalSince($0.started) < 90 * 86400 }
    let same = recent.filter { like(task, $0.task) >= 0.5 }.suffix(12)
    guard same.count >= 3 else { return nil }
    return Usual(minutes: median(same.map(\.spent)), count: same.count)
}

/// Only speaks up when the difference is worth it: five minutes and a quarter of the plan.
func estimateNote(chosen: Int, usual: Usual?) -> String? {
    guard let u = usual, abs(u.minutes - chosen) >= max(5, chosen / 4) else { return nil }
    return "Tasks like this usually take you \(u.minutes) min"
}

// MARK: Where was I

/// The most recent session of this task that left something to come back to.
func lastPlace(for task: String, in sessions: [Session], now: Date) -> Session? {
    sessions.last { s in
        s.snapshot.map { !$0.isEmpty } == true && now.timeIntervalSince(s.started) < 30 * 86400 && taskSimilarity(task, s.task) >= 0.75
    }
}

/// Tabs and files from the snapshot that are not open now.
func missing(_ snap: Snapshot, openURLs: Set<String>, openFiles: Set<String>) -> (tabs: [Tab], files: [String]) {
    func key(_ u: String) -> String { u.lowercased().replacingOccurrences(of: #"[#/]+$"#, with: "", options: .regularExpression) }
    let open = Set(openURLs.map(key))
    return (snap.tabs.filter { !open.contains(key($0.url)) }, snap.files.filter { !openFiles.contains($0) })
}

// MARK: Drifting

private let distractions = ["YouTube", "Instagram", "Reddit", "Netflix", "Facebook", "Twitter", "/ X", "Prime Video", "Hotstar", "TikTok", "Twitch"]

/// The distracting site a window title belongs to, unless the task itself is about it ("Edit YouTube video").
func distraction(inTitle title: String, task: String) -> String? {
    guard let hit = distractions.first(where: { title.range(of: $0, options: .caseInsensitive) != nil }) else { return nil }
    let name = hit == "/ X" ? "X" : hit
    return task.range(of: name, options: .caseInsensitive) == nil ? name : nil
}

// MARK: Daily recap

struct Recap: Equatable {
    var focused = 0                                    // minutes
    var done: [(task: String, minutes: Int)] = []
    var unfinished: [String] = []
    var parked: [String] = []
    var drifts: [(what: String, minutes: Int)] = []
    var isEmpty: Bool { focused == 0 && parked.isEmpty }
    static func == (a: Recap, b: Recap) -> Bool {
        a.focused == b.focused && a.done.map(\.task) == b.done.map(\.task) && a.done.map(\.minutes) == b.done.map(\.minutes)
            && a.unfinished == b.unfinished && a.parked == b.parked && a.drifts.map(\.what) == b.drifts.map(\.what)
    }
}

func recap(_ sessions: [Session], day: Date, calendar: Calendar = .current) -> Recap {
    let today = sessions.filter { calendar.isDate($0.started, inSameDayAs: day) }
    var r = Recap()
    r.focused = today.reduce(0) { $0 + $1.spent }
    var order: [String] = [], minutes: [String: Int] = [:], name: [String: String] = [:], done: Set<String> = []
    for s in today {
        let k = taskWords(s.task).sorted().joined(separator: " ").ifEmpty(s.task.lowercased())
        if minutes[k] == nil { order.append(k) }
        minutes[k, default: 0] += s.spent
        name[k] = s.task
        if s.finished { done.insert(k) }
    }
    for k in order {
        if done.contains(k) { r.done.append((name[k]!, minutes[k]!)) } else { r.unfinished.append(name[k]!) }
    }
    r.parked = today.flatMap(\.parked)
    var drift: [String: Int] = [:]
    for d in today.flatMap(\.drifts) { drift[d.what, default: 0] += d.minutes }
    r.drifts = drift.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    return r
}

func hoursText(_ m: Int) -> String { m >= 60 ? (m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m") : "\(m) min" }

func recapText(_ r: Recap, day: String) -> String {
    var out = ["\(day): \(hoursText(r.focused)) focused"]
    if !r.done.isEmpty { out.append("Done: " + r.done.map { "\($0.task) (\(hoursText($0.minutes)))" }.joined(separator: ", ")) }
    if !r.unfinished.isEmpty { out.append("Unfinished: " + r.unfinished.joined(separator: ", ")) }
    if !r.parked.isEmpty { out.append("Parked: " + r.parked.joined(separator: "; ")) }
    if let d = r.drifts.first { out.append("Drifted most to: \(d.what) (\(d.minutes) min)") }
    return out.joined(separator: "\n")
}

extension String { func ifEmpty(_ other: String) -> String { isEmpty ? other : self } }
