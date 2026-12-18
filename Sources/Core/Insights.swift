import Foundation

// Insights: what the memory says about how you work. Pure, so it can be tested and shared with the MCP server.
// Everything is computed from memory.json on this Mac; nothing is tracked beyond what the sessions already hold.

/// The same task said different ways: "Writing the reports" and "write report" share a key.
func taskKey(_ task: String) -> String { taskWords(task).sorted().joined(separator: " ").ifEmpty(task.lowercased()) }

struct DayBar: Equatable { var day: Date; var minutes: Int }
struct HourCell: Equatable { var done = 0; var other = 0 }          // sessions started in that hour
struct Estimate: Equatable { var task: String; var count: Int; var planned: Int; var spent: Int
    var ratio: Double { planned > 0 ? Double(spent) / Double(planned) : 1 } }
struct DriftTotal: Equatable { var what: String; var minutes: Int }
struct Comeback: Equatable { var task: String; var days: Int; var minutes: Int; var last: Date; var planned: Int }

struct Insights: Equatable {
    var days: [DayBar] = []                 // 14 days, oldest first, today last
    var thisWeek = 0, lastWeek = 0          // minutes: the last 7 days and the 7 before
    var hours = Array(repeating: HourCell(), count: 24)      // last 30 days
    var estimates: [Estimate] = []          // last 60 days, most used first
    var drifts: [DriftTotal] = []           // last 7 days
    var driftThisWeek = 0, driftLastWeek = 0
    var outcomes: [Outcome: Int] = [:]      // last 7 days
    var comebacks: [Comeback] = []          // open tasks that keep returning, last 30 days
    var switchesToday = 0, switchesThisWeek = 0, activeDays = 0
    var parked = 0, parkedStarted = 0       // last 30 days
    var agents: String?                     // agentsWeekText, added by whoever has the agents log

    var finishRate: Double? {
        let ended = [Outcome.done, .stopped, .switched, .rested].reduce(0) { $0 + (outcomes[$1] ?? 0) }
        return ended >= 3 ? Double(outcomes[.done] ?? 0) / Double(ended) : nil
    }
    var switchesPerDay: Double { activeDays > 0 ? Double(switchesThisWeek) / Double(activeDays) : 0 }
    var bestDay: DayBar? { days.suffix(7).max { $0.minutes < $1.minutes }.flatMap { $0.minutes > 0 ? $0 : nil } }
    var doneThisWeek: Int { outcomes[.done] ?? 0 }
}

func insights(_ sessions: [Session], now: Date, calendar: Calendar = .current) -> Insights {
    var r = Insights()
    let today = calendar.startOfDay(for: now)
    func daysAgo(_ d: Date) -> Int { calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: today).day ?? 999 }
    let recent = sessions.filter { daysAgo($0.started) >= 0 && daysAgo($0.started) < 60 }

    // 1. Focus by day and week
    r.days = (0..<14).reversed().map { DayBar(day: calendar.date(byAdding: .day, value: -$0, to: today)!, minutes: 0) }
    for s in recent where daysAgo(s.started) < 14 { r.days[13 - daysAgo(s.started)].minutes += s.spent }
    r.thisWeek = r.days.suffix(7).reduce(0) { $0 + $1.minutes }
    r.lastWeek = r.days.prefix(7).reduce(0) { $0 + $1.minutes }

    // 2. Best hours: when sessions get finished, and when they don't
    for s in recent where daysAgo(s.started) < 30 && s.outcome != .open {
        let h = calendar.component(.hour, from: s.started)
        if s.finished { r.hours[h].done += 1 } else if s.outcome != .rested { r.hours[h].other += 1 }
    }

    // 3. Estimate accuracy: planned against what finished sessions really took
    var groups: [String: [Session]] = [:], order: [String] = []
    for s in recent where s.finished && s.planned > 0 && s.spent > 0 {
        let k = taskKey(s.task)
        if groups[k] == nil { order.append(k) }
        groups[k, default: []].append(s)
    }
    r.estimates = order.compactMap { k in
        let g = groups[k]!
        guard g.count >= 3 else { return nil }
        return Estimate(task: g.last!.task, count: g.count, planned: median(g.map(\.planned)), spent: median(g.map(\.spent)))
    }.sorted { $0.count > $1.count }

    // 4 to 7. This week: drifts, how sessions ended, switching
    let week = recent.filter { daysAgo($0.started) < 7 }
    var drift: [String: Int] = [:]
    for d in week.flatMap(\.drifts) { drift[d.what, default: 0] += d.minutes }
    r.drifts = drift.map { DriftTotal(what: $0.key, minutes: $0.value) }.sorted { ($0.minutes, $1.what) > ($1.minutes, $0.what) }
    r.driftThisWeek = drift.values.reduce(0, +)
    r.driftLastWeek = recent.filter { (7..<14).contains(daysAgo($0.started)) }.flatMap(\.drifts).reduce(0) { $0 + $1.minutes }
    for s in week where s.outcome != .open { r.outcomes[s.outcome, default: 0] += 1 }
    r.switchesThisWeek = week.filter { $0.outcome == .switched }.count
    r.switchesToday = week.filter { $0.outcome == .switched && daysAgo($0.started) == 0 }.count
    r.activeDays = Set(week.map { daysAgo($0.started) }).count

    // 6. Tasks that keep coming back: worked on across days since they were last finished
    var spans: [String: (task: String, days: Set<Int>, minutes: Int, last: Date, planned: Int)] = [:]
    for s in recent.sorted(by: { $0.started < $1.started }) where daysAgo(s.started) < 30 {
        let k = taskKey(s.task)
        if s.finished { spans[k] = nil; continue }          // finished: the count starts again
        var v = spans[k] ?? (s.task, [], 0, s.started, s.planned)
        v.days.insert(daysAgo(s.started)); v.minutes += s.spent
        v.last = s.started; v.task = s.task; v.planned = s.planned
        spans[k] = v
    }
    r.comebacks = spans.values.filter { $0.days.count >= 2 }
        .map { Comeback(task: $0.task, days: $0.days.count, minutes: $0.minutes, last: $0.last, planned: $0.planned) }
        .sorted { ($0.days, $0.minutes) > ($1.days, $1.minutes) }

    // 8. Parked thoughts: how many later became a task of their own
    let month = recent.filter { daysAgo($0.started) < 30 }
    for s in month {
        for note in s.parked {
            r.parked += 1
            if sessions.contains(where: { $0.started > s.started && taskSimilarity(note, $0.task) >= 0.5 }) { r.parkedStarted += 1 }
        }
    }
    return r
}

private func median(_ v: [Int]) -> Int {
    let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2] + 1) / 2
}

// MARK: Words

func hourText(_ h: Int) -> String { h % 12 == 0 ? (h == 0 ? "12 AM" : "12 PM") : "\(h % 12) \(h < 12 ? "AM" : "PM")" }

/// The two-hour window with the most finished sessions. Needs a few to say anything.
func bestHours(_ hours: [HourCell]) -> (from: Int, to: Int)? {
    guard hours.reduce(0, { $0 + $1.done }) >= 4 else { return nil }
    let best = (0..<24).max { a, b in
        let x = hours[a].done + hours[(a + 1) % 24].done, y = hours[b].done + hours[(b + 1) % 24].done
        return x != y ? x < y : a > b
    }!
    return hours[best].done + hours[(best + 1) % 24].done >= 2 ? (best, (best + 2) % 24) : nil
}

func bestHoursText(_ hours: [HourCell]) -> String? {
    bestHours(hours).map { "Your finished sessions cluster \(hourText($0.from)) to \(hourText($0.to))." }
}

func estimateText(_ e: Estimate) -> String {
    let pct = Int(((e.ratio - 1) * 100).rounded())
    if abs(pct) < 15 { return "\(e.task): on target (about \(e.spent) min)" }
    return "\(e.task): runs \(abs(pct))% \(pct > 0 ? "over" : "under") (plan \(e.planned), takes \(e.spent))"
}

func changeText(_ now: Int, _ before: Int) -> String {
    guard before > 0 else { return now > 0 ? "first week on record" : "" }
    let pct = Int(((Double(now) / Double(before) - 1) * 100).rounded())
    return pct == 0 ? "same as last week" : "\(abs(pct))% \(pct > 0 ? "more" : "less") than last week"
}

/// One plain suggestion for next week, from the strongest signal in the numbers.
func advice(_ i: Insights) -> String {
    if let c = i.comebacks.first, c.days >= 3 {
        return "\(c.task) has come back on \(c.days) days. Give it one long block first thing tomorrow."
    }
    if let rate = i.finishRate, rate < 0.5 {
        return "Fewer than half your sessions finished. Try plans about a third shorter."
    }
    if let e = i.estimates.first(where: { $0.ratio >= 1.3 }) {
        return "\(e.task) runs over. Plan \(e.spent) min next time, not \(e.planned)."
    }
    if let d = i.drifts.first, d.minutes >= 30 {
        return "\(d.what) took \(hoursText(d.minutes)) of focus time. Close it before you start."
    }
    if let b = bestHours(i.hours) {
        return "Keep \(hourText(b.from)) to \(hourText(b.to)) for the hardest task. That's when you finish."
    }
    return i.thisWeek > 0 ? "Steady week. Keep the same rhythm." : "A quiet week. Start with one 25 minute task."
}

func weeklyText(_ i: Insights) -> String {
    var out = ["This week: \(hoursText(i.thisWeek)) focused" + (changeText(i.thisWeek, i.lastWeek).isEmpty ? "" : ", \(changeText(i.thisWeek, i.lastWeek))")]
    out.append("\(i.doneThisWeek) finished, \(i.activeDays) active day\(i.activeDays == 1 ? "" : "s")")
    if let r = i.finishRate { out.append("Finish rate: \(Int((r * 100).rounded()))%") }
    if let b = bestHoursText(i.hours) { out.append(b) }
    if let d = i.drifts.first { out.append("Drifted most to: \(d.what) (\(hoursText(d.minutes)))") }
    if let c = i.comebacks.first { out.append("Still open: \(c.task) (\(c.days) days, \(hoursText(c.minutes)))") }
    if let a = i.agents { out.append(a) }
    out.append("Next week: " + advice(i))
    return out.joined(separator: "\n")
}
