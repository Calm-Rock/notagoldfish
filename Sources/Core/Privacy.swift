import Foundation

// Who may do what, and what is never kept: links, assistants, the never record list, private windows, forgetting.

// MARK: onetask:// links

enum LinkGate: Equatable { case act, confirm, ignore }

/// What a link may do. With this install's token it acts. Without one it could come from any web page or app,
/// so only what the Siri shortcuts use, and what merely opens a window, still acts on its own.
func linkGate(_ host: String, trusted: Bool) -> LinkGate {
    if trusted { return .act }
    switch host {
    case "recap", "insights": return .act                                               // read only
    case "start", "say", "listen", "done", "pause", "resume", "more", "break": return .act   // scripts/shortcuts.py
    case "begin", "later", "cancel": return .confirm
    default: return .ignore
    }
}

/// A sentence from a link without the token must not replace the task on now or park a note without being asked.
func needsConfirm(_ c: Command, active: Bool) -> Bool {
    switch c {
    case .start: return active
    case .later: return true
    default: return false
    }
}

// MARK: Assistants (the MCP server)

/// A focus task is on, running or paused, so starting another would replace it.
func taskRunning(_ c: TimerCore, now: Date) -> Bool {
    c.kind == .focus && (c.phase == .paused || (c.phase == .running && c.remaining(now: now) > 0))
}

/// Why a command would change nothing right now. Nil when it would act.
func noOpReason(_ command: String, _ c: TimerCore, now: Date) -> String? {
    switch (command, c.phase) {
    case ("done", .idle), ("cancel", .idle), ("add", .idle), ("less", .idle), ("pause", .idle), ("resume", .idle), ("break", .idle):
        return "No timer is running, so nothing changed."
    case ("pause", .paused): return "\(c.task) is already paused."
    case ("pause", .finished), ("less", .finished): return "Time is already up on \(c.task). Finish it, add time or take a break."
    case ("resume", .running), ("resume", .finished): return "\(c.task) is not paused, so there is nothing to resume."
    case ("less", _) where c.remaining(now: now) <= 60: return "A minute or less is left on \(c.task), so no time was removed."
    case ("break", _) where c.kind == .rest: return "Already on a break."
    default: return nil
    }
}

let hiddenDetails = "Tabs and files are hidden (turn on Share tabs and files with assistants in Settings, Memory)"

/// Where a task was left, as an assistant may see it. Without sharing: app names and counts, never URLs,
/// page titles, window titles or file paths.
func placeLines(_ snap: Snapshot, share: Bool) -> [String] {
    var out: [String] = []
    if share, let l = snap.last { out.append("Last: \(l)") }
    if !snap.apps.isEmpty { out.append("Apps: " + snap.apps.map(\.name).joined(separator: ", ")) }
    guard share else { return out + ["Tabs: \(snap.tabs.count), files: \(snap.files.count)", hiddenDetails] }
    return out + snap.tabs.map { "Tab: \($0.title) <\($0.url)>" } + snap.files.map { "File: \($0)" }
}

// MARK: Never record

/// "bank.com, Messages ,," -> ["bank.com", "Messages"]
func neverList(_ text: String) -> [String] {
    var seen = Set<String>()
    return text.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
}

/// "https://www.Bank.com:443/login" -> "bank.com". Entries are typed by hand, so be forgiving.
func hostOf(_ s: String) -> String {
    var h = s.lowercased().trimmingCharacters(in: .whitespaces)
    if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
    h = String(h.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
    if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
    if let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
    return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
}

private func entries(_ list: [String]) -> [String] { list.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }

/// The host is on the list, or is a subdomain of a host on it.
func neverRecords(url: String, _ list: [String]) -> Bool {
    let h = hostOf(url)
    guard !h.isEmpty else { return false }
    return entries(list).map(hostOf).contains { !$0.isEmpty && (h == $0 || h.hasSuffix("." + $0)) }
}

/// The app's name or identifier is on the list.
func neverRecords(app name: String, id: String = "", _ list: [String]) -> Bool {
    let n = name.lowercased(), i = id.lowercased()
    return entries(list).contains { $0 == n || $0 == i }
}

/// An entry of three letters or more appears in the path.
func neverRecords(file path: String, _ list: [String]) -> Bool {
    let p = path.lowercased()
    return entries(list).contains { $0.count >= 3 && p.contains($0) }
}

/// A snapshot without anything on the never record list. The "last window" line goes too when it names
/// a listed app, a dropped tab or a listed word.
func scrub(_ snap: Snapshot, never list: [String]) -> Snapshot {
    guard !entries(list).isEmpty else { return snap }
    var out = snap
    let hiddenApps = snap.apps.filter { neverRecords(app: $0.name, id: $0.id, list) }
    let hiddenIDs = Set(hiddenApps.map(\.id))
    let gone = snap.tabs.filter { hiddenIDs.contains($0.browser) || neverRecords(app: "", id: $0.browser, list) || neverRecords(url: $0.url, list) }
    out.apps.removeAll { hiddenApps.contains($0) }
    out.tabs.removeAll { gone.contains($0) }
    out.files.removeAll { neverRecords(file: $0, list) }
    if let l = snap.last {
        let low = l.lowercased()
        if hiddenApps.contains(where: { l.hasPrefix($0.name + ":") }) || gone.contains(where: { !$0.title.isEmpty && l.contains($0.title) })
            || entries(list).contains(where: { $0.count >= 3 && low.contains($0) }) { out.last = nil }
    }
    return out
}

/// Window titles of private browsing: Firefox and Safari say "Private Browsing", Chrome "(Incognito)", Edge "InPrivate".
func privateWindow(_ title: String) -> Bool {
    ["Private Browsing", "(Incognito)", "InPrivate"].contains { title.contains($0) }
}

// MARK: Forgetting

private func nameKey(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
func sameTaskName(_ a: String, _ b: String) -> Bool { nameKey(a) == nameKey(b) }

/// The most recent distinct task names, newest first.
func recentTaskNames(_ sessions: [Session], limit: Int = 12) -> [String] {
    var seen = Set<String>(), out: [String] = []
    for s in sessions.reversed() where seen.insert(nameKey(s.task)).inserted {
        out.append(s.task)
        if out.count == limit { break }
    }
    return out
}

/// Every session of this exact task removed: its snapshots go with it, and estimates are worked out from sessions.
func forgetting(_ task: String, in sessions: [Session]) -> [Session] { sessions.filter { !sameTaskName($0.task, task) } }

/// history.csv ("finished_at,minutes,task") without the rows of one task. The heading stays.
func csvForgetting(_ task: String, in csv: String) -> String {
    let lines = csv.split(separator: "\n").enumerated().filter { n, line in
        let parts = line.split(separator: ",", maxSplits: 2).map(String.init)
        guard n > 0, parts.count == 3 else { return true }
        var t = parts[2]
        if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"") }
        return !sameTaskName(t, task)
    }
    return lines.map { String($0.element) }.joined(separator: "\n") + "\n"
}
