import AppKit
import SwiftUI

private let blue = Color(hue: 0.58, saturation: 0.75, brightness: 0.95)
private let coral = Color(red: 0.95, green: 0.38, blue: 0.32)
private let orange = Color(red: 0.941, green: 0.408, blue: 0.169)     // the goldfish, as on the cards

private extension View {
    /// Apple's Liquid Glass, or the older blur before macOS 26.
    @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.tint(tint), in: shape)
        } else {
            background(shape.fill((tint ?? .clear))).background(.ultraThinMaterial, in: shape)
        }
    }
}

/// A small ring at rest, a round dial on hover or when time is up, and an entry box for a new task.
struct PillView: View {
    static let dot: CGFloat = 24, dial: CGFloat = 156, margin: CGFloat = 26   // margin leaves room for the glass shadow
    static let dotMargin: CGFloat = 16
    @ObservedObject var m: Model

    static func size(_ m: Model) -> NSSize {
        if m.ask != nil || m.renaming != nil { return NSSize(width: 372 + margin * 2, height: 60 + margin * 2) }
        if m.talk != nil { return NSSize(width: 300 + margin * 2, height: 60 + margin * 2) }
        if m.setup { return NSSize(width: 312 + margin * 2, height: (m.hint == nil ? 84 : 110) + margin * 2) }
        let d = m.dialShown ? dial + margin * 2 : dot + dotMargin * 2
        return NSSize(width: d, height: d)
    }

    var body: some View {
        Group {
            if m.renaming != nil {
                // Over anything else, so the field keeps the keyboard until Save or Cancel.
                RenameView(m: m)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glass(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .padding(Self.margin)
            } else if let ask = m.ask {
                // A link from outside wants to change something: nothing happens until one of these is clicked.
                HStack(spacing: 6) {
                    Text(ask.text).font(.system(size: 13.5, weight: .medium)).lineLimit(2).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
                    Chip(title: ask.no, filled: false) { ask.answer(false) }.frame(width: ask.no.count > 7 ? 70 : 58)
                    Chip(title: ask.yes, filled: true) { ask.answer(true) }.frame(width: 66)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glass(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(Self.margin)
            } else if let talk = m.talk {
                HStack(spacing: 12) {
                    Ring(fraction: 1, mood: .focus, moving: m.talkLive, lineWidth: 5)
                        .frame(width: 28, height: 28)
                        .overlay(Image(systemName: m.talkIcon).font(.system(size: 9)).opacity(m.talkLive ? 1 : 0.4))
                        .accessibilityHidden(true)
                    Text(talk).font(.system(size: 14, weight: .medium)).lineLimit(2).truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glass(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(Self.margin)
            } else if m.setup {
                SetupView(m: m)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(Self.margin)
            } else {
                DialView(m: m)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DialView: View {
    @ObservedObject var m: Model
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var finished: Bool { m.core.phase == .finished }
    private var paused: Bool { m.core.phase == .paused }
    private var mood: Ring.Mood {
        switch m.core.phase {
        case .idle: return .idle
        case .finished: return .alarm
        default: return m.isRest ? .rest : m.fractionLeft <= 0.2 ? .ending : .focus
        }
    }

    var body: some View {
        let open = m.dialOpen
        let d = open ? PillView.dial : PillView.dot - 2
        ZStack {
            if finished { Circle().fill(coral.opacity(pulse ? 0.45 : 0.12)).onAppear(perform: startPulse).onDisappear { pulse = false } }
            Ring(fraction: finished ? 1 : m.fractionLeft, mood: mood, moving: !paused, lineWidth: open ? 6 : 4)
                .padding(open ? 5 : 2)
                .accessibilityHidden(true)
            if open { face.transition(.opacity.combined(with: .scale(scale: 0.6))) }
        }
        .frame(width: d, height: d)
        .glass(Circle())
        .overlay(alignment: .topTrailing) {
            // Agents outside the focus block waiting on you: counted, not announced.
            if !open, m.agentDot > 0 {
                Text("\(min(m.agentDot, 9))").font(.system(size: 7.5, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                    .frame(width: 11, height: 11).background(Circle().fill(orange)).offset(x: 4, y: -4)
                    .accessibilityHidden(true)
            }
        }
        .offset(open ? .zero : m.dotOffset)
        .accessibilityElement(children: open ? .contain : .combine)
        .accessibilityLabel(label)
        .accessibilityAction { if m.core.phase == .idle { m.setup = true } else { m.pinned = true } }
        .help(m.core.phase == .idle ? "Click to start a task" : "")
    }

    private var label: String {
        var s = m.core.phase == .idle ? "Not A Goldfish, start a task" : "\(m.core.task), \(m.timeText)"
        if let w = m.waiting { s += ", \(w.task) waiting" + (w.hasTimeLeft ? " with \(clock(w.left ?? 0)) left" : "") }
        if m.agentDot > 0 { s += ", \(m.agentDot) agent\(m.agentDot == 1 ? "" : "s") waiting" }
        return s
    }

    private var face: some View {
        VStack(spacing: 5) {
            let w = m.waiting, back = w?.task, focusUp = finished && !m.isRest
            let left = w.flatMap { $0.hasTimeLeft ? clock($0.left ?? 0) : nil }      // what the task goes on with
            let agents = finished || back != nil ? nil : m.agentLine
            let four: CGFloat? = !finished && back == nil ? 25 : nil       // four buttons in a row: a little smaller
            // Two lines for the name where nothing else needs the room, set higher so the buttons stay where the dial is wide.
            let two = four != nil && agents == nil
            let name = Text(finished && m.isRest ? "Break's over" : m.core.task)
                .font(.system(size: two ? 11.5 : 12.5, weight: .semibold)).foregroundStyle(.primary)
                .multilineTextAlignment(.center).lineLimit(two ? 2 : 1).truncationMode(.tail)
                .frame(width: two ? 92 : 102).frame(height: two ? 28 : 16, alignment: .bottom)
                .padding(.top, two ? -14 : 0)       // the extra line does not push the rest down
            if m.isRest {
                name.help(m.core.task)
            } else {
                // A misheard name is fixed here, without touching the timer.
                Button { m.renameOpen?() } label: { name.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("\(m.core.task). Click to rename").accessibilityLabel("\(m.core.task). Rename")
            }
            Button { if !finished { m.togglePause() } } label: {
                Text((finished ? "+" : "") + m.timeText)
                    .font(.system(size: 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary.opacity(paused ? 0.45 : 1))
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width: 112)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(finished ? "Time's up" : paused ? "Paused. Click to resume" : "Click to pause")
            if let agents {
                Text(agents).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail).frame(width: 112).padding(.top, -3)
            }
            HStack(spacing: four == nil ? 4 : 3) {
                if focusUp {
                    RoundButton(title: "+5", label: "5 more minutes on this task") { m.extend() }
                    RoundButton(title: "+10", label: "10 more minutes on this task") { m.extend(minutes: 10) }
                    RoundButton(symbol: "checkmark", label: "Done", fill: coral) { m.done() }
                } else if finished, let back {
                    RoundButton(title: "+5", label: "5 more minutes of break") { m.extend() }
                    RoundButton(title: "Back to task", label: "Back to task, \(back), " + (left.map { "\($0) left" } ?? "10 minutes"), fill: coral, width: 78) { m.backToTask() }
                } else if finished {
                    RoundButton(symbol: "plus", label: "5 more minutes") { m.extend() }
                    RoundButton(symbol: "arrow.right", label: "Back to work", fill: coral) { m.backToWork() }
                } else {
                    RoundButton(symbol: "minus", label: "Remove \(m.shortenMinutes ?? 1) min", size: four ?? 27) { m.shorten() }
                        .disabled(m.shortenMinutes == nil).opacity(m.shortenMinutes == nil ? 0.3 : 1)
                    if let back {
                        RoundButton(title: "End break", label: left.map { "End break, back to \(back), \($0) left" } ?? "End break, then choose whether to carry on with \(back)",
                                    fill: blue, width: 62) { m.done() }
                    } else {
                        RoundButton(symbol: paused ? "play.fill" : "pause.fill", label: paused ? "Resume" : "Pause", size: four ?? 27) { m.togglePause() }
                        RoundButton(symbol: "checkmark", label: m.isRest ? "End break" : "Done", fill: blue, size: four ?? 27) { m.done() }
                    }
                    RoundButton(symbol: "plus", label: "Add 5 min", size: four ?? 27) { m.extend() }
                }
            }
            // Secondary, in plain text under the buttons.
            if focusUp {
                TextButton(title: "Break, \(m.suggestedBreak) min", label: "Finish and take a \(m.suggestedBreak) minute break") { m.startBreak() }
            } else if let back, let left {
                // The time the task goes back to. Its name is not on the dial during the break, so this renames it.
                Button { m.renameOpen?() } label: {
                    Text("\(left) left on task").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: 100, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, -2)
                .help("\(back). Click to rename").accessibilityLabel("\(left) left on \(back). Rename")
            } else if let back, !finished {
                TextButton(title: "Back to task", label: "Back to task, \(back), 10 more minutes") { m.backToTask() }
            }
        }
        .offset(y: -1)
        .fixedSize()
    }

    private func startPulse() {
        if reduceMotion { pulse = true }
        else { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true } }
    }
}

/// A symbol in a circle, or a short text ("+10") in a pill of the same height.
private struct RoundButton: View {
    var symbol = "", title: String? = nil
    let label: String
    var fill: Color?
    var width: CGFloat? = nil       // for a longer text, e.g. "End break"
    var size: CGFloat = 27
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Group {
                if let title { Text(title).font(.system(size: 11.5, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8) }
                else { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(fill == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .frame(width: width ?? (title == nil ? size : 34), height: size)
            .background(Capsule().fill(fill.map { $0.opacity(over ? 0.8 : 1) } ?? .primary.opacity(over ? 0.22 : 0.11)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .help(label).accessibilityLabel(label)
    }
}

/// A small plain text button, for the choice that is not the main one.
private struct TextButton: View {
    let title: String, label: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(over ? HierarchicalShapeStyle.primary : .secondary)
                .lineLimit(1).padding(.horizontal, 6).frame(height: 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .padding(.top, -2)
        .help(label).accessibilityLabel(label)
    }
}

private struct Chip: View {
    let title: String
    let filled: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(filled ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(filled ? blue.opacity(over ? 0.8 : 1) : .primary.opacity(over ? 0.2 : 0.09)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

/// A new name for the task on now: Return or Save saves, Esc or Cancel closes. The timer is not touched.
private struct RenameView: View {
    @ObservedObject var m: Model
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("New name", text: Binding(get: { m.renaming ?? "" }, set: { if m.renaming != nil { m.renaming = $0 } }),
                      prompt: Text("Task name").foregroundStyle(.secondary))
                .textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                .focused($focused)
                .onSubmit { m.renameDone?(true) }
                .frame(maxWidth: .infinity).padding(.trailing, 4)
            Chip(title: "Cancel", filled: false) { m.renameDone?(false) }.frame(width: 62)
            Chip(title: "Save", filled: true) { m.renameDone?(true) }.frame(width: 58)
        }
        .padding(.horizontal, 16)
        .onAppear {
            // The whole name selected, so typing replaces it.
            DispatchQueue.main.async {
                focused = true
                DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
            }
        }
        .onExitCommand { m.renameDone?(false) }
    }
}

private struct SetupView: View {
    @ObservedObject var m: Model
    @FocusState private var focus: Field?
    @State private var missing = false
    enum Field { case name, minutes }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Task name", text: $m.draft, prompt: Text(missing ? "Name the task first" : "What's the one thing?").foregroundStyle(.secondary))
                .textFieldStyle(.plain).font(.system(size: 15, weight: .medium))
                .overlay(alignment: .leading) { completionHint }
                .focused($focus, equals: .name)
                .onSubmit { m.submit() }
            HStack(spacing: 5) {
                ForEach(Model.presets, id: \.min) { p in
                    Chip(title: "\(p.min)", filled: p.min == selected) { m.submit(minutes: p.min) }
                        .help("\(p.min) min: \(p.hint)")
                        .accessibilityLabel("Start \(p.min) minutes, \(p.hint)")
                }
                TextField("Custom minutes", text: $m.customMinutes, prompt: Text("min").foregroundStyle(.secondary))
                    .textFieldStyle(.plain).multilineTextAlignment(.center)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .frame(width: 42, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.25)))
                    .focused($focus, equals: .minutes)
                    .onSubmit { m.submit(minutes: Int(m.customMinutes).flatMap { (1...maxMinutes).contains($0) ? $0 : nil }) }
                    .onChange(of: m.customMinutes) { _, v in
                        let clean = String(v.filter { ("0"..."9").contains($0) }.prefix(3))
                        if clean != v { m.customMinutes = clean }
                    }
                    .help("Any length in minutes, then Return")
            }
            if let hint = m.hint {
                Button { m.submit(minutes: hint.minutes) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 11, weight: .semibold))
                        Text(hint.text).font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 4)
                        Text("Use \(hint.minutes)").font(.system(size: 12, weight: .semibold)).foregroundStyle(blue)
                    }
                    .foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("From your own finished tasks. Click to start with \(hint.minutes) minutes.")
            }
        }
        .padding(.horizontal, 13)
        .onAppear { DispatchQueue.main.async { focus = .name } }
        .onExitCommand { m.setup = false }
        .onChange(of: m.nudgeName) { missing = true; focus = .name }
        .onChange(of: m.hint?.minutes) { m.onLayout?() }
    }

    /// A past task name in grey after the typed text: the rest of it, or the whole name when only its words matched.
    /// Tab or Right arrow takes it (PillPanel.sendEvent).
    @ViewBuilder private var completionHint: some View {
        if let c = m.completion {
            let typed = Text(m.draft).foregroundColor(.clear)
            let rest = Text(c.rest ?? "   → " + c.name).foregroundColor(.secondary)
            Text("\(typed)\(rest)")
                .font(.system(size: 15, weight: .medium)).lineLimit(1).truncationMode(.tail)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// The chip Return will start.
    private var selected: Int? { parseEntry(m.draft).minutes ?? Int(m.customMinutes) ?? m.lastMinutes }
}
