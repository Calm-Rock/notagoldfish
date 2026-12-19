import Foundation

/// What a spoken sentence asks for.
enum Command: Equatable {
    case start(task: String, minutes: Int?)
    case needsName(minutes: Int?)            // a length but no task, e.g. "five minutes"
    case pause, resume, done
    case more(Int), less(Int)
    case setLeft(Int)                        // "leave 4 minutes on it"
    case setTotal(Int)                       // "make it 15 minutes": time already spent counts
    case rest(Int?)
    case later(String)                       // a stray thought to keep for after the task
    case nothing                             // "no", "never mind"
    case whereWasI                           // "where was I?"
    case recap                               // "how did today go?"
    case week                                // "how did this week go?", "show my insights"
    case rename(String)                      // "rename this to HubSpot": the task on now gets a new name, nothing else changes
}

private func sub(_ s: String, _ pattern: String, _ with: String) -> String {
    s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
}
private func matches(_ s: String, _ pattern: String) -> Bool {
    s.range(of: "^(?:\(pattern))$", options: [.regularExpression, .caseInsensitive]) != nil
}

/// "twenty five minutes" -> "25 minutes", "an hour and a half" -> "90 minutes".
/// Only touches numbers that sit right before a time unit, so "Read Five Feet Apart" is left alone.
func digitizeTimes(_ s: String) -> String {
    var s = s
    for (said, n) in [("(?:an|one|1) hour and a half", 90), ("(?:one|1) and a half hours?", 90), ("two and a half hours?", 150),
                      ("half an hour|half hour|a half hour", 30), ("(?:three quarters of an|three[- ]quarter) hour", 45),
                      ("(?:a )?quarter of an hour|(?:a )?quarter hour", 15), ("a couple of hours", 120), ("an hour", 60)] {
        s = sub(s, "\\b(?:\(said))\\b", "\(n) minutes")
    }
    let ones = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    let teens = ["ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    let unit = "(?=[\\s-]+(?:more |extra |additional )?(?:minutes?|mins?|hours?|hrs?)\\b)"
    for (i, t) in tens.enumerated() {
        for (j, o) in ones.enumerated() { s = sub(s, "\\b\(t)[\\s-]+\(o)\\b\(unit)", "\((i + 2) * 10 + j + 1)") }
        s = sub(s, "\\b\(t)\\b\(unit)", "\((i + 2) * 10)")
    }
    for (i, t) in teens.enumerated() { s = sub(s, "\\b\(t)\\b\(unit)", "\(i + 10)") }
    for (i, o) in ones.enumerated() { s = sub(s, "\\b\(o)\\b\(unit)", "\(i + 1)") }
    return s
}

/// Understands the common ways of saying things. No AI, so it is instant and predictable.
func interpret(_ raw: String, active: Bool) -> Command {
    var text = raw.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .,!?\n\t"))
    text = sub(text, "^(?:(?:hey|ok|okay|siri|please|so|um|uh|uhm|hmm|yes|yeah|alright|actually|basically)[,.\\s]+)+", "")
    text = sub(text, "(?:[,\\s]+(?:please|thanks|thank you|right now|now|bro|yaar|already)|,\\s*(?:man|dude|buddy|mate))+$", "")
    if let r = text.range(of: "^(?:note (?:to self|for later|down)|(?:save|keep|remember|park)(?: (?:this|it|that))? for later|remind me later|for later|later)(?:[\\s,:.]+(?:to|that|on|i (?:need|have|want) to))?[\\s,:.]+(?=\\S)",
                          options: [.regularExpression, .caseInsensitive]) {
        let note = text[r.upperBound...]
        return .later(note.prefix(1).uppercased() + note.dropFirst())
    }
    if let name = renameRequest(text) { return .rename(name) }
    if matches(text, "(?:so |okay |ok )?(?:where (?:was|were) (?:i|we)|what was i (?:doing|working on|on)|where did i (?:leave off|stop|leave it)|pick up where i left off|take me back)(?: (?:on|with) (?:it|this|that|the task))?") { return .whereWasI }
    if matches(text, "(?:show (?:me )?|open )?(?:the |my |this week's |weekly )?(?:weekly recap|insights|stats|statistics|analytics|week)|how (?:did|was) (?:my |this |the )?week(?: go)?|what did i (?:do|get done|finish) this week") { return .week }
    if matches(text, "(?:show (?:me )?)?(?:today's |the |my )?(?:daily )?recap|how (?:did|was) (?:my )?(?:today|the day|my day)(?: go)?|what did i (?:do|get done|finish) today|show (?:me )?(?:my )?day") { return .recap }
    if active {     // the recogniser often hears "increase" as "increased" or "in Greece"
        text = sub(text, "^(\(polite))(?:in (?:greece|grease|crease)|increas(?:ed|es|ing))\\b", "$1increase")
        text = sub(text, "^(\(polite))(?:(?:the|de|di) crease|decreas(?:ed|es|ing))\\b", "$1decrease")
        text = sub(text, "^(\(polite))(reduce|extend|shorten|add)(?:d|ed|s)\\b", "$1$2")
    }
    // "Close the task, it's done": the same request said twice.
    let parts = text.split(whereSeparator: { ",.;!".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if parts.count > 1 {
        let said = parts.map { interpret($0, active: active) }
        if said.contains(.done), said.allSatisfy({ $0 == .done || $0 == .pause }) { return .done }
    }
    text = digitizeTimes(text)

    if active, let change = timeChange(text) { return change }

    // Take the length out from wherever it is.
    var minutes: Int?
    let time = #"\b(?:(\d{1,2})[\s-]*(?:hours?|hrs?|h)\b(?:\s*(?:and\s+)?(\d{1,3})[\s-]*(?:minutes?|mins?|m)\b)?|(\d{1,3})[\s-]*(more |extra |additional )?(?:minutes?|mins?|m)\b)"#
    var extra = false, toTime = false
    if let re = try? NSRegularExpression(pattern: time, options: .caseInsensitive),
       let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let all = Range(m.range, in: text) {
        func n(_ i: Int) -> Int { Range(m.range(at: i), in: text).flatMap { Int(text[$0]) } ?? 0 }
        let total = n(1) * 60 + n(2) + n(3)
        if (1...maxMinutes).contains(total) {
            minutes = total
            extra = m.range(at: 4).location != NSNotFound
            toTime = text[..<all.lowerBound].range(of: #"\bto (?:about |around |just |only )?$"#, options: [.regularExpression, .caseInsensitive]) != nil
            var before = String(text[..<all.lowerBound]), after = String(text[all.upperBound...])
            before = sub(before, "(?:\\s|^)(?:(?:for|about|around|roughly|maybe|like|just|the next|next|in|a|of)\\s+)*$", " ")
            after = sub(after, "^\\s+(?:long|or so|of|timer)\\b", "")
            // "the Instinct task for ten minutes and wrap it up": what follows the time is an aside, not the name.
            if before.split(separator: " ").count > 1 || !before.contains(" "), !before.trimmingCharacters(in: .whitespaces).isEmpty {
                after = sub(after, "^[\\s,.]*(?:and|then|so|because|before|until|but|after that)\\b.*$", "")
            }
            before = sub(before, "[\\s,]+$", ""); after = sub(after, "^[\\s,]+", "")
            text = sub(before + " " + after, "\\s+", " ").trimmingCharacters(in: CharacterSet(charactersIn: " .,-"))
        }
    }

    let it = "(?: (?:it|this|that|the|my|current|this one|task|timer|session|break|one))*"
    if matches(text, "no|nope|nothing|never ?mind|forget it|no thanks|cancel") { return .nothing }
    if matches(text, "(?:(?:can|could) (?:you|we) |i (?:want|need) to |let's )?(?:pause|hold|hold on|wait|stop(?: working(?: on)?| for)?)\(it)(?: for (?:a bit|a moment|a second|now))?") { return .pause }
    if matches(text, "(?:(?:can|could) (?:you|we) |i (?:want|need) to |let's |i'm ready to )?(?:resume|unpause|continue|carry on|keep going|un-pause|i'm back|start again|(?:go |get |going )?back to (?:the |my )?(?:task|work))\(it)(?: again)?") { return .resume }
    let over = "(?:done|finished|complete|completed|over|ended)", thing = "(?:(?:the|this|my|that|current) )*(?:task|timer|one|session|work|job)"
    let nowWords = "(?:all |just |now |already |finally |officially )*"
    if matches(text, "(?:(?:i'm|i am|i've|i have|we're|we are|it's|it is|it has been|that's|that is|this is|this|\(thing)(?:'s| is| has been| was)?) )?\(nowWords)\(over)(?: (?:with|for now|here|working)\\b.*|\(it))?")
        || matches(text, "(?:i|we)(?: have|'ve)? \(nowWords)(?:finished|completed|ended)\(it)")
        || matches(text, "(?:(?:can|could) (?:you|we) |i (?:want|need) to |let's )?(?:please )?(?:finish|end|complete|close|mark|consider|call|set|wrap up|wrap)\(it)(?: up)?(?: (?:as |to )?(?:\(over)|off))?")
        && !matches(text, "(?:(?:can|could) (?:you|we) )?(?:mark|consider|call|set)\(it)")
        || matches(text, "task done|that's it|end of (?:the )?task|i'm all set") { return .done }
    if matches(text, "(?:(?:can|could|let) (?:i|me|we) |i (?:want|need|would like)(?: to)? |i'd like(?: to)? |let's |time for |start |give me )?(?:take |have |get )?(?:a |my )?(?:short |quick |long |little )?(?:break|rest)(?: time)?(?: for)?") { return .rest(minutes) }

    let filler = "please|can|could|you|i|me|need|want|would|like|to|a|bit|little|the|this|it|my|on|for|by|task|timer|time|of|some|with|from"
    let moreWords = "make|add|extend|more|extra|another|longer|increase|give", lessWords = "remove|less|shorter|make|cut|shorten|reduce|decrease|take|off|subtract|drop"
    func only(_ words: String) -> Bool { matches(text, "(?:(?:\(words)|\(filler))(?:\\s+|$))*") }
    func has(_ words: String) -> Bool { text.range(of: "\\b(?:\(words))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    if active, let minutes, !extra, only("set|change|make|keep|update|bring|put|increase|decrease|reduce|cut|shorten|extend|lower|raise|drop|left|should|be|is|down|up"),
       toTime || matches(text, "(?:(?:can|could) you )?(?:make|keep)\\b.*") { return has("left") ? .setLeft(minutes) : .setTotal(minutes) }
    if active, only(moreWords), extra || has("add|extend|more|extra|another|longer|increase") { return .more(minutes ?? 5) }
    if active, only(lessWords), has("remove|less|shorter|cut|shorten|reduce|decrease|off|subtract|drop") { return .less(minutes ?? 5) }

    // Otherwise it is a task. Peel off the ways people lead into one.
    let leads = ["i(?:'m| am) (?:going|about|trying|planning) to", "i(?:'d| would) like to", "i (?:want|need|have|wanna|gotta)(?: to)?", "(?:want|need|wanna) to", "i(?:'m| am| will|'ll)", "i wanna",
                 "let(?:'s| me| us)", "(?:can|could|would|will) (?:you|we|i)", "please", "(?:basically|actually|just|maybe|like)", "(?:called|named|titled)", "(?:switch|change|move)(?: over)? to", "help me(?: to)?", "remind me to",
                 "(?:set|start|begin|create|make|add|run|have|get)(?: me)? (?:a |the |another |my )?(?:new )?(?:timer|task|session|countdown)(?: called| named)?",
                 "(?:start|begin|get|getting|starting)(?: on)?", "(?:the |my )?task is(?: to)?", "it's",
                 "(?:work|working|focus|focusing|concentrate|spend|spending|do some work)(?: (?:some )?time)?(?: on)?", "(?:on|to|for|and|do)"]
    var peeled = true
    while peeled {
        peeled = false
        for l in leads {
            let next = sub(text, "^(?:\(l))(?:\\s+|$)", "")
            if next != text { text = next; peeled = true }
        }
    }
    text = sub(text, "[,\\s]+(?:and|then)(?: then)?(?: i(?:'ll| will| want to| need to)?)? (?:wrap|finish|get|be|complete|close)(?: (?:it|this|that|up|off|done|with))+$", "")
    let bare = sub(text, "^(?:the|my|our|this|that)\\s+", "")
    if !matches(bare, "task|timer|session|thing|one") { text = bare }
    text = sub(text, "\\s+(?:for|about|around|on|and)$", "").trimmingCharacters(in: CharacterSet(charactersIn: " .,-"))
    if text.isEmpty || matches(text, "(?:a|the|this|my|some|another|new)?\\s*(?:task|timer|something|session)?") { return .needsName(minutes: minutes) }
    return .start(task: text.prefix(1).uppercased() + text.dropFirst(), minutes: minutes)
}

private let polite = "(?:(?:can|could|would|will) (?:you|we|i) |(?:i|we) (?:want|need|would like)(?: you)? to |i'd like(?: you)? to |let's |just |please |now |and |also )*"
private let thisTask = "(?:the |this |that |my |our |current |whole |total |remaining |entire )*(?:time (?:remaining|left)|time|task|timer|session|duration|length|deadline|countdown|clock|it|this|that)"
private let down = "decrease|reduce|shorten|cut|lower|drop|shrink|trim", up = "increase|extend|lengthen|raise|prolong"

/// Sentences that change the length of the running task, however they go on: "make the task 15 minutes, minus the time that has passed".
private func timeChange(_ s: String) -> Command? {
    let time = #"(?:(\d{1,2})[\s-]*(?:hours?|hrs?)\b(?:\s*(?:and\s+)?(\d{1,3})[\s-]*(?:minutes?|mins?)\b)?|(\d{1,3})[\s-]*(?:minutes?|mins?)\b)"#
    func minutes(_ pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: "^" + polite + pattern.replacingOccurrences(of: "TIME", with: time), options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func n(_ i: Int) -> Int { Range(m.range(at: i), in: s).flatMap { Int(s[$0]) } ?? 0 }
        let total = n(1) * 60 + n(2) + n(3)
        return (1...maxMinutes).contains(total) ? total : nil
    }
    // By an amount. A new task is never "reduced by 15 minutes", so any task name may stand in between.
    if let m = minutes("(?:\(down)|bring|take)\\b.*?\\bby (?:about |around |another )?TIME") { return .less(m) }
    if let m = minutes("(?:\(up))\\b.*?\\bby (?:about |around |another )?TIME") { return .more(m) }
    if let m = minutes("(?:take|remove|cut|subtract|deduct|knock|shave|drop|minus)(?: off| away)? (?:about |around |another )?TIME(?:\\s+(?:off|from|out of|away)\\b.*)?$") { return .less(m) }
    if let m = minutes("(?:add|put|plus)(?: on)? (?:about |around |another )?TIME\\s+(?:to|on|onto|more)\\b(?! (?:my |the )?(?:list|calendar)).*$") { return .more(m) }
    // To an amount, as long as what follows is not the name of a new task.
    let rest = #"(?=$|[,.;]|\s+(?:in total|total|overall|long|left|remaining|instead|only|and|but|minus|less|including|excluding|counting|barring|except|without|with|from|because|so|as|since|if|keep|keeping|that|which|of)\b)"#
    if let m = minutes("(?:make|set|change|turn|keep|update|adjust|bring|put|move|take|leave|\(down)|\(up))(?: down| up| back)? \(thisTask)\\b(?: (?:of|on|for) (?:the |this |my )?(?:\\w+ ){0,4}?(?:task|timer|session|one|it|this))?(?: down| up| back)?(?: to be| should be| be| to| at| for| as| into)?(?: a| an| just| only| about| around| exactly)*\\s+TIME\(rest)") {
        return s.range(of: #"\b(?:left|remaining|from now|from here)\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? .setLeft(m) : .setTotal(m)
    }
    return nil
}

/// "Rename this to HubSpot outreach", "call it HubSpot", "change the name of my task to HubSpot": the new name, said as is
/// (a time in it stays part of it). Nil otherwise, so "call the bank" stays a task, "call it done" finishes,
/// and "change it to 20 minutes" changes the time.
func renameRequest(_ s: String) -> String? {
    let one = "(?:it|this|that|this one|(?:the |this |my |our |current )+(?:task|timer|session|one))"
    let named = "(?:it|this one|(?:the |this |my |our |current )+(?:task|timer|session))"
    for p in ["(?:rename|re-name|retitle)(?: \(one))? (?:to|as) (.+)",
              "(?:call|name|title) \(named) (?:to |as )?(.+)",
              "(?:change|update|fix|correct|set) (?:the |its |this |my |our |current )*(?:task(?:'s)? |timer(?:'s)? )?(?:name|title)(?: of \(one))? (?:to|as) (?:be )?(.+)"] {
        guard let re = try? NSRegularExpression(pattern: "^" + polite + p + "$", options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { continue }
        let name = s[r].trimmingCharacters(in: CharacterSet(charactersIn: " .,!?:\"“”"))
        if name.isEmpty || matches(name, "done|finished|complete|completed|over|ended|off|quits|a day|a night") { return nil }
        let e = parseEntry(name)
        if e.minutes != nil, e.task.isEmpty { return nil }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
    return nil
}

/// A request about the running task's time that could not be read. It must never become a new task.
func talksAboutTime(_ raw: String) -> Bool {
    raw.range(of: "^\\W*(?:(?:hey|ok|okay|please|so|um|uh)\\W+)*\(polite)(?:(?:\(down)|\(up)|adjust)\\b|(?:make|set|change|keep|update|bring|put|leave) (?:the |this |that |my |current )*(?:time|task|timer|session|duration|it)\\b)",
              options: [.regularExpression, .caseInsensitive]) != nil
}

/// How long a silence ends a hands-free sentence. A clear command or a task with its length is complete;
/// "Start LinkedIn task…" probably has more coming, so leave time to think.
func pauseAllowed(after text: String, active: Bool) -> TimeInterval {
    switch interpret(text, active: active) {
    case .start(_, nil), .needsName, .nothing: return 3.5
    case .start: return 2
    case .later: return 2.5
    default: return 1.6
    }
}

/// "Start LinkedIn task" is a plain instruction, unlike "let's" or "want to", which also turn up in nearby conversation.
func startsPlainly(_ raw: String) -> Bool {
    raw.range(of: #"^\W*(?:(?:hey|ok|okay|please|so|um|uh)\W+)*(?:(?:can|could) you )?(?:start|begin|switch to)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// Whether a sentence openly asks for a new task. Without this or a length, speech never replaces a running one.
func asksToStart(_ raw: String) -> Bool {
    raw.range(of: #"\b(?:start|begin|switch to|change to|move to|work on|working on|focus on|new task|next task|want to|need to|going to|let's)\b"#,
              options: [.regularExpression, .caseInsensitive]) != nil
}
