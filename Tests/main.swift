import Foundation
var fails = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok   \(name)" : "FAIL \(name)"); if !ok { fails += 1 } }
let t0 = Date(timeIntervalSince1970: 1_000_000)
func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

var c = TimerCore()
c.start(task: "A", seconds: 1200, now: t0)
check(clock(c.remaining(now: t0)) == "20:00", "starts at 20:00")
check(!c.tick(now: at(1199)), "not early")
c.pause(now: at(300)); check(c.remaining(now: at(9999)) == 900, "pause freezes")
check(!c.tick(now: at(9999)), "paused never fires")
c.resume(now: at(1000)); check(c.remaining(now: at(1100)) == 800, "resume continues")
c.extend(300, now: at(1100)); check(c.remaining(now: at(1100)) == 1100, "+5 while running")
check(c.elapsed(now: at(1100)) == 400, "elapsed excludes pause")
check(c.tick(now: at(50000)), "fires after sleeping past the end")
check(!c.tick(now: at(50001)), "fires once")
check(c.elapsed(now: at(50001)) == 1500, "overtime not counted as focus")
c.extend(300, now: at(50010)); check(c.phase == .running && c.remaining(now: at(50010)) == 300, "+5 after finish")
check(c.elapsed(now: at(50010)) == 1500, "elapsed kept after late +5")
let back = try! JSONDecoder().decode(TimerCore.self, from: JSONEncoder().encode(c))
check(back == c, "state round trips")

func p(_ s: String, _ t: String, _ m: Int?) { let r = parseEntry(s); check(r.task == t && r.minutes == m, "parse \(s) -> \(r)") }
p("Write report 35m", "Write report", 35); p("Write report 20 min", "Write report", 20)
p("Read chapter 5", "Read chapter 5", nil); p("Review 1h30m", "Review", 90); p("Review 1h 30m", "Review", 90)
p("Plan 2h", "Plan", 120); p("45m", "", 45); p("Fix form", "Fix form", nil); p("Section 5h3m4", "Section 5h3m4", nil)
p("Write report for 20 minutes.", "Write report", 20); p("Write report for half an hour", "Write report", 30)
p("Gym for an hour", "Gym", 60); p("Plan for 1 hour 15 minutes", "Plan", 75); p("What is it for", "What is it for", nil)
p("Call Dr. Rao.", "Call Dr. Rao.", nil); p("Deploy app25m", "Deploy app25m", nil); p("x 0m", "x 0m", nil); p("x 999m", "x 999m", nil); p("", "", nil)

func say(_ s: String, _ want: Command, active: Bool = true) { let r = interpret(s, active: active); check(r == want, "say \(s) -> \(r)") }
say("The report for 20 minutes", .start(task: "Report", minutes: 20))
say("I want to spend 20 minutes on the report", .start(task: "Report", minutes: 20))
say("I want to spend about twenty five minutes on the report.", .start(task: "Report", minutes: 25))
say("Write report for five minutes", .start(task: "Write report", minutes: 5))
say("Hey, I'd like to work on my LinkedIn post for half an hour please", .start(task: "LinkedIn post", minutes: 30))
say("Let's do 45 minutes of reading", .start(task: "Reading", minutes: 45))
say("Set a timer for 10 minutes to call mom", .start(task: "Call mom", minutes: 10))
say("Start a 15 minute timer for emails", .start(task: "Emails", minutes: 15))
say("I’m going to clean the kitchen for an hour and a half", .start(task: "Clean the kitchen", minutes: 90))
say("I want to work on the Instinct task for ten minutes and wrap it up", .start(task: "Instinct task", minutes: 10))
say("The Instinct task and wrap it up", .start(task: "Instinct task", minutes: nil))
say("Email Sam, then get it done in 15 minutes", .start(task: "Email Sam", minutes: 15))
say("For 20 minutes clean and tidy the desk", .start(task: "Clean and tidy the desk", minutes: 20))
say("Salt and pepper shoot for 30 minutes", .start(task: "Salt and pepper shoot", minutes: 30))
say("I'm completing this app for five minutes", .start(task: "Completing this app", minutes: 5))
say("I want to work on our research project for the next 15 minutes", .start(task: "Research project", minutes: 15))
say("Set a timer, 25 minutes, to write my LinkedIn post.", .start(task: "Write my LinkedIn post", minutes: 25))
say("Uh. Can we have a task for 10 minutes basically named call with Josh?", .start(task: "Call with Josh", minutes: 10))
say("Can you pause the task?", .pause); say("Uh, can you resume the task now?", .resume)
say("Can you decrease the time of the task to 4 minutes?", .setTotal(4)); say("Can you increase the time by two minutes?", .more(2))
say("Decrease the time by 4 minutes", .less(4)); say("Make it 15 minutes", .setTotal(15)); say("Change the timer to half an hour", .setTotal(30))
for s in ["Uh, can you mark the task as over?", "This task is done, bro.", "The task is finished.", "Task is finished", "I finished the task", "I have completed this task.",
          "The timer is over", "It's done", "This is done", "Okay, I'm done", "We're done here", "Finish the task", "End this task", "Can you end the timer please",
          "Wrap it up", "Task completed", "My task is complete", "I've finished it", "Mark this as complete", "Consider it done", "The work is done"] { say(s, .done) }
for s in ["Close the task, it's done.", "It's done. Close the task.", "Okay, I'm done, stop the timer"] { say(s, .done) }
say("Want to work on LinkedIn task for 15 minutes.", .start(task: "LinkedIn task", minutes: 15)); say("Milk, eggs, bread for 10 minutes", .start(task: "Milk, eggs, bread", minutes: 10))
for s in ["Stop.", "Stop it", "Can you stop the task", "Stop for now", "Stop working on this task", "Pause."] { say(s, .pause) }
check(pauseAllowed(after: "Start LinkedIn task", active: false) > 3 && pauseAllowed(after: "Pause.", active: true) < 2 && pauseAllowed(after: "Start LinkedIn", active: true) > 3, "unfinished sentences get more time")
check(startsPlainly("Start LinkedIn task") && startsPlainly("Okay, start emails") && !startsPlainly("Let's start now") && !startsPlainly("We should start dinner"), "plain start")
for s in ["Make the task 15 minutes, battery 10, the time that has passed.", "Make the task 15 minutes, barring the time that has passed", "Make this task 15 minutes minus the time that's already passed",
          "Can you make the task 15 minutes in total?", "Change the time of the LinkedIn task to 15 minutes", "Reduce the task to 15 minutes and keep everything else the same",
          "Set the timer to 15 minutes but keep the same task", "I want to make it 15 minutes", "Bring it down to 15 minutes", "Make the task 15 minutes."] { say(s, .setTotal(15)) }
for s in ["Decrease the time of the task by 15 minutes", "Decrease the time of the task by 15 minutes and keep the remaining things as it is", "Reduce the LinkedIn task by fifteen minutes",
          "Take 15 minutes off the LinkedIn task", "Can you cut it by 15 minutes?", "Remove 15 minutes from the timer", "Shorten it by 15 minutes, keep the same task"] { say(s, .less(15)) }
for s in ["Add 15 minutes to the LinkedIn task", "Increase the LinkedIn task by 15 minutes", "Extend this by 15 minutes because I'm slow", "Add 15 more minutes"] { say(s, .more(15)) }
say("Leave it at 10 minutes left", .setLeft(10)); say("Make the time remaining 10 minutes", .setLeft(10))
say("Make dinner for 20 minutes", .start(task: "Make dinner", minutes: 20)); say("Cut the video for 20 minutes", .start(task: "Cut the video", minutes: 20))
say("Set the timer for 10 minutes to call mom", .start(task: "Call mom", minutes: 10), active: false)
check(talksAboutTime("Make the task something battery") && talksAboutTime("Can you reduce this thing") && !talksAboutTime("Make dinner for 20 minutes") && !talksAboutTime("Work on LinkedIn"), "talks about time")
for s in ["Increased task by 10 minutes.", "In Greece, 10 minutes.", "Increase time by 10 minutes.", "In Greece the time by ten minutes", "Can you increased the time by 10 minutes", "Extended by 10 minutes"] { say(s, .more(10)) }
for s in ["The crease time by 5 minutes", "Decreased five minutes", "Reduced it by 5 minutes"] { say(s, .less(5)) }
for s in ["Later: check the hosting bill", "Later, check the hosting bill.", "Note to self, check the hosting bill", "Remind me later to check the hosting bill", "Save this for later: check the hosting bill"] { say(s, .later("Check the hosting bill")) }
say("Later, call mom for 10 minutes", .later("Call mom for 10 minutes"), active: false); say("Note taking for 20 minutes", .start(task: "Note taking", minutes: 20))
say("Trip to Greece for 20 minutes", .start(task: "Trip to Greece", minutes: 20)); say("In Greece research for 20 minutes", .start(task: "In Greece research", minutes: 20), active: false)
do {
    var t = TabLimit()
    check(t.extra(in: ["1", "2"]).isEmpty && t.extra(in: ["1", "2", "3", "4"]).isEmpty, "four tabs are fine")
    check(t.extra(in: ["1", "2", "3", "4", "5"]) == ["5"], "fifth tab goes")
    check(t.extra(in: ["1", "3", "4", "6"]).isEmpty, "closing one makes room")
    check(t.extra(in: ["21", "22", "23", "24", "25", "26"]).isEmpty, "renumbered tabs are left alone")
    var many = TabLimit()
    check(many.extra(in: ["1", "2", "3", "4", "5", "6"]).isEmpty && many.extra(in: ["1", "2", "3", "4", "5", "6", "7"]) == ["7"], "open tabs are never closed")
    check(many.extra(in: ["1", "2", "3"]).isEmpty && many.extra(in: ["1", "2", "3", "8"]).isEmpty, "room again below the limit")
}
say("Finish line painting", .start(task: "Finish line painting", minutes: nil)); say("Overdue invoices for 20 minutes", .start(task: "Overdue invoices", minutes: 20))
say("Complete tax forms for 30 minutes", .start(task: "Complete tax forms", minutes: 30)); say("Call mom for 10 minutes", .start(task: "Call mom", minutes: 10))
say("Set a timer to 10 minutes", .needsName(minutes: 10), active: false); say("Switch to emails", .start(task: "Emails", minutes: nil))
check(!asksToStart("The task is sort of wrapping") && asksToStart("Start the budget"), "only clear requests replace a task")
say("Google TLD research", .start(task: "Google TLD research", minutes: nil))
say("Finish the report for 20 minutes", .start(task: "Finish the report", minutes: 20))
say("Research more sources for 20 minutes", .start(task: "Research more sources", minutes: 20))
say("Read chapter five", .start(task: "Read chapter five", minutes: nil))
say("Set up the server", .start(task: "Set up the server", minutes: nil))
say("Stop motion video for 1 hour", .start(task: "Stop motion video", minutes: 60))
say("Pause the music app bug", .start(task: "Pause the music app bug", minutes: nil))
say("Break down the budget", .start(task: "Break down the budget", minutes: nil))
say("Five minutes", .needsName(minutes: 5), active: false); say("I want to work on a task", .needsName(minutes: nil))
say("No", .nothing); say("Never mind.", .nothing)
say("Pause", .pause); say("Can you pause it for a bit", .pause); say("Hold on", .pause)
say("Resume the task", .resume); say("Keep going", .resume); say("I'm back", .resume)
say("I'm done", .done); say("I'm done with this one", .done); say("Finished", .done); say("Stop the timer", .pause); say("Mark it as done", .done)
say("Give me ten more minutes", .more(10)); say("Add 5 minutes", .more(5)); say("I need another 15 minutes", .more(15)); say("A bit longer", .more(5)); say("Extend by half an hour", .more(30))
say("Take off five minutes", .less(5)); say("Remove 10 minutes", .less(10)); say("Make it 5 minutes shorter", .less(5)); say("Make it 10 minutes longer", .more(10))
say("I need a break", .rest(nil)); say("Take a ten minute break", .rest(10)); say("Break", .rest(nil))
check(parseEntry("Email for five minutes").minutes == 5 && parseEntry("Read chapter five").minutes == nil, "typed box knows number words")
var e = TimerCore(); e.start(task: "C", seconds: 600, now: t0); e.shorten(by: 900, now: t0); check(e.remaining(now: t0) == 60, "less never goes under a minute")

check(breakMinutes(afterFocus: 1500, sessionsToday: 1) == 5, "25 -> 5 break")
check(breakMinutes(afterFocus: 3000, sessionsToday: 2) == 10, "50 -> 10 break")
check(breakMinutes(afterFocus: 1500, sessionsToday: 4) == 15, "4th -> long break")
check((0..<30).allSatisfy(isRinging), "rings 30 s without a gap")
check((60..<65).allSatisfy(isRinging) && !isRinging(overtimeSecond: 65) && !isRinging(overtimeSecond: 45), "5 s reminder each minute")
check((600..<605).allSatisfy(isRinging) && !(605...4000).contains(where: isRinging), "gives up after 10 minutes")
var d = TimerCore(); d.start(task: "B", seconds: 660, now: t0)
d.shorten(now: at(60)); check(d.remaining(now: at(60)) == 300 && d.elapsed(now: at(60)) == 60, "-5 keeps time spent")
d.shorten(now: at(60)); check(d.remaining(now: at(60)) == 240, "-1 at five minutes or less")
d.pause(now: at(60)); d.shorten(now: at(99)); check(d.remaining(now: at(99)) == 180 && d.elapsed(now: at(99)) == 60, "-1 while paused")
d.shorten(now: at(99)); d.shorten(now: at(99)); d.shorten(now: at(99)); check(d.remaining(now: at(99)) == 60, "never shortens below a minute")
check(clock(3661) == "1:01:01" && clock(0.2) == "0:01", "clock format")
// Memory
say("Where was I?", .whereWasI); say("what was I doing", .whereWasI, active: false); say("where did I leave off", .whereWasI)
say("how did today go", .recap, active: false); say("what did I get done today", .recap); say("Show my recap", .recap)
say("Where to buy shoes for 10 minutes", .start(task: "Where to buy shoes", minutes: 10), active: false)
check(taskWords("Writing the reports") == ["writ", "report"], "task words \(taskWords("Writing the reports"))")
check(taskSimilarity("Write the report", "writing reports") == 1, "same task, other words")
check(taskSimilarity("Write the report", "Call mom") == 0, "different tasks")
let day0 = Date(timeIntervalSince1970: 1_800_000_000)
func ses(_ t: String, _ planned: Int, _ spent: Int, _ o: Outcome, _ h: Double = 0, snap: Snapshot? = nil, parked: [String] = [], drifts: [Drift] = []) -> Session {
    Session(task: t, started: day0.addingTimeInterval(h * 3600), ended: nil, planned: planned, spent: spent, outcome: o, snapshot: snap, parked: parked, drifts: drifts)
}
var hist = [ses("Write report", 25, 38, .done), ses("Report writing", 25, 42, .done), ses("write the report", 25, 40, .done), ses("Call mom", 15, 12, .done)]
check(usualMinutes(for: "Write report", in: hist, now: day0) == Usual(minutes: 40, count: 3), "usual is the median of similar finished tasks")
check(usualMinutes(for: "Call mom", in: hist, now: day0) == nil, "needs three")
check(usualMinutes(for: "Write report", in: hist, now: day0.addingTimeInterval(100 * 86400)) == nil, "forgets after 90 days")
check(estimateNote(chosen: 25, usual: Usual(minutes: 40, count: 3)) == "Tasks like this usually take you 40 min", "says when it matters")
check(estimateNote(chosen: 40, usual: Usual(minutes: 43, count: 3)) == nil, "quiet when close")
check(estimateNote(chosen: 50, usual: Usual(minutes: 20, count: 3)) != nil, "also when you overplan")
hist.append(ses("Stopped report", 25, 3, .stopped)); check(usualMinutes(for: "Write report", in: hist, now: day0)?.count == 3, "only finished sessions count")
let snap = Snapshot(apps: [AppRef(id: "org.mozilla.firefox", name: "Firefox")], tabs: [Tab(browser: "org.mozilla.firefox", title: "Doc", url: "https://docs.google.com/d/1/"), Tab(browser: "org.mozilla.firefox", title: "Data", url: "https://x.com/a")], files: ["/a.pdf"], last: "Firefox: Doc")
hist.append(ses("Write the report", 25, 10, .switched, 1, snap: snap))
check(lastPlace(for: "writing report", in: hist, now: day0)?.snapshot == snap, "finds where a task was left")
check(lastPlace(for: "Call mom", in: hist, now: day0) == nil, "nothing for other tasks")
check(lastPlace(for: "Write report", in: hist, now: day0.addingTimeInterval(40 * 86400)) == nil, "a month later it is gone")
let miss = missing(snap, openURLs: ["https://docs.google.com/d/1"], openFiles: [])
check(worthReopening(exists: true, folder: false, package: false) && worthReopening(exists: true, folder: true, package: true), "files and document packages reopen")
check(!worthReopening(exists: true, folder: true, package: false) && !worthReopening(exists: false, folder: false, package: false), "a terminal's folder or a missing file does not")
check(miss.tabs.map(\.title) == ["Data"] && miss.files == ["/a.pdf"], "reopens only what is closed")
do {
    let list = defaultDistractions + ["Steam"]
    check(distraction(host: "https://www.youtube.com/watch?v=1", app: "Google Chrome", task: "Write report", list: list) == "YouTube", "spots a distracting site by host")
    check(distraction(host: "m.youtube.com", app: "Safari", task: "Write report", list: list) == "YouTube", "subdomains count")
    check(distraction(host: "https://www.youtube.com/", app: "Firefox", task: "Edit YouTube video", list: list) == nil, "unless it is the task")
    check(distraction(host: "https://docs.google.com/d/1", app: "Firefox", task: "Write report", list: list) == nil, "work is not drift")
    check(distraction(host: "https://notyoutube.com/", app: "Firefox", task: "Write", list: list) == nil
          && distraction(host: "https://youtube.com.evil.io/", app: "Firefox", task: "Write", list: list) == nil, "only the host itself")
    check(distraction(host: "https://docs.google.com/search?q=youtube.com", app: "Chrome", task: "Write", list: list) == nil, "an address that only mentions a site is not it")
    check(distraction(host: "https://x.com/home", app: "Arc", task: "Fix bug", list: list) == "X", "X is not every task with an x in it")
    check(distraction(host: "https://x.com/home", app: "Arc", task: "Post on X", list: list) == nil, "but a task about X is")
    check(distraction(host: nil, app: "Steam", task: "Write", list: list) == "Steam" && distraction(host: nil, app: "Steam Link", task: "Write", list: list) == nil, "apps by exact name")
    check(distraction(host: nil, app: "steam", task: "Write", list: list) == "steam" && distraction(host: nil, app: "YouTube", task: "Write", list: list) == nil, "case aside, and a site entry is not an app")
    check(distraction(host: "https://news.ycombinator.com/", app: "Safari", task: "Write", list: ["ycombinator.com"]) == "ycombinator.com", "a site without a name keeps its host")
    check(distraction(host: "https://www.youtube.com/", app: "Safari", task: "Write", list: []) == nil, "an empty list catches nothing")
}
let today = [ses("Write report", 25, 25, .switched, 1, parked: ["Pay hosting bill"], drifts: [Drift(at: day0, what: "YouTube", minutes: 6)]),
             ses("Emails", 15, 15, .done, 2), ses("Writing reports", 25, 30, .done, 3), ses("Plan launch", 50, 20, .stopped, 4), ses("Old", 25, 25, .done, -30)]
let r = recap(today, day: day0.addingTimeInterval(3 * 3600), calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }())
check(r.focused == 90, "recap adds focused minutes \(r.focused)")
check(r.done.map(\.task) == ["Writing reports", "Emails"] || r.done.map(\.task) == ["Writing reports", "Emails"].reversed(), "done tasks once each \(r.done.map(\.task))")
check(r.done.first { $0.task == "Writing reports" }?.minutes == 55, "minutes of one task add up")
check(r.unfinished == ["Plan launch"] && r.parked == ["Pay hosting bill"] && r.drifts.first?.what == "YouTube", "unfinished, parked, drift")
check(recapText(r, day: "Fri").contains("1h 30m focused"), "recap text")

// Insights
say("How did this week go?", .week, active: false); say("show my insights", .week); say("weekly recap", .week); say("how did today go", .recap)
let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
func dses(_ t: String, _ planned: Int, _ spent: Int, _ o: Outcome, day: Int, hour: Int = 10, parked: [String] = [], drifts: [Drift] = []) -> Session {
    ses(t, planned, spent, o, Double(-day * 24 + hour - 8), parked: parked, drifts: drifts)      // day0 is 08:00 UTC
}
let wk = [dses("Write report", 30, 45, .done, day: 1), dses("Writing the report", 30, 40, .done, day: 2), dses("write reports", 30, 42, .done, day: 9),
          dses("Emails", 20, 15, .done, day: 0, hour: 11), dses("Emails", 20, 16, .done, day: 3, hour: 11), dses("emails", 20, 14, .done, day: 4, hour: 10),
          dses("Plan launch", 50, 20, .stopped, day: 0, hour: 16, parked: ["Pay hosting bill"], drifts: [Drift(at: day0, what: "YouTube", minutes: 12)]),
          dses("Plan launch", 50, 25, .switched, day: 2, hour: 16, drifts: [Drift(at: day0, what: "YouTube", minutes: 20), Drift(at: day0, what: "Slack", minutes: 5)]),
          dses("Plan the launch", 50, 30, .switched, day: 5, hour: 17),
          dses("Pay hosting bill", 10, 10, .done, day: 0, hour: 17),
          dses("Old thing", 25, 25, .done, day: 40)]
let ins = insights(wk, now: day0.addingTimeInterval(10 * 3600), calendar: utc)
check(ins.days.count == 14 && ins.days.last!.minutes == 15 + 20 + 10, "today's bar \(ins.days.last!.minutes)")
check(ins.thisWeek == 45 + 40 + 15 + 16 + 14 + 20 + 25 + 30 + 10 && ins.lastWeek == 42, "this week \(ins.thisWeek), last \(ins.lastWeek)")
check(ins.estimates.first { taskKey($0.task) == taskKey("write report") }.map { $0.planned == 30 && $0.spent == 42 } == true, "report estimate is median")
check(ins.estimates.contains { taskKey($0.task) == "email" && $0.ratio < 1 }, "emails come in under")
check(estimateText(Estimate(task: "Reports", count: 3, planned: 30, spent: 42)) == "Reports: runs 40% over (plan 30, takes 42)", "estimate words")
check(ins.drifts.first == DriftTotal(what: "YouTube", minutes: 32) && ins.driftThisWeek == 37, "drift totals")
check(ins.outcomes[.done] == 6 && ins.outcomes[.switched] == 2 && ins.finishRate.map { abs($0 - 6.0 / 9) < 0.01 } == true, "finish rate")
check(ins.comebacks.first?.days == 3 && taskKey(ins.comebacks.first!.task) == taskKey("plan launch"), "plan launch keeps coming back")
check(!ins.comebacks.contains { taskKey($0.task) == taskKey("write report") }, "finished tasks are not comebacks")
check(ins.switchesThisWeek == 2 && ins.switchesToday == 0 && ins.activeDays == 6, "switching \(ins.switchesThisWeek) \(ins.activeDays)")
check(ins.parked == 1 && ins.parkedStarted == 1, "parked note became a task")
check(bestHoursText(ins.hours) == "Your finished sessions cluster 10 AM to 12 PM.", "best hours \(bestHoursText(ins.hours) ?? "nil")")
let fixes = [dses("Fix bug", 20, 20, .stopped, day: 8), dses("Fix bug", 20, 20, .done, day: 6), dses("Fix bug", 20, 20, .stopped, day: 5), dses("Fix bug", 20, 25, .switched, day: 4)]
check(insights(fixes, now: day0, calendar: utc).comebacks.first.map { $0.days == 2 && $0.minutes == 45 } == true, "comeback counts from the last finish")
check(insights(fixes + [dses("Fix bug", 20, 20, .done, day: 1)], now: day0, calendar: utc).comebacks.isEmpty, "finishing clears a comeback")
check(advice(ins).hasPrefix("Plan launch has come back on 3 days"), "advice: comeback first \(advice(ins))")
check(weeklyText(ins).contains("this week".capitalized.isEmpty ? "" : "This week: 3h 35m focused"), "weekly text \(weeklyText(ins).split(separator: "\n").first ?? "")")
check(insights([], now: day0, calendar: utc).finishRate == nil && advice(insights([], now: day0, calendar: utc)).hasPrefix("A quiet week"), "empty week")
check(changeText(120, 100) == "20% more than last week" && changeText(50, 100) == "50% less than last week", "week change words")

// Trust: the memory file survives a bad read
do {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("onetask-tests-\(UUID().uuidString)")
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let store = MemoryStore(url: dir.appendingPathComponent("memory.json"))
    let now = Date(), one = [ses("Write report", 25, 30, .done, snap: snap)], two = one + [ses("Emails", 15, 15, .done, 1)]
    func files(_ start: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(start) } }
    check(store.load(now: now) == .missing, "no memory file yet")
    check(store.save(one, now: now) && store.load(now: now) == .read(one), "memory round trips")
    let raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: store.url))) as? [String: Any]
    check(raw?["version"] as? Int == 2 && (raw?["sessions"] as? [Any])?.count == 1, "memory is written as version 2")
    check(!fm.fileExists(atPath: store.backup.path), "nothing to back up on the first save")
    store.save(two, now: now)
    check((try? Data(contentsOf: store.backup)).flatMap(decodeMemory) == one, "backup holds the file before the save")
    store.save(one, now: now.addingTimeInterval(3600))
    check((try? Data(contentsOf: store.backup)).flatMap(decodeMemory) == one, "backup is left alone within a day")
    store.save(two, now: now.addingTimeInterval(7200))
    store.save(one, now: now.addingTimeInterval(2 * 86400))
    let fresher = (try? Data(contentsOf: store.backup)).flatMap(decodeMemory)
    check(fresher == two && store.load(now: now) == .read(one), "a day later the backup is refreshed")
    // The old format: a bare array.
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    try! enc.encode(two).write(to: store.url)
    check(store.load(now: now) == .read(two), "version 1 memory is still read")
    check(decodeMemory(Data("{\"version\":2,\"sessions\":[]}".utf8))?.isEmpty == true && decodeMemory(Data("[]".utf8))?.isEmpty == true && decodeMemory(Data("{}".utf8)) == nil, "memory formats")
    // An unreadable file is copied aside, then the backup is used.
    try! Data("{ not json".utf8).write(to: store.url)
    check(store.load(now: now) == .restored(two), "unreadable memory falls back to the backup")
    let kept = files("memory-unreadable-")
    let keptText = try? String(contentsOf: dir.appendingPathComponent(kept.first ?? "x"), encoding: .utf8)
    check(kept.count == 1 && kept[0].hasSuffix(".json") && !kept[0].contains(":"), "the unreadable file is kept as \(kept.first ?? "nothing")")
    check(keptText == "{ not json", "and it is a true copy")
    store.save([], now: now.addingTimeInterval(9 * 86400))
    let stillThere = (try? Data(contentsOf: store.backup)).flatMap(decodeMemory)
    check(stillThere == two, "an unreadable file never replaces the backup")
    store.save(one, now: now.addingTimeInterval(18 * 86400))
    let notEmptied = (try? Data(contentsOf: store.backup)).flatMap(decodeMemory)
    check(notEmptied == two, "nor does an empty one")
    try! Data("garbage".utf8).write(to: store.url)
    try? fm.removeItem(at: store.backup)
    check(store.load(now: now) == .fresh && files("memory-unreadable-").count == 2, "no backup: a copy is kept and it starts fresh")
    store.save(one, now: now); store.save(two, now: now); store.rewriteBackup([])
    check((try? Data(contentsOf: store.backup)).flatMap(decodeMemory)?.isEmpty == true, "a forgotten task leaves the backup too")
    store.removeBackups()
    check(!fm.fileExists(atPath: store.backup.path) && files("memory-unreadable-").isEmpty && store.load(now: now) == .read(two), "clearing removes every copy, not the file")

    // later.txt
    let later = dir.appendingPathComponent("later.txt")
    check(readLater(later).isEmpty, "no later list yet")
    writeLater(["Pay hosting bill", "Call mom"], to: later, now: now)
    check(readLater(later) == ["Pay hosting bill", "Call mom"], "later list round trips")
    try! (Data("Pay bill\n".utf8) + Data([0xFF, 0xFE]) + Data("\nCall mom\n".utf8)).write(to: later)
    check(readLater(later).count == 3 && readLater(later).first == "Pay bill" && readLater(later).last == "Call mom", "a damaged later list keeps its notes")

    // state.json
    var core = TimerCore(); core.start(task: "A", seconds: 600, now: t0)
    let state = StateFile(timer: core, shareDetails: true)
    check(encodeState(state).flatMap(decodeState) == state, "state round trips")
    let flat = encodeState(state).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    check(flat?["task"] as? String == "A" && flat?["version"] as? Int == 2 && flat?["shareDetailsWithAssistants"] as? Bool == true, "state keeps the timer's keys at the top")
    let old = JSONEncoder(); old.dateEncodingStrategy = .iso8601
    check(decodeState(try! old.encode(core)) == StateFile(timer: core, shareDetails: false), "old state reads, sharing off")

    // Token
    let token = ensureToken(in: dir)
    check(isToken(token) && token.count == 32 && ensureToken(in: dir) == token && readToken(in: dir) == token, "token is made once: 32 hex")
    check(((try? fm.attributesOfItem(atPath: dir.appendingPathComponent("token").path))?[.posixPermissions] as? NSNumber)?.intValue == 0o600, "token is readable by the user only")
    check(newToken() != newToken() && !isToken("xyz") && !isToken(String(repeating: "g", count: 32)), "tokens are random hex")
    let wrong = String(token.dropLast()) + (token.hasSuffix("0") ? "1" : "0")
    check(tokenMatches(token, token) && !tokenMatches(nil, token) && !tokenMatches("", token), "the token matches itself")
    check(!tokenMatches(wrong, token) && !tokenMatches("", ""), "only the exact token matches")
    try! "short".write(to: dir.appendingPathComponent("token"), atomically: true, encoding: .utf8)
    check(readToken(in: dir) == nil && isToken(ensureToken(in: dir)), "a damaged token is replaced")
}

// Links
check(["begin", "add", "less", "later", "cancel", "start", "done", "recap", "anything"].allSatisfy { linkGate($0, trusted: true) == .act }, "a link with the token acts")
check(["start", "say", "listen", "done", "pause", "resume", "more", "break", "recap", "insights"].allSatisfy { linkGate($0, trusted: false) == .act }, "shortcuts and windows need no token")
check(["begin", "later", "cancel"].allSatisfy { linkGate($0, trusted: false) == .confirm }, "replacing, parking and cancelling ask first without a token")
check(["add", "less", "", "format"].allSatisfy { linkGate($0, trusted: false) == .ignore }, "the rest is ignored without a token")
check(needsConfirm(.start(task: "Call the bank", minutes: 10), active: true) && !needsConfirm(.start(task: "Call the bank", minutes: 10), active: false), "a sentence may start a task, not replace one")
check(needsConfirm(.later("Pay bill"), active: false) && !needsConfirm(.done, active: true) && !needsConfirm(.pause, active: true) && !needsConfirm(.more(5), active: true), "a sentence may not park a note unasked")

// Assistants
do {
    var t = TimerCore()
    check(["done", "cancel", "add", "less", "pause", "resume", "break"].allSatisfy { noOpReason($0, t, now: t0) != nil } && noOpReason("begin", t, now: t0) == nil, "nothing runs: every timer command is a no-op")
    check(!taskRunning(t, now: t0), "idle is not a running task")
    t.start(task: "A", seconds: 600, now: t0)
    check(["done", "cancel", "add", "less", "pause", "break"].allSatisfy { noOpReason($0, t, now: t0) == nil } && noOpReason("resume", t, now: t0) != nil, "running: only resume is a no-op")
    check(taskRunning(t, now: at(10)) && !taskRunning(t, now: at(700)), "a running task, until its time is long gone")
    check(noOpReason("less", t, now: at(560)) != nil, "under a minute left: nothing to remove")
    t.pause(now: at(100))
    check(noOpReason("pause", t, now: at(100)) == "A is already paused." && noOpReason("resume", t, now: at(100)) == nil && taskRunning(t, now: at(9999)), "paused")
    var b = TimerCore(); b.start(task: "Break", seconds: 300, kind: .rest, now: t0)
    check(noOpReason("break", b, now: t0) != nil && !taskRunning(b, now: t0) && noOpReason("done", b, now: t0) == nil, "a break is not a task")
    let hid = placeLines(snap, share: false).joined(separator: "\n"), shown = placeLines(snap, share: true).joined(separator: "\n")
    check(hid.contains("Apps: Firefox") && hid.contains("Tabs: 2, files: 1") && hid.contains(hiddenDetails), "hidden: app names and counts")
    check(!hid.contains("http") && !hid.contains("Doc") && !hid.contains("Data") && !hid.contains("/a.pdf"), "hidden: no URLs, titles or paths")
    check(shown.contains("Last: Firefox: Doc") && shown.contains("<https://x.com/a>") && shown.contains("File: /a.pdf") && !shown.contains(hiddenDetails), "shared: everything")
}

// Never record
do {
    let list = neverList(" bank.com, Messages ,, https://Mail.Google.com/mail , messages")
    check(list == ["bank.com", "Messages", "https://Mail.Google.com/mail"], "never list \(list)")
    check(neverRecords(url: "https://www.bank.com/login?x=1", list) && neverRecords(url: "https://secure.bank.com:8443/", list) && neverRecords(url: "http://BANK.com", list), "host and subdomains")
    check(!neverRecords(url: "https://notbank.com/", list) && !neverRecords(url: "https://bank.com.evil.io/", list) && !neverRecords(url: "https://example.com/bank.com", list), "other hosts are not caught")
    check(neverRecords(url: "https://mail.google.com/mail/u/0", list) && !neverRecords(url: "https://docs.google.com/d/1", list), "an entry may be a pasted address")
    check(neverRecords(app: "messages", list) && neverRecords(app: "Chat", id: "bank.com", list) && !neverRecords(app: "Message", list) && !neverRecords(app: "Notes", []), "apps by name or identifier")
    check(neverRecords(file: "/Users/a/Bank.com statements/q3.pdf", list) && !neverRecords(file: "/Users/a/report.pdf", list) && !neverRecords(file: "/a/b", ["a"]), "files by path")
    let full = Snapshot(apps: [AppRef(id: "org.mozilla.firefox", name: "Firefox"), AppRef(id: "com.apple.MobileSMS", name: "Messages")],
                        tabs: [Tab(browser: "org.mozilla.firefox", title: "My Bank", url: "https://www.bank.com/a"), Tab(browser: "org.mozilla.firefox", title: "Doc", url: "https://docs.google.com/d/1")],
                        files: ["/a/messages/x.txt", "/a.pdf"], last: "Firefox: My Bank - Mozilla Firefox")
    let clean = scrub(full, never: list)
    check(clean.apps.map(\.name) == ["Firefox"] && clean.tabs.map(\.title) == ["Doc"] && clean.files == ["/a.pdf"] && clean.last == nil, "scrub drops what is listed")
    check(scrub(full, never: []) == full && scrub(full, never: ["  "]) == full && scrub(snap, never: list) == snap, "nothing listed, nothing dropped")
    check(scrub(full, never: ["Firefox"]).tabs.isEmpty && scrub(full, never: ["org.mozilla.firefox"]).tabs.isEmpty && scrub(full, never: ["Firefox"]).last == nil, "a listed browser takes its tabs along")
    check(privateWindow("Cats - YouTube - Mozilla Firefox Private Browsing") && privateWindow("Inbox - Google Chrome (Incognito)") && !privateWindow("Q3 report - Google Docs"), "private windows by title")
}

// Forgetting
do {
    let all = [ses("Write report", 25, 30, .done), ses("Emails", 15, 15, .done, 1), ses("write report ", 25, 20, .stopped, 2, snap: snap), ses("Writing reports", 25, 30, .done, 3)]
    check(recentTaskNames(all) == ["Writing reports", "write report ", "Emails"], "recent names, newest first, once each")
    check(recentTaskNames((0..<20).map { ses("Task \($0)", 5, 5, .done) }).count == 12, "at most twelve")
    let left = forgetting("Write Report", in: all)
    check(left.map(\.task) == ["Emails", "Writing reports"] && left.allSatisfy { $0.snapshot == nil }, "forgets that exact task and what it had open")
    check(usualMinutes(for: "Write report", in: forgetting("Write report", in: hist), now: day0) == nil, "its estimate goes with it")
    let csv = "finished_at,minutes,task\n2026-01-01T10:00:00Z,25,\"Write report\"\n2026-01-01T11:00:00Z,15,\"Emails, \"\"urgent\"\"\"\n2026-01-02T10:00:00Z,30,\"write report\"\n"
    check(csvForgetting("Write report", in: csv) == "finished_at,minutes,task\n2026-01-01T11:00:00Z,15,\"Emails, \"\"urgent\"\"\"\n", "history log forgets the task")
    check(csvForgetting("Emails, \"urgent\"", in: csv).split(separator: "\n").count == 3 && csvForgetting("task", in: csv) == csv, "quoted names, and the heading stays")
}
// Renaming
do {
    check(newTaskName("  HubSpot research \n", from: "Hotspot") == "HubSpot research" && newTaskName("   ", from: "A") == nil && newTaskName("A ", from: "A") == nil, "names are trimmed; empty or unchanged cancels")
    check(newTaskName("hubspot", from: "HubSpot") == "hubspot" && newTaskName("Write report 20m", from: "A") == "Write report 20m" && newTaskName("a\nb", from: "") == "a b", "a case fix counts, a time stays text, one line")
    let all = [ses("Learning about Hotspot", 25, 30, .done, parked: ["Pay bill"]), ses("Emails", 15, 15, .done, 1), ses("learning about hotspot ", 25, 20, .stopped, 2, snap: snap), ses("Hotspot notes", 25, 30, .done, 3)]
    let moved = renaming("Learning about Hotspot", to: "Learning about HubSpot", in: all)
    check(moved.map(\.task) == ["Learning about HubSpot", "Emails", "Learning about HubSpot", "Hotspot notes"], "every session of that name, nothing else")
    check(moved.map(\.snapshot) == all.map(\.snapshot) && moved.map(\.parked) == all.map(\.parked) && moved.map(\.id) == all.map(\.id) && moved.map(\.spent) == all.map(\.spent), "snapshots, parked notes and minutes untouched")
    let merge = [ses("HubSpot calls", 20, 20, .done), ses("Hotspot calls", 20, 22, .done, 1), ses("Hotspot calls", 20, 24, .done, 2)]
    check(usualMinutes(for: "HubSpot calls", in: merge, now: day0) == nil && usualMinutes(for: "HubSpot calls", in: renaming("hotspot calls", to: "HubSpot calls", in: merge), now: day0)?.count == 3, "an existing name merges, so estimates count both")
    let csv = "finished_at,minutes,task\n2026-01-01T10:00:00Z,25,\"Write report\"\n2026-01-01T11:00:00Z,15,\"Emails, \"\"urgent\"\"\"\nodd line\n2026-01-02T10:00:00Z,30,\"write report \"\n"
    let out = csvRenaming("Write report", to: "Q3 \"final\", v2", in: csv)
    check(out == "finished_at,minutes,task\n2026-01-01T10:00:00Z,25,\"Q3 \"\"final\"\", v2\"\n2026-01-01T11:00:00Z,15,\"Emails, \"\"urgent\"\"\"\nodd line\n2026-01-02T10:00:00Z,30,\"Q3 \"\"final\"\", v2\"\n", "history log renames, quoted right")
    check(csvRenaming("Emails, \"urgent\"", to: "Mail", in: csv).contains("15,\"Mail\"\nodd line") && csvRenaming("task", to: "X", in: csv) == csv && csvRenaming("Nope", to: "X", in: csv) == csv, "quoted names, the heading and other rows stay")
    check(csvRenaming("A", to: "B", in: "finished_at,minutes,task\n1,2,\"A\"") == "finished_at,minutes,task\n1,2,\"B\"", "no newline at the end stays so")
    // The waiting task's row, renamed the same way, can still be taken back.
    let row = "2026-01-03T10:00:00Z,12,\(csvField("Write report"))\n"
    check(csvDroppingLast(csvRenaming("Write report", to: "HubSpot", in: row), from: csvRenaming("Write report", to: "HubSpot", in: csv + row)) == csvRenaming("Write report", to: "HubSpot", in: csv), "a renamed break row is still taken back")
    check(recentsRenaming("Hotspot", to: "HubSpot", in: ["25\tHotspot", "15\tEmails", "20\tHubSpot", "10\thotspot"]) == ["25\tHubSpot", "15\tEmails"], "Start Again renamed, the name once")
    check(recentsRenaming("Hotspot", to: "Emails", in: ["15\tEmails", "25\tHotspot"]) == ["15\tEmails"] && recentsRenaming("X", to: "Y", in: ["5\tA"]) == ["5\tA"], "merging keeps the newest, others stay")
    check(linkGate("rename", trusted: true) == .act && linkGate("rename", trusted: false) == .ignore, "renaming by link needs the token")
    check(needsConfirm(.rename("HubSpot"), active: true), "a sentence without the token asks before renaming")
}
say("Rename this to HubSpot outreach", .rename("HubSpot outreach")); say("Rename the task to HubSpot", .rename("HubSpot")); say("rename it to hubspot", .rename("Hubspot"), active: false)
say("Can you rename my task to HubSpot, please?", .rename("HubSpot")); say("Call it HubSpot", .rename("HubSpot")); say("Call this task HubSpot research", .rename("HubSpot research"))
say("Change the name to HubSpot", .rename("HubSpot")); say("Change the name of this task to HubSpot", .rename("HubSpot")); say("Change my task's name to HubSpot", .rename("HubSpot"))
say("Change the task name to “HubSpot”.", .rename("HubSpot")); say("Rename this to Write report 20 minutes", .rename("Write report 20 minutes"))
say("Change it to 20 minutes", .setTotal(20)); say("Call it done", .done); say("Rename the files", .start(task: "Rename the files", minutes: nil), active: false)
say("Call the bank", .start(task: "Call the bank", minutes: nil)); say("Call the bank", .start(task: "Call the bank", minutes: nil), active: false)
say("Call mom for 10 minutes", .start(task: "Call mom", minutes: 10), active: false)
check(renameRequest("Call it 20 minutes") == nil && renameRequest("Call it a day") == nil && renameRequest("Change the name to") == nil, "a time or a figure of speech is no name")
// Focus mode: tab limits
do {
    var three = TabLimit(most: 3)
    check(three.extra(in: ["1", "2", "3"]).isEmpty && three.extra(in: ["1", "2", "3", "4"]) == ["4"], "the limit is a setting")
    var warn = TabLimit(most: 4)
    check(warn.unwarned(in: ["1", "2", "3", "4"]).isEmpty && warn.unwarned(in: ["1", "2", "3", "4", "5"]) == ["5"], "warns about the fifth tab")
    check(warn.unwarned(in: ["1", "2", "3", "4", "5"]).isEmpty, "once, though it stays open")
    check(warn.unwarned(in: ["1", "2", "3", "4", "5", "6"]) == ["6"], "a sixth is new news")
    check(warn.unwarned(in: ["2", "3", "4", "5", "6"]).isEmpty && warn.unwarned(in: ["2", "3", "4", "5", "6", "7"]) == ["7"], "closing one makes room for a warned tab")
    var count = CountLimit(most: 4)
    check(!count.opened(2) && !count.opened(4) && count.opened(5) && !count.opened(5), "count: the fifth tab, once")
    check(!count.opened(4) && !count.opened(3) && !count.opened(4) && count.opened(5), "count: room again below the limit")
    var busy = CountLimit(most: 4)
    check(!busy.opened(7) && busy.opened(8) && !busy.opened(6) && busy.opened(7), "count: tabs open at the start are allowed until closed")
    check(insertedIndex(old: ["a", "b", "c"], new: ["a", "b", "c", "d"]) == 3 && insertedIndex(old: ["a", "b", "c"], new: ["a", "x", "b", "c"]) == 1, "finds the new tab, even beside the current one")
    check(insertedIndex(old: [], new: ["a"]) == 0 && insertedIndex(old: ["a", "b"], new: ["a", "c", "d"]) == nil && insertedIndex(old: ["a"], new: ["a"]) == nil, "nothing when more changed")
    check(overLimitText(5) == "That's tab 5. Close one?", "the warning")
}

// Settings
do {
    check(HotKey.standard.label == "⌃⌥T" && HotKey.standard.isUsable, "the standard shortcut")
    let k = HotKey(keyCode: 49, key: "Space", command: true, shift: true)
    check(k.label == "⇧⌘Space" && k.isUsable && !HotKey(keyCode: 17, key: "T", shift: true).isUsable && !HotKey(keyCode: 17, key: "T").isUsable, "a shortcut needs ⌘, ⌥ or ⌃")
    check((try? JSONDecoder().decode(HotKey.self, from: JSONEncoder().encode(k))) == k, "shortcut round trips")
    check(focusApps(nil) == 3 && focusApps(2) == 2 && focusApps(4) == 4 && focusApps(9) == 3, "apps kept: 2, 3 or 4")
    check(tabLimit(nil) == 4 && tabLimit(0) == 0 && tabLimit(8) == 8 && tabLimit(5) == 4, "tab limit choices")
    check(firstLaunchDefaults(launchedBefore: false) == ["wakePhrase": false, "focusMode": false], "a new install starts quiet")
    check(firstLaunchDefaults(launchedBefore: true) == ["wakePhrase": true], "an update keeps the wake phrase")
    check(!defaultAlwaysAllowed.contains("com.electron.wispr-flow") && defaultAlwaysAllowed.contains("com.apple.Terminal") && defaultAlwaysAllowed.contains("us.zoom.xos"), "always allowed: calls and terminals")
    check(defaultAlwaysAllowed.allSatisfy { knownAppNames[$0] != nil }, "every default has a name")
    let term = "com.apple.Terminal", code = "com.microsoft.VSCode", safari = "com.apple.Safari", me = "ai.notagoldfish"
    let ex = systemAllowed.union(defaultAlwaysAllowed), all: Set = [term, code, safari, me, "com.apple.finder", "com.apple.systempreferences"]
    check(isPlace(term, allowed: [], exempt: ex, me: me) && isPlace(code, allowed: [code], exempt: ex, me: me) && !isPlace(safari, allowed: [code], exempt: ex, me: me), "a place is kept or always allowed")
    check(!isPlace("com.apple.finder", allowed: ["com.apple.finder"], exempt: ex, me: me) && !isPlace("com.apple.systempreferences", allowed: [], exempt: ex, me: me) && !isPlace(me, allowed: [me], exempt: ex.union([me]), me: me), "never Finder, System Settings or this app")
    check(backTo(place: term, current: nil, allowed: [], exempt: ex, me: me, running: all) == term, "only Terminal used: back to Terminal")
    check(backTo(place: term, current: nil, allowed: [], exempt: ex, me: me, running: []) == nil, "nothing running: open nothing")
    check(backTo(place: nil, current: nil, allowed: [], exempt: ex, me: me, running: all) == nil, "no place: never Finder")
    check(backTo(place: "com.apple.finder", current: "com.apple.systempreferences", allowed: [], exempt: ex, me: me, running: all) == nil, "Finder and System Settings are never chosen")
    check(backTo(place: safari, current: safari, allowed: [code], exempt: ex, me: me, running: all) == code, "a removed app is never chosen")
    check(backTo(place: term, current: code, allowed: [safari, code], exempt: ex, me: me, running: all) == term, "the place comes first")
    check(backTo(place: term, current: code, allowed: [safari, code], exempt: ex, me: me, running: [safari]) == safari, "then the latest running allowed app")
    check(lockedText(apps: [], place: "Terminal") == "Locked: Terminal until you finish." && lockedText(apps: ["Xcode", "Safari"], place: "Terminal") == "Locked: Xcode + Safari until you finish."
          && lockedText(apps: [], place: nil) == "Locked: everything until you finish.", "locked message names the place when no app was kept")
}

// Task name autocomplete
do {
    let now = day0
    let past = [ses("Write report", 25, 25, .done, -24 * 60), ses("Write report", 25, 25, .done, -24 * 50), ses("Write report", 25, 25, .done, -24 * 40),
                ses("Write release notes", 25, 25, .done, -1), ses("Emails", 15, 15, .done, -2), ses("emails", 15, 15, .done, -3), ses("Call mom", 10, 10, .done, -24 * 200)]
    let ranked = rankedTaskNames(past, now: now)
    check(ranked.first == "Emails" && ranked.filter { $0.lowercased() == "emails" }.count == 1, "frequent and recent first, once each \(ranked)")
    check(ranked.firstIndex(of: "Write release notes")! < ranked.firstIndex(of: "Write report")!, "recent beats old \(ranked)")
    check(completeTask("Write re", from: ranked) == TaskCompletion(name: "Write release notes", rest: "lease notes"), "inline completion")
    check(completeTask("write rep", from: ranked) == TaskCompletion(name: "Write report", rest: "ort"), "any case, the stored spelling wins")
    check(completeTask("em", from: ranked) == TaskCompletion(name: "Emails", rest: "ails"), "two letters are enough")
    check(completeTask("report", from: ranked) == TaskCompletion(name: "Write report", rest: nil), "matches a word")
    check(completeTask("notes rel", from: ranked) == TaskCompletion(name: "Write release notes", rest: nil), "words in any order")
    check(completeTask("e", from: ranked) == nil && completeTask("Emails", from: ranked) == nil && completeTask("zz", from: ranked) == nil, "nothing for one letter, an exact name or no match")
    check(completeTask("Write re 20m", from: ranked) == nil && completeTask("  em", from: ranked) == nil, "not once a length is typed")
    check(completeTask("Write ", from: ranked)?.rest == "release notes", "a trailing space still completes")
}

// Agents: hooks
do {
    let n = hookLine(Data(#"{"session_id":"s1","cwd":"/Users/me/code/notagoldfish","hook_event_name":"Notification","message":"Claude needs\nyour permission to use Bash","prompt":"secret"}"#.utf8), now: t0, app: "com.apple.Terminal")
    check(n == AgentLine(time: t0, session: "s1", folder: "/Users/me/code/notagoldfish", name: "notagoldfish", event: "Notification",
                         message: "Claude needs your permission to use Bash", app: "com.apple.Terminal"), "hook: a notification, on one line \(String(describing: n))")
    let p = hookLine(Data(#"{"session_id":"s1","cwd":"/x/api","hook_event_name":"UserPromptSubmit","prompt":"the secret plan"}"#.utf8), now: t0)
    check(p?.event == "UserPromptSubmit" && p?.message == nil && p?.name == "api", "hook: a prompt is never kept")
    check(hookLine(Data(#"{"session_id":"s1","cwd":"/x","hook_event_name":"PreToolUse"}"#.utf8), now: t0) == nil, "hook: other events are not written")
    check(hookLine(Data("not json".utf8), now: t0) == nil && hookLine(Data(), now: t0) == nil, "hook: no input, no line")
    check(folderName("/a/b/") == "b" && folderName("") == "agent", "folder names")
    check(terminalApp(["__CFBundleIdentifier": "com.googlecode.iterm2", "TERM_PROGRAM": "Apple_Terminal"]) == "com.googlecode.iterm2"
          && terminalApp(["TERM_PROGRAM": "Apple_Terminal"]) == "com.apple.Terminal" && terminalApp(["__CFBundleIdentifier": "a b;rm"]) == nil
          && terminalApp([:]) == nil, "the terminal's app")
    let back = decodeLines(String(decoding: encodeLine(n!)!, as: UTF8.self) + "\nbroken\n", as: AgentLine.self)
    check(back == [n!], "lines round trip, a bad one is skipped")
    check(trimmedLog("a\nb\nc\nd\n", keep: 2, over: 3) == "c\nd\n" && trimmedLog("a\nb\nc\n", keep: 2, over: 3) == nil, "log trimming")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("goldfish-agents-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let log = dir.appendingPathComponent("agents.jsonl")
    for i in 0..<9 { appendLine(encodeLine(AgentLine(time: at(Double(i)), session: "s\(i)", folder: "/x", name: "x", event: "Stop"))!, to: log, keep: 5, over: 8) }
    let kept = decodeLines(readText(log), as: AgentLine.self)
    check(kept.count == 5 && kept.first?.session == "s4" && kept.last?.session == "s8", "the log stays bounded \(kept.map(\.session))")
    try? FileManager.default.removeItem(at: dir)
    let snippet = hooksJSON(command: shellQuoted("/Applications/Not A Goldfish.app/Contents/MacOS/goldfish-mcp") + " hook")
    let obj = (try? JSONSerialization.jsonObject(with: Data(snippet.utf8))) as? [String: [String: [[String: [[String: String]]]]]]
    check(obj?["hooks"]?.keys.sorted() == agentEvents.sorted()
          && obj?["hooks"]?["Stop"]?.first?["hooks"]?.first?["command"] == "'/Applications/Not A Goldfish.app/Contents/MacOS/goldfish-mcp' hook", "hooks snippet")
    check(shellQuoted("it's") == #"'it'\''s'"#, "shell quoting")
}

// Agents: states, with you, pings
do {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    func ev(_ s: Double, _ session: String, _ event: String, _ folder: String = "/code/api", _ message: String? = nil) -> AgentLine {
        AgentLine(time: at(s), session: session, folder: folder, name: folderName(folder), event: event, message: message, app: "com.apple.Terminal")
    }
    let log = [ev(0, "a", "SessionStart"), ev(10, "a", "UserPromptSubmit"), ev(100, "a", "Notification", "/code/api", "Needs permission"),
               ev(160, "a", "Notification", "/code/api", "Still needs it"), ev(400, "a", "Stop"), ev(500, "a", "Notification"), ev(800, "a", "UserPromptSubmit"), ev(900, "a", "Stop")]
    let a = agentStates(log, now: at(1000), calendar: utc)
    check(a.count == 1 && a[0].state == .done && a[0].turnsToday == 2 && a[0].waitedToday == 600 && a[0].lastPrompt == at(800), "a session replayed: waits and turns \(a)")
    let waiting = agentStates(Array(log.prefix(4)), now: at(400), calendar: utc)[0]
    check(waiting.state == .waiting && waiting.since == at(100) && waiting.message == "Still needs it" && waiting.waitedToday == 300, "asking again is the same wait")
    let quiet = agentStates(Array(log.prefix(3)), now: at(100 + 3 * 3600), calendar: utc)[0]
    check(quiet.state == .ended && quiet.waitedToday == 7200, "two quiet hours end it, and the wait stops counting there")
    check(agentStates([ev(0, "b", "SessionStart"), ev(9, "b", "SessionEnd")], now: at(10))[0].state == .ended, "session end")

    check(agentWithYou(folder: "/code/api", name: "api", lastPrompt: at(-300), task: "Write report", blockStart: at(0), marked: []), "typed to just before the block")
    check(!agentWithYou(folder: "/code/api", name: "api", lastPrompt: at(-1200), task: "Write report", blockStart: at(0), marked: []), "typed to long before: background")
    check(agentWithYou(folder: "/code/api", name: "api", lastPrompt: nil, task: "Write report", blockStart: at(0), marked: ["/code/api"]), "marked With me")
    check(folderMatchesTask("api-server", "API docs") && folderMatchesTask("notagoldfish", "Fix the goldfish ring") && !folderMatchesTask("web", "Write report")
          && !folderMatchesTask("notagoldfish", "Fix it"), "folder names like the task")

    let before = agentStates(Array(log.prefix(2)), now: at(50)), after = agentStates(Array(log.prefix(3)), now: at(101))
    var said = Set<String>()
    check(agentNudges(before: before, after: after, focusing: true, withYou: { _ in true }, nudged: &said, now: at(101)).map { $0.text } == ["api is waiting on you."], "with you: told at once")
    check(agentNudges(before: after, after: after, focusing: true, withYou: { _ in true }, nudged: &said, now: at(102)).isEmpty, "told once")
    said = []
    check(agentNudges(before: before, after: after, focusing: true, withYou: { _ in false }, nudged: &said, now: at(101)).isEmpty, "background: no bubble at first")
    check(backgroundWaiting(after, focusing: true, withYou: { _ in false }) == 1 && backgroundWaiting(after, focusing: false, withYou: { _ in false }) == 0, "the dot counts background waits during focus only")
    let later = agentStates(Array(log.prefix(4)), now: at(700))
    check(agentNudges(before: after, after: later, focusing: true, withYou: { _ in false }, nudged: &said, now: at(700)).map { $0.text } == ["api has been waiting 10 min."], "one gentle word at ten minutes")
    check(agentNudges(before: later, after: later, focusing: true, withYou: { _ in false }, nudged: &said, now: at(900)).isEmpty, "once per wait")
    said = []
    check(agentNudges(before: before, after: after, focusing: false, withYou: { _ in false }, nudged: &said, now: at(101)).count == 1, "no focus: every wait is told")
    check(waitingLine(after) == "api is waiting" && waitingLine(before) == nil, "the line under the time")
    let two = agentStates([ev(0, "a", "Notification"), ev(1, "b", "Notification", "/code/web"), ev(2, "c", "Notification", "/code/cli")], now: at(3))
    check(waitingLine(two) == "api +2 waiting" && waitingLine(Array(two.prefix(2))) == "api, web waiting", "several waiting")
    check(agentStatusText(after[0], now: at(461), withYou: false) == "api: waiting on you for 6 min (Needs permission)", "status text \(agentStatusText(after[0], now: at(461), withYou: false))")

    let acts = agentActivity(log, from: at(0), to: at(1000), now: at(1000))
    check(acts == [AgentActivity(name: "api", folder: "/code/api", app: "com.apple.Terminal", turns: 2, waited: 600)], "activity over a stretch")
    check(agentsText([AgentActivity(name: "notagoldfish", folder: "/n", turns: 6, waited: 840)]) == "Agents: notagoldfish finished 6 turns, waited on you 14 min in all.", "the recap line")
    check(agentsText([AgentActivity(name: "api", folder: "/a", turns: 1), AgentActivity(name: "web", folder: "/w")]) == "Agents: api finished 1 turn.", "only finished turns are named")
    check(agentsText([]) == nil && agentsText([AgentActivity(name: "web", folder: "/w")]) == "Agents: web was busy.", "no activity, no line")
    check(activityText(acts[0]) == "waited 10 min, finished 2 turns" && activityText(AgentActivity(name: "x", folder: "/x", turns: 1)) == "finished 1 turn", "break card rows")
    check(agentsDayText(log, now: at(1000), calendar: utc) == "Agents: api finished 2 turns, waited on you 10 min in all.", "today's agents")
    check(agentsDayText(log, now: at(1000 + 2 * 86400), calendar: utc) == nil, "another day, no agents line")
    var r = Recap(); r.focused = 30; r.agents = agentsText(acts)
    check(recapText(r, day: "Fri").hasSuffix("Agents: api finished 2 turns, waited on you 10 min in all."), "the recap says it")
    var w = Insights(); w.agents = "Agents: api finished 2 turns."
    check(weeklyText(w).contains("\nAgents: api finished 2 turns.\nNext week:"), "the week says it")
}

// Agents: questions
do {
    let q1 = QuestionLine(time: at(0), id: "q1", folder: "/code/api", name: "api", question: "Deploy to staging?", urgency: "now")
    let q2 = QuestionLine(time: at(5), id: "q2", folder: "/code/web", name: "web", question: "Rename the page?", urgency: nil)
    let a1 = QuestionLine(time: at(9), id: "q1", folder: "/code/api", name: "api", answer: "approved")
    let a1again = QuestionLine(time: at(10), id: "q1", folder: "/code/api", name: "api", answer: "dismissed")
    let qs = foldQuestions(decodeLines([q1, q2, a1, a1again].map { String(decoding: encodeLine($0)!, as: UTF8.self) }.joined(separator: "\n"), as: QuestionLine.self))
    check(qs.map(\.status) == [.approved, .waiting] && qs[1].urgency == "at_break" && qs[0].urgency == "now", "questions and their first answer")
    check(asksNow(urgency: "now", focusing: true, withYou: true) && !asksNow(urgency: "now", focusing: true, withYou: false)
          && !asksNow(urgency: "at_break", focusing: true, withYou: true) && asksNow(urgency: "at_break", focusing: false, withYou: false), "when a question is shown")
    var c = TimerCore(); c.start(task: "A", seconds: 600, now: t0)
    check(focusBlockOn(c), "a running task is a focus block")
    c.pause(now: at(1)); check(focusBlockOn(c), "a paused one too")
    var b = TimerCore(); b.start(task: "Break", seconds: 300, kind: .rest, now: t0)
    check(!focusBlockOn(b) && !focusBlockOn(TimerCore()), "a break or nothing is not")
    let s = StateFile(timer: c, shareDetails: false, blockStart: at(-60), withYou: ["/code/api"])
    check(decodeState(encodeState(s)!) == s, "the block and the marks round trip in state.json")
}

// The data folder, renamed from OneTask
do {
    let home = URL(fileURLWithPath: "/Users/me"), lib = "/Users/me/Library/Application Support/"
    let f = dataFolders(env: [:], home: home)
    check(f.new.path == lib + "Not A Goldfish" && f.old?.path == lib + "OneTask", "the folder carries the app's name, OneTask was before")
    let suite = dataFolders(env: ["ONETASK_SUITE": "t1"], home: home), given = dataFolders(env: ["GOLDFISH_DATA": "/x/d", "ONETASK_SUITE": "t1"], home: home)
    check(suite.new.path == lib + "t1" && suite.old == nil, "a test profile keeps its own folder")
    check(given.new.path == "/x/d" && given.old == nil, "GOLDFISH_DATA wins")
    check(dataFolderStep(newExists: false, oldExists: true, canMove: true) == .moveOld && dataFolderStep(newExists: false, oldExists: true, canMove: false) == .useOld
          && dataFolderStep(newExists: true, oldExists: true, canMove: true) == .useNew && dataFolderStep(newExists: false, oldExists: false, canMove: true) == .useNew
          && dataFolderStep(newExists: true, oldExists: false, canMove: true) == .useNew, "the move decision")
    struct Stuck: Error {}
    check(settleDataFolder(f, canMove: true, exists: { $0 == f.old }, move: { _, _ in throw Stuck() }) == f.old, "a failed move keeps the old folder in use")

    let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("goldfish-folder-\(UUID().uuidString)")
    let real = DataFolders(new: root.appendingPathComponent("Not A Goldfish"), old: root.appendingPathComponent("OneTask"))
    func put(_ dir: URL, _ text: String) {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: dir.appendingPathComponent("memory.json"))
    }
    func memory(_ dir: URL) -> String? { (try? Data(contentsOf: dir.appendingPathComponent("memory.json"))).map { String(decoding: $0, as: UTF8.self) } }
    put(real.old!, "old")
    check(settleDataFolder(real, canMove: false) == real.old && memory(real.old!) == "old" && !fm.fileExists(atPath: real.new.path), "the MCP server reads the old folder and moves nothing")
    check(settleDataFolder(real, canMove: true) == real.new && memory(real.new) == "old" && !fm.fileExists(atPath: real.old!.path), "the app moves the old folder across")
    check(settleDataFolder(real, canMove: true) == real.new && memory(real.new) == "old", "moved once, then left alone")
    put(real.old!, "older")
    check(settleDataFolder(real, canMove: true) == real.new && memory(real.new) == "old" && memory(real.old!) == "older", "both there: the new one wins, the old one is untouched")
    try? fm.removeItem(at: root)
}

// Time's up keeps Focus mode until the alarm gives up
do {
    var c = TimerCore(); c.start(task: "A", seconds: 600, now: t0)
    check(focusWanted(c, now: at(10)), "running: focus mode on")
    _ = c.tick(now: at(600))
    check(focusWanted(c, now: at(601)) && focusWanted(c, now: at(600 + 604)), "time's up keeps it while the alarm rings")
    check(!focusWanted(c, now: at(600 + 605)) && !focusWanted(c, now: at(99999)), "released when the alarm gives up, or after sleeping past it")
    c.extend(300, now: at(2000)); check(focusWanted(c, now: at(2001)), "time added: on again")
    c.pause(now: at(2010)); check(!focusWanted(c, now: at(2011)), "paused: off")
    var b = TimerCore(); b.start(task: "Break", seconds: 300, kind: .rest, now: t0); check(!focusWanted(b, now: at(1)), "a break: off")
    _ = b.tick(now: at(300)); check(!focusWanted(b, now: at(301)), "break's over: off")
    check(!focusWanted(TimerCore(), now: t0), "nothing on: off")
    check(isRinging(overtimeSecond: alarmGivesUp - 1) && !isRinging(overtimeSecond: alarmGivesUp), "the alarm and the lock give up together")
}

// Warnings before zero
do {
    check(endWarningDue(before: 61, now: 60, total: 1500, handled: []) == 60, "a minute left")
    check(endWarningDue(before: 60.4, now: 59.6, total: 1500, handled: []) == 60, "a minute left between ticks")
    check(endWarningDue(before: 59, now: 58, total: 1500, handled: []) == nil, "nothing between points")
    check(endWarningDue(before: 31, now: 30, total: 1500, handled: [60]) == 30, "the 30 second one after the first")
    check(endWarningDue(before: 31, now: 30, total: 1500, handled: [30]) == nil, "I'm good skips the 30 second one")
    check(endWarningDue(before: 61, now: 60, total: 1500, handled: [30]) == nil, "a later point covers the earlier")
    check(endWarningDue(before: 61, now: 25, total: 1500, handled: []) == 30, "slept past both: only one")
    check(endWarningDue(before: 65, now: 40, total: 1500, handled: []) == 60, "held back by another question, shown when it closes")
    check(endWarningDue(before: 65, now: 0, total: 1500, handled: []) == nil, "never at zero")
    check(endWarningDue(before: 61, now: 60, total: 170, handled: []) == nil, "none for tasks under 3 minutes")
    check(endWarningDue(before: 60, now: 59, total: 600, handled: []) == nil, "set to exactly a minute: no first warning")
    check(endWarningText(60) == "1 minute left. Need more?" && endWarningText(30) == "30 seconds left. Need more?", "warning texts")
}

// Back to task takes the history row back
do {
    let head = "finished_at,minutes,task\n", row = "2026-01-01T10:00:00Z,25,\"A\"\n"
    check(csvDroppingLast(row, from: head + row) == head, "the row just written goes")
    check(csvDroppingLast(row, from: head + row + "2026-01-01T10:01:00Z,5,\"B\"\n") == nil, "not if something came after")
    check(csvDroppingLast(row, from: head + "x" + row) == nil && csvDroppingLast("", from: head) == nil, "only a whole row")
}

// A break is a pause: its task comes back with the time it had left
do {
    // 15 minutes into 30, a 5 minute break; the check 3 minutes in.
    var c = TimerCore(); c.start(task: "Write", seconds: 1800, now: t0)
    let b1 = BreakFrom(task: "Write", at: at(900), spent: c.elapsed(now: at(900)), row: nil, left: c.remaining(now: at(900)), total: c.total)
    guard let r = resumeAfterBreak(b1, now: at(1080)) else { check(false, "a break with time left resumes"); exit(1) }
    check(r.core.task == "Write" && r.core.kind == .focus && r.core.phase == .running && r.core.remaining(now: at(1080)) == 900, "the same task, at once, with exactly the time left")
    check(r.core.total == 1800 && r.core.fractionLeft(now: at(1080)) == 0.5 && r.core.elapsed(now: at(1080)) == 900 && r.carried == 0, "the ring goes on from where it was")
    check(resumeAfterBreak(b1, now: at(900 + 86400))?.core.remaining(now: at(900 + 86400)) == 900, "however long the break was")
    check(focusWanted(r.core, now: at(1081)), "Focus mode comes back")
    check(breakMinutes(afterFocus: r.core.elapsed(now: at(1080)) + r.carried, sessionsToday: 1) == 5, "the next break counts the focus time so far")
    // A second break, 10 minutes later, and the end.
    let b2 = BreakFrom(task: "Write", at: at(1680), spent: r.core.elapsed(now: at(1680)) + r.carried, row: nil, left: r.core.remaining(now: at(1680)), total: r.core.total)
    let r2 = resumeAfterBreak(b2, now: at(2000))!
    check(r2.core.remaining(now: at(2000)) == 300 && r2.core.elapsed(now: at(2000)) == 1500, "several breaks in one task")
    var end = r2.core; _ = end.tick(now: at(2300))
    check(end.elapsed(now: at(2300)) == 1800, "at the end the timer holds all the focus time, once")
    check(endWarningDue(before: 61, now: 60, total: r2.core.total, handled: []) == 60, "the 1 minute warning after a resume")
    // Paused before the break, and focus time carried from an earlier carry on at time's up.
    var p = TimerCore(); p.start(task: "P", seconds: 600, now: t0); p.pause(now: at(100))
    let bp = BreakFrom(task: "P", at: at(200), spent: p.elapsed(now: at(200)) + 300, row: nil, left: p.remaining(now: at(200)), total: p.total)
    let rp = resumeAfterBreak(bp, now: at(500))!
    check(rp.core.phase == .running && rp.core.remaining(now: at(500)) == 500 && rp.carried == 300, "paused before the break: resumes running, carried time kept")
    // No time left: the break came at time's up.
    check(resumeAfterBreak(BreakFrom(task: "A", at: t0, spent: 600, row: nil, left: 0, total: 600), now: at(60)) == nil, "time's up: nothing to resume")
    check(resumeAfterBreak(BreakFrom(task: "A", at: t0, spent: 600, row: nil), now: at(60)) == nil, "a break saved before this: nothing to resume")
    let saved = try! JSONEncoder().encode(b1)
    check((try? JSONDecoder().decode(BreakFrom.self, from: saved)) == b1, "the waiting task survives a relaunch")
    check((try? JSONDecoder().decode(BreakFrom.self, from: Data(#"{"task":"A","at":0,"spent":60}"#.utf8)))?.hasTimeLeft == false, "an older saved break still reads")

    // The memory: one session, planned unchanged, spent counted once, rested during the break.
    var s = Session(task: "Write", started: t0, planned: 30)
    s = closeSession(s, .rested, spent: Int((b1.focused / 60).rounded()), at: at(900))
    check(s.outcome == .rested && s.spent == 15, "rested during the break, with the time so far")
    s = reopenSession(s, more: 0, unspent: Int((b1.focused / 60).rounded()))
    check(s.outcome == .open && s.planned == 30 && s.spent == 0 && s.ended == nil, "back: the same session, planned unchanged")
    check(s.spent + Int((r.core.elapsed(now: at(1200)) / 60).rounded()) == 17, "the recap counts the time before and after once")
    s = closeSession(s, .rested, spent: Int((b2.focused / 60).rounded()), at: at(1680))
    s = reopenSession(s, more: 0, unspent: Int((b2.focused / 60).rounded()))
    s = closeSession(s, .done, spent: Int((end.elapsed(now: at(2300)) / 60).rounded()), at: at(2300))
    check(s.outcome == .done && s.spent == 30 && s.planned == 30, "done: 30 of 30 minutes, after two breaks")
    // From time's up, carried on within two minutes: planned grows, spent stays.
    var u = closeSession(Session(task: "A", started: t0, planned: 10), .done, spent: 10, at: at(600))
    u = reopenSession(u, more: 10, unspent: 0)
    check(u.planned == 20 && u.spent == 10 && u.outcome == .open, "carry on from time's up: 10 more planned")

    // history.csv: the row written at the break goes back, so the task ends with one row of all its minutes.
    let head = "finished_at,minutes,task\n", row = "2026-01-01T10:15:00Z,15,\"Write\"\n", last = "2026-01-01T10:38:00Z,30,\"Write\"\n"
    check(csvDroppingLast(row, from: head + row).map { $0 + last } == head + last, "one row, with the full minutes")

    // Assistants see the waiting task.
    var br = TimerCore(); br.start(task: "Break", seconds: 300, kind: .rest, now: t0)
    let st = StateFile(timer: br, waitingTask: "Write", waitingLeft: 900)
    check(encodeState(st).flatMap(decodeState) == st, "state.json keeps the waiting task and its time left")
    check(noOpReason("resume", br, waiting: "Write", now: t0) == nil && noOpReason("resume", br, now: t0) != nil, "resume during a break goes back to the task")
    check(waitingText("Write", left: 900).contains("15:00 left") && waitingText("Write", left: nil).contains("10 min"), "the waiting task in words")
    say("Back to the task", .resume); say("End the break", .done); say("Done", .done)
}
print(fails == 0 ? "ALL PASS" : "\(fails) FAILED"); exit(fails == 0 ? 0 : 1)
