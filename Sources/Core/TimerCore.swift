import Foundation

enum Phase: String, Codable { case idle, running, paused, finished }
enum Kind: String, Codable { case focus, rest }

/// Pure countdown state. Every method takes `now`, so nothing here depends on ticks arriving on time:
/// the countdown stays right through sleep, App Nap and relaunches.
struct TimerCore: Codable, Equatable {
    var phase: Phase = .idle
    var kind: Kind = .focus
    var task = ""
    var total: TimeInterval = 0
    var endDate: Date?                 // running and finished
    var pausedRemaining: TimeInterval = 0

    mutating func start(task: String, seconds: TimeInterval, kind: Kind = .focus, now: Date) {
        self.task = task
        self.kind = kind
        total = seconds
        endDate = now.addingTimeInterval(seconds)
        phase = .running
    }

    func remaining(now: Date) -> TimeInterval {
        switch phase {
        case .idle: return 0
        case .paused: return pausedRemaining
        case .running, .finished: return max(0, endDate?.timeIntervalSince(now) ?? 0)
        }
    }

    func overtime(now: Date) -> TimeInterval {
        guard phase == .finished, let endDate else { return 0 }
        return max(0, now.timeIntervalSince(endDate))
    }

    /// Time actually spent, excluding pauses and never counting overtime.
    func elapsed(now: Date) -> TimeInterval { phase == .idle ? 0 : max(0, total - remaining(now: now)) }

    func fractionLeft(now: Date) -> Double { total > 0 ? min(1, remaining(now: now) / total) : 0 }

    mutating func pause(now: Date) {
        guard phase == .running else { return }
        pausedRemaining = remaining(now: now)
        endDate = nil
        phase = .paused
    }

    mutating func resume(now: Date) {
        guard phase == .paused else { return }
        endDate = now.addingTimeInterval(pausedRemaining)
        phase = .running
    }

    mutating func extend(_ seconds: TimeInterval, now: Date) {
        switch phase {
        case .idle: return
        case .running: endDate = endDate?.addingTimeInterval(seconds)
        case .paused: pausedRemaining += seconds
        case .finished:
            endDate = now.addingTimeInterval(seconds)
            phase = .running
        }
        total += seconds
    }

    /// Five minutes at a time, then one at a time near the end. Nil when under a minute is left.
    func shortenStep(now: Date) -> TimeInterval? {
        guard phase == .running || phase == .paused else { return nil }
        let left = remaining(now: now)
        return left > 300 ? 300 : left > 60 ? 60 : nil
    }

    /// Takes time off what is left; time already spent is unchanged.
    mutating func shorten(now: Date) {
        guard let step = shortenStep(now: now) else { return }
        shorten(by: step, now: now)
    }

    /// Never leaves less than a minute.
    mutating func shorten(by seconds: TimeInterval, now: Date) {
        guard phase == .running || phase == .paused else { return }
        let step = min(seconds, remaining(now: now) - 60)
        guard step > 0 else { return }
        if phase == .paused { pausedRemaining -= step } else { endDate = endDate?.addingTimeInterval(-step) }
        total -= step
    }

    /// Returns true exactly once, when the countdown reaches zero.
    mutating func tick(now: Date) -> Bool {
        guard phase == .running, let endDate, now >= endDate else { return false }
        phase = .finished
        return true
    }

    mutating func reset() {
        phase = .idle
        endDate = nil
        pausedRemaining = 0
        total = 0
    }
}

func clock(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

/// "Write report 35m" -> ("Write report", 35). A bare trailing number is left alone,
/// because "Read chapter 5" is a task name and not a five minute timer.
func parseEntry(_ raw: String) -> (task: String, minutes: Int?) {
    let plain = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // Spoken forms, as Siri and dictation write them.
    var text = plain.hasSuffix(".") ? String(plain.dropLast()) : plain
    text = digitizeTimes(text)
    text = text.trimmingCharacters(in: .whitespaces)
    let pattern = #"^(.*?)(?:^|\s+)(?:(\d{1,2})\s?(?:h|hr|hrs|hour|hours))?\s*(?:(\d{1,3})\s?(?:m|min|mins|minute|minutes))?$"#
    guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return (plain, nil) }
    func group(_ i: Int) -> String? { Range(m.range(at: i), in: text).map { String(text[$0]) } }
    let h = group(2).flatMap { Int($0) }, min = group(3).flatMap { Int($0) }
    guard h != nil || min != nil else { return (plain, nil) }
    let total = (h ?? 0) * 60 + (min ?? 0)
    guard (1...maxMinutes).contains(total) else { return (plain, nil) }
    let name = (group(1) ?? "").replacingOccurrences(of: #"(^|\s)(for|,)$|,$"#, with: "", options: [.regularExpression, .caseInsensitive])
    return (name.trimmingCharacters(in: .whitespaces), total)
}

let maxMinutes = 600

/// Longer focus earns a longer break, and every fourth session earns a proper one.
func breakMinutes(afterFocus seconds: TimeInterval, sessionsToday: Int) -> Int {
    if seconds >= 80 * 60 || (sessionsToday > 0 && sessionsToday % 4 == 0) { return 15 }
    return seconds >= 45 * 60 ? 10 : 5
}

/// Rings without a gap for 30 s, then for 5 s at the top of each minute up to ten minutes, then gives up.
func isRinging(overtimeSecond s: Int) -> Bool {
    s < 30 || (s >= 60 && s < 605 && s % 60 < 5)
}

func csvField(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
