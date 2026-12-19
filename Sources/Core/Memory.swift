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

/// A session ending (or stopping for a break): how, and the focus minutes the timer adds to it.
func closeSession(_ s: Session, _ how: Outcome, spent: Int, at: Date) -> Session {
    var s = s; s.outcome = how; s.spent += spent; s.ended = at; return s
}

/// A session its task carries on: `more` minutes planned on top, and `unspent` minutes taken back because the timer holds them
/// again (after a break with time left, the timer's elapsed time includes the focus time from before the break).
func reopenSession(_ s: Session, more: Int, unspent: Int) -> Session {
    var s = s; s.outcome = .open; s.ended = nil; s.planned += more; s.spent = max(0, s.spent - unspent); return s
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

/// Whether a path is a document worth reopening. A plain folder is not: terminals and editors report the folder they work in,
/// and opening that only pops up a Finder window. Documents that are folders inside (packages, such as .pages) are fine.
func worthReopening(exists: Bool, folder: Bool, package: Bool) -> Bool { exists && (!folder || package) }

/// Tabs and files from the snapshot that are not open now.
func missing(_ snap: Snapshot, openURLs: Set<String>, openFiles: Set<String>) -> (tabs: [Tab], files: [String]) {
    func key(_ u: String) -> String { u.lowercased().replacingOccurrences(of: #"[#/]+$"#, with: "", options: .regularExpression) }
    let open = Set(openURLs.map(key))
    return (snap.tabs.filter { !open.contains(key($0.url)) }, snap.files.filter { !openFiles.contains($0) })
}

// MARK: Drifting

/// The distraction list a new install starts with. Editable in Settings.
let defaultDistractions = ["youtube.com", "instagram.com", "reddit.com", "netflix.com", "facebook.com", "twitter.com", "x.com",
                           "primevideo.com", "hotstar.com", "tiktok.com", "twitch.tv"]

private let siteNames = ["youtube.com": "YouTube", "instagram.com": "Instagram", "reddit.com": "Reddit", "netflix.com": "Netflix",
                         "facebook.com": "Facebook", "twitter.com": "Twitter", "x.com": "X", "primevideo.com": "Prime Video",
                         "hotstar.com": "Hotstar", "tiktok.com": "TikTok", "twitch.tv": "Twitch"]

/// "youtube.com" -> "YouTube". Sites it has no name for keep their host.
func siteName(_ host: String) -> String { siteNames[host] ?? host }

/// The task names it ("Edit YouTube video"), so being there is the work.
private func mentions(_ task: String, _ name: String) -> Bool {
    let low = task.lowercased(), n = name.lowercased()
    let words = low.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    if n.contains(" ") { return low.contains(n) || words.contains(n.replacingOccurrences(of: " ", with: "")) }
    return words.contains(n) || words.contains(String(n.split(separator: ".").first ?? ""))
}

/// The distraction the front window is on, by the page's host or the app's exact name, unless the task is about it.
/// An entry with a dot is a site ("youtube.com" also covers "m.youtube.com"); one without is an app name ("Steam").
func distraction(host: String?, app: String, task: String, list: [String]) -> String? {
    let h = host.map(hostOf) ?? ""
    for raw in list {
        let e = raw.trimmingCharacters(in: .whitespaces)
        guard !e.isEmpty else { continue }
        let name: String
        if e.contains(".") {
            let site = hostOf(e)
            guard !h.isEmpty, !site.isEmpty, h == site || h.hasSuffix("." + site) else { continue }
            name = siteName(site)
        } else {
            guard !app.isEmpty, app.caseInsensitiveCompare(e) == .orderedSame else { continue }
            name = app
        }
        return mentions(task, name) ? nil : name
    }
    return nil
}

// MARK: Task names that converge

/// Distinct past task names, best first: used often and lately. Each keeps its latest spelling.
func rankedTaskNames(_ sessions: [Session], now: Date) -> [String] {
    var score: [String: Double] = [:], name: [String: String] = [:], last: [String: Date] = [:]
    for s in sessions {
        let k = s.task.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !k.isEmpty else { continue }
        let days = max(0, now.timeIntervalSince(s.started) / 86400)
        score[k, default: 0] += 1 / (1 + days / 7)
        if s.started >= last[k] ?? .distantPast { last[k] = s.started; name[k] = s.task.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    return score.keys.sorted { a, b in
        score[a]! != score[b]! ? score[a]! > score[b]! : (last[a]!, a) > (last[b]!, b)
    }.compactMap { name[$0] }
}

/// A past name offered while typing. `rest` is the inline completion when the name starts with what was typed;
/// nil when it matched by words instead ("report" -> "Write report").
struct TaskCompletion: Equatable { var name: String; var rest: String? }

func completeTask(_ typed: String, from ranked: [String]) -> TaskCompletion? {
    let t = typed.trimmingCharacters(in: .whitespaces)
    guard t.count >= 2, parseEntry(typed).minutes == nil, !typed.hasPrefix(" ") else { return nil }
    let others = ranked.filter { !sameTaskName($0, typed) }
    if let n = others.first(where: { $0.range(of: typed, options: [.caseInsensitive, .anchored]) != nil }),
       let r = n.range(of: typed, options: [.caseInsensitive, .anchored]) {
        return TaskCompletion(name: n, rest: String(n[r.upperBound...]))
    }
    // Every word typed starts a word of the name, in any order.
    let parts = t.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    guard t.count >= 3, !parts.isEmpty else { return nil }
    let hit = others.first { n in
        let words = n.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return parts.allSatisfy { p in words.contains { $0.hasPrefix(p) } }
    }
    return hit.map { TaskCompletion(name: $0, rest: nil) }
}

// MARK: Daily recap

struct Recap: Equatable {
    var focused = 0                                    // minutes
    var done: [(task: String, minutes: Int)] = []
    var unfinished: [String] = []
    var parked: [String] = []
    var drifts: [(what: String, minutes: Int)] = []
    var agents: String?                                // agentsDayText, added by whoever has the agents log
    var isEmpty: Bool { focused == 0 && parked.isEmpty }
    static func == (a: Recap, b: Recap) -> Bool {
        a.focused == b.focused && a.done.map(\.task) == b.done.map(\.task) && a.done.map(\.minutes) == b.done.map(\.minutes)
            && a.unfinished == b.unfinished && a.parked == b.parked && a.drifts.map(\.what) == b.drifts.map(\.what) && a.agents == b.agents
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
    if let a = r.agents { out.append(a) }
    return out.joined(separator: "\n")
}

extension String { func ifEmpty(_ other: String) -> String { isEmpty ? other : self } }
