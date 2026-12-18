import AppKit
import SwiftUI

private let fish = Color(red: 0.941, green: 0.408, blue: 0.169)
private let mist = Color(red: 0.373, green: 0.439, blue: 0.420)

/// The Insights window: the week at a glance, from the memory on this Mac.
final class InsightsWindow: NSWindow {
    init(_ data: Insights, start: @escaping (String, Int) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        title = "Insights"
        isReleasedWhenClosed = false
        minSize = NSSize(width: 640, height: 480)
        contentView = NSHostingView(rootView: InsightsView(data: data, start: start))
        center()
    }
}

struct InsightsView: View {
    let data: Insights
    let start: (String, Int) -> Void
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow { tile("Focus by day", "chart.bar.fill") { days }; tile("Your best hours", "sun.max.fill") { hours } }
                    GridRow { tile("Estimates", "clock.arrow.circlepath") { estimates }; tile("Where attention went", "fish") { drifts } }
                    GridRow { tile("Finish rate", "checkmark.circle") { finish }; tile("Keeps coming back", "arrow.uturn.backward") { comebacks } }
                    GridRow { tile("Switching", "arrow.left.arrow.right") { switching }; tile("Parked thoughts", "tray.full") { parked } }
                }
                Text("Worked out from the sessions saved on this Mac. Nothing leaves it.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 26).padding(.top, 20).padding(.bottom, 22)
        }
        .frame(minWidth: 640, minHeight: 480)
        .background(.background)
    }

    // 9. The week in one line, and one thing to try
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("THIS WEEK").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(hoursText(data.thisWeek)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("focused").font(.system(size: 15)).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy summary") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(weeklyText(data), forType: .string); copied = true
                }
            }
            Text([changeText(data.thisWeek, data.lastWeek), "\(data.doneThisWeek) finished", "\(data.activeDays) active day\(data.activeDays == 1 ? "" : "s")"]
                .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                .font(.system(size: 13)).foregroundStyle(.secondary)
            if let a = data.agents { Text(a).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb").foregroundStyle(fish)
                Text(advice(data)).font(.system(size: 13.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(fish.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func tile<C: View>(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(fish)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            content()
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.06)))
    }

    private func note(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func empty(_ s: String) -> some View { note(s).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading) }

    // 1
    private var days: some View {
        let top = max(30, data.days.map(\.minutes).max() ?? 0)
        let f = DateFormatter(); f.dateFormat = "EEEEE"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(data.days.enumerated()), id: \.offset) { i, d in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(i >= 7 ? fish : mist.opacity(0.35))
                            .frame(height: max(2, 70 * CGFloat(d.minutes) / CGFloat(top)))
                            .help("\(hoursText(d.minutes))")
                        Text(f.string(from: d.day)).font(.system(size: 9)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: 88, alignment: .bottom)
            note("Last week \(hoursText(data.lastWeek)), this week \(hoursText(data.thisWeek))." + (data.bestDay.map { " Best day: \(f.weekdaySymbols[Calendar.current.component(.weekday, from: $0.day) - 1]), \(hoursText($0.minutes))." } ?? ""))
        }
    }

    // 2
    private var hours: some View {
        let top = max(1, data.hours.map { $0.done + $0.other }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach([("Finished", true), ("Stopped", false)], id: \.0) { label, done in
                HStack(spacing: 2) {
                    Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                    ForEach(6..<24, id: \.self) { h in
                        let n = done ? data.hours[h].done : data.hours[h].other
                        RoundedRectangle(cornerRadius: 2).fill((done ? fish : mist).opacity(n == 0 ? 0.08 : 0.25 + 0.75 * Double(n) / Double(top)))
                            .frame(height: 16).help("\(hourText(h)): \(n)")
                    }
                }
            }
            HStack { Text("6 AM"); Spacer(); Text("12 PM"); Spacer(); Text("6 PM"); Spacer(); Text("12 AM") }
                .font(.system(size: 9)).foregroundStyle(.secondary).padding(.leading, 48)
            note(bestHoursText(data.hours) ?? "Finish a few more sessions to see your best hours.")
        }
    }

    // 3
    private var estimates: some View {
        VStack(alignment: .leading, spacing: 7) {
            if data.estimates.isEmpty { empty("Needs three finished sessions of the same task.") }
            ForEach(data.estimates.prefix(4), id: \.task) { e in
                let pct = Int(((e.ratio - 1) * 100).rounded())
                HStack {
                    Text(e.task).font(.system(size: 12.5)).lineLimit(1)
                    Spacer()
                    Text(abs(pct) < 15 ? "on target" : "\(abs(pct))% \(pct > 0 ? "over" : "under")")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(abs(pct) < 15 ? .secondary : (pct > 0 ? fish : mist))
                }
                Text("plan \(e.planned) min, takes \(e.spent) · \(e.count) times").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }

    // 4
    private var drifts: some View {
        let top = max(1, data.drifts.first?.minutes ?? 1)
        return VStack(alignment: .leading, spacing: 7) {
            if data.drifts.isEmpty { empty("No drifting this week.") }
            ForEach(data.drifts.prefix(4), id: \.what) { d in
                HStack(spacing: 8) {
                    Text(d.what).font(.system(size: 12.5)).lineLimit(1).frame(width: 90, alignment: .leading)
                    GeometryReader { g in RoundedRectangle(cornerRadius: 3).fill(fish.opacity(0.7)).frame(width: max(4, g.size.width * CGFloat(d.minutes) / CGFloat(top))) }
                        .frame(height: 8)
                    Text(hoursText(d.minutes)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if data.driftThisWeek > 0 || data.driftLastWeek > 0 {
                note("\(hoursText(data.driftThisWeek)) this week" + (data.driftLastWeek > 0 ? ", \(hoursText(data.driftLastWeek)) the week before." : "."))
            }
        }
    }

    // 5
    private var finish: some View {
        let parts: [(String, Outcome, Color)] = [("Done", .done, fish), ("Break first", .rested, fish.opacity(0.45)), ("Switched", .switched, mist.opacity(0.55)), ("Stopped", .stopped, mist.opacity(0.3))]
        let total = max(1, parts.reduce(0) { $0 + (data.outcomes[$1.1] ?? 0) })
        return VStack(alignment: .leading, spacing: 9) {
            if let r = data.finishRate {
                Text("\(Int((r * 100).rounded()))%").font(.system(size: 28, weight: .semibold, design: .rounded))
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(parts, id: \.0) { p in
                            let n = data.outcomes[p.1] ?? 0
                            if n > 0 { Rectangle().fill(p.2).frame(width: max(3, (g.size.width - 6) * CGFloat(n) / CGFloat(total))) }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 4))
                }.frame(height: 10)
                HStack(spacing: 10) {
                    ForEach(parts, id: \.0) { p in
                        if let n = data.outcomes[p.1], n > 0 { Text("\(p.0) \(n)").font(.system(size: 10.5)).foregroundStyle(.secondary) }
                    }
                }
            } else { empty("Shows once three sessions have ended this week.") }
        }
    }

    // 6
    private var comebacks: some View {
        VStack(alignment: .leading, spacing: 7) {
            if data.comebacks.isEmpty { empty("Nothing dragging on. Tasks here span days without being finished.") }
            ForEach(data.comebacks.prefix(4), id: \.task) { c in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.task).font(.system(size: 12.5)).lineLimit(1)
                        Text("\(c.days) days · \(hoursText(c.minutes)) so far").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Start") { start(c.task, max(5, c.planned)) }.controlSize(.small)
                }
            }
        }
    }

    // 7
    private var switching: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: data.switchesPerDay < 10 ? "%.1f" : "%.0f", data.switchesPerDay)).font(.system(size: 28, weight: .semibold, design: .rounded))
                Text("switches a day").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            note("Today \(data.switchesToday). A switch is starting a new task before the last one ended.")
        }
    }

    // 8
    private var parked: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(data.parkedStarted)/\(data.parked)").font(.system(size: 28, weight: .semibold, design: .rounded))
                Text("became tasks").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            note(data.parked == 0 ? "Say “later, …” during a task to park a thought." : "Thoughts parked in the last 30 days, and how many you later started.")
        }
    }
}

// MARK: The weekly card, Sunday evening

struct WeeklyCard: View {
    let data: Insights
    let open: () -> Void
    let close: () -> Void
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "calendar").font(.system(size: 13, weight: .semibold)).foregroundStyle(fish)
                Text("Your week").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).background(Circle().fill(.primary.opacity(0.08))) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hoursText(data.thisWeek)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("focused").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Text([changeText(data.thisWeek, data.lastWeek), "\(data.doneThisWeek) finished"].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                if let b = bestHoursText(data.hours) { line("sun.max", b) }
                if let d = data.drifts.first { line("fish", "Drifted most to \(d.what), \(hoursText(d.minutes)).") }
                if let c = data.comebacks.first { line("arrow.uturn.backward", "Still open: \(c.task), \(c.days) days.") }
                if let a = data.agents { line("terminal", a) }
            }
            Text(advice(data)).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(fish.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button(copied ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(weeklyText(data), forType: .string); copied = true }
                Spacer()
                Button("Open Insights", action: open).keyboardShortcut(.defaultAction)
            }.controlSize(.small).tint(fish)
        }
        .padding(16).frame(width: 320, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }
    private func line(_ s: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 7) { Image(systemName: s).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14); Text(t).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
    }
}
