import AppKit
import Combine
import SwiftUI

private let fish = Color(red: 0.941, green: 0.408, blue: 0.169)

/// Shown once, on the very first launch. Three short steps; nothing is switched on or asked for unless chosen here.
final class WelcomeWindow: NSWindow {
    var onClose: (() -> Void)?
    init(_ prefs: Prefs, done: @escaping (_ task: String, _ login: Bool) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340), styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Welcome to Not A Goldfish"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: WelcomeView(p: prefs, done: done))
        center()
    }
    override func close() {
        super.close()
        let run = onClose
        onClose = nil
        run?()
    }
}

struct WelcomeView: View {
    @ObservedObject var p: Prefs
    let done: (_ task: String, _ login: Bool) -> Void
    @State private var step = 0
    @State private var task = ""
    @State private var focus = false
    @State private var login = false
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch step {
                case 0: intro
                case 1: focusStep
                default: loginStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(i == step ? fish : Color.primary.opacity(0.15)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityLabel("Step \(step + 1) of 3")
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == 2 ? "Done" : "Next") { if step == 2 { finish() } else { step += 1 } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(fish)
            }
        }
        .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 24)
        .frame(width: 480, height: 340)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
    }

    private func heading(_ symbol: String?, _ title: String) -> some View {
        HStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(fish)
            } else {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
            }
            Text(title).font(.system(size: 22, weight: .semibold))
        }
    }

    private func line(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(nil, "Not A Goldfish")
            line("A small ring that keeps the one task you are on, and the time left, in view.\nIt remembers where you left each task, so you can pick it back up.")
            TextField("Name one task", text: $task, prompt: Text("Name one task, e.g. Write the report"))
                .textFieldStyle(.roundedBorder).font(.system(size: 14))
                .onSubmit { step = 1 }
            line("It waits in the task box. Pick a length there and start.")
        }
    }

    private var tabs: Int {
        let n = tabLimit(p.d.object(forKey: "tabLimit") as? Int)
        return n == 0 ? 4 : n
    }

    private var focusStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("scope", "Focus mode")
            line("Keeps you to the apps you choose, and at most \(tabs) browser tabs, until the task ends.")
            Toggle("Use Focus mode", isOn: $focus).toggleStyle(.switch)
            line("Apps, the tab limit and what happens past it are in Settings.")
        }
    }

    private var loginStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("power", "Open at login")
            Toggle("Open Not A Goldfish when you log in", isOn: $login).toggleStyle(.switch)
            Divider().padding(.vertical, 2)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: trusted ? "checkmark.circle.fill" : "hand.raised")
                    .font(.system(size: 15)).foregroundStyle(trusted ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Accessibility").font(.system(size: 13, weight: .semibold))
                    line("Memory features need it: the files you had open, the last thing you were doing, and drift nudges on sites like YouTube.")
                    Button(trusted ? "Allowed" : "Open Accessibility Settings") { Prefs.openPane("Privacy_Accessibility") }
                        .disabled(trusted)
                }
            }
            line("Nothing is asked for until you choose. All of this is in Settings later.")
        }
    }

    private func finish() {
        p.write(focus, "focusMode")
        done(task.trimmingCharacters(in: .whitespacesAndNewlines), login)
    }
}
