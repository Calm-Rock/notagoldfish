import AppKit
import SwiftUI

private let ink = Color(red: 0.086, green: 0.129, blue: 0.122)
private let fish = Color(red: 0.941, green: 0.408, blue: 0.169)

/// A small floating card beside the ring: parked thoughts at the break, the day's recap in the evening.
/// Takes clicks and keys without pulling the app in front forward, and folds away when clicked off.
final class CardPanel: NSPanel {
    init<V: View>(_ view: V, near anchor: NSRect) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = false; isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.padding(22))
        contentView = host
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var x = anchor.midX - size.width / 2, y = anchor.minY - size.height + 18
        if y < screen.minY { y = anchor.maxY - 18 }
        x = min(max(x, screen.minX), screen.maxX - size.width); y = min(max(y, screen.minY), screen.maxY - size.height)
        setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }
    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); DispatchQueue.main.async { [weak self] in if self?.isKeyWindow == false { self?.close() } } }
    override func cancelOperation(_ sender: Any?) { close() }
    func show() { alphaValue = 0; makeKeyAndOrderFront(nil); NSAnimationContext.runAnimationGroup { $0.duration = 0.18; animator().alphaValue = 1 } }
}

private struct Card<Content: View>: View {
    let title: String, symbol: String
    let close: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(fish)
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).background(Circle().fill(.primary.opacity(0.08))) }
                    .buttonStyle(.plain).help("Close").keyboardShortcut(.cancelAction)
            }
            content
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }
}

private struct SmallButton: View {
    let title: String
    var strong = false
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(strong ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 9).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(strong ? fish.opacity(over ? 0.85 : 1) : .primary.opacity(over ? 0.16 : 0.08)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

// MARK: Parked thoughts, shown at the break

struct LaterCard: View {
    @State var notes: [String]
    let task: String
    let start: (String) -> Void          // make it the next task
    let remove: (String) -> Void         // ticked off
    let close: () -> Void
    var body: some View {
        Card(title: notes.count == 1 ? "1 thing you parked" : "\(notes.count) things you parked", symbol: "tray.full", close: close) {
            if !task.isEmpty { Text("While you were on \(task). Now's a good time.").font(.system(size: 12)).foregroundStyle(.secondary) }
            VStack(spacing: 6) {
                ForEach(notes, id: \.self) { n in
                    HStack(spacing: 8) {
                        Button { remove(n); notes.removeAll { $0 == n }; if notes.isEmpty { close() } } label: {
                            Image(systemName: "circle").font(.system(size: 14)).foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("Done, remove it")
                        Text(n).font(.system(size: 13)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        SmallButton(title: "Start") { remove(n); start(n) }
                    }
                }
            }
            HStack { Spacer(); SmallButton(title: "Keep for later", action: close) }
        }
    }
}

// MARK: While you focused: agents, their questions and parked thoughts, at the break or when the task ends

struct BreakCard: View {
    @State var agents: [AgentActivity]
    @State var questions: [Question]
    @State var notes: [String]
    let task: String
    let goTo: (AgentActivity) -> Void
    let withMe: (AgentActivity) -> Void
    let answer: (Question, Bool) -> Void
    let start: (String) -> Void
    let remove: (String) -> Void
    let close: () -> Void
    @State private var marked: Set<String> = []
    var body: some View {
        Card(title: "While you focused", symbol: "terminal", close: close) {
            if !task.isEmpty { Text("While you were on \(task).").font(.system(size: 12)).foregroundStyle(.secondary) }
            if !agents.isEmpty {
                section("Agents") {
                    ForEach(agents, id: \.folder) { a in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(activityText(a)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton(title: "Go to it") { goTo(a) }
                            SmallButton(title: marked.contains(a.folder) ? "With me ✓" : "With me") { marked.insert(a.folder); withMe(a) }
                                .help("Let its pings through for the rest of this task")
                        }
                    }
                }
            }
            if !questions.isEmpty {
                section("Questions") {
                    ForEach(questions, id: \.id) { q in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(q.name): \(q.text)").font(.system(size: 13)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 6) {
                                Spacer()
                                SmallButton(title: "Dismiss") { answer(q, false); questions.removeAll { $0.id == q.id } }
                                SmallButton(title: "Approve", strong: true) { answer(q, true); questions.removeAll { $0.id == q.id } }
                            }
                        }
                    }
                }
            }
            if !notes.isEmpty {
                section(notes.count == 1 ? "1 thing you parked" : "\(notes.count) things you parked") {
                    ForEach(notes, id: \.self) { n in
                        HStack(spacing: 8) {
                            Button { remove(n); notes.removeAll { $0 == n } } label: {
                                Image(systemName: "circle").font(.system(size: 14)).foregroundStyle(.secondary)
                            }.buttonStyle(.plain).help("Done, remove it")
                            Text(n).font(.system(size: 13)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton(title: "Start") { remove(n); start(n) }
                        }
                    }
                }
            }
            HStack { Spacer(); SmallButton(title: "Later", action: close) }
        }
    }
    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            c()
        }
    }
}

// MARK: The day's recap

struct RecapCard: View {
    let recap: Recap
    let day: String
    let tomorrow: (String) -> Void
    let close: () -> Void
    @State private var picked: String?
    @State private var copied = false
    var body: some View {
        Card(title: "Today, \(day)", symbol: "fish", close: close) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hoursText(recap.focused)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("focused").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if !recap.done.isEmpty {
                section("Done") { ForEach(recap.done, id: \.task) { d in row(d.task, trailing: hoursText(d.minutes), symbol: "checkmark.circle.fill", tint: .green) } }
            }
            if !recap.unfinished.isEmpty {
                section("Not finished") {
                    ForEach(recap.unfinished, id: \.self) { t in
                        HStack(spacing: 8) {
                            Image(systemName: "circle.dashed").foregroundStyle(.secondary).font(.system(size: 12))
                            Text(t).font(.system(size: 13)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton(title: picked == t ? "Tomorrow ✓" : "First tomorrow", strong: picked == t) { picked = t; tomorrow(t) }
                        }
                    }
                }
            }
            if !recap.parked.isEmpty {
                section("Parked") { ForEach(recap.parked, id: \.self) { p in row(p, trailing: nil, symbol: "tray", tint: .secondary) } }
            }
            if let d = recap.drifts.first {
                Text("Drifted most to \(d.what), \(hoursText(d.minutes)).").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let a = recap.agents {
                Text(a).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                SmallButton(title: copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(recapText(recap, day: day), forType: .string); copied = true
                }
                Spacer()
                SmallButton(title: "Close", strong: true, action: close)
            }
        }
    }
    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            c()
        }
    }
    private func row(_ text: String, trailing: String?, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 12))
            Text(text).font(.system(size: 13)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let trailing { Text(trailing).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary) }
        }
    }
}
