import AppKit
import Combine
import ServiceManagement
import SwiftUI

private let fish = Color(red: 0.941, green: 0.408, blue: 0.169)

/// Every setting, read from and written to the app's defaults. The app hears about each change by its key.
@MainActor
final class Prefs: ObservableObject {
    let d: UserDefaults
    let model: Model
    var changed: ((String) -> Void)?
    var recentTasks: () -> [String] = { [] }
    var hasSessions: () -> Bool = { false }
    var forget: (String) -> Void = { _ in }
    var rename: (String, String) -> Void = { _, _ in }      // a task, its new name
    var clearAll: () -> Void = {}

    init(_ d: UserDefaults, model: Model) { self.d = d; self.model = model }

    func write(_ value: Any?, _ key: String) {
        objectWillChange.send()
        d.set(value, forKey: key)
        changed?(key)
    }
    func refresh() { objectWillChange.send() }

    func flag(_ key: String, _ standard: Bool) -> Binding<Bool> {
        Binding(get: { self.d.object(forKey: key) as? Bool ?? standard }, set: { self.write($0, key) })
    }
    func number(_ key: String, _ resolve: @escaping (Int?) -> Int) -> Binding<Int> {
        Binding(get: { resolve(self.d.object(forKey: key) as? Int) }, set: { self.write($0, key) })
    }
    func list(_ key: String, _ standard: [String]) -> Binding<[String]> {
        Binding(get: { self.d.stringArray(forKey: key) ?? standard }, set: { self.write($0, key) })
    }

    var hotKey: HotKey {
        get { d.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(HotKey.self, from: $0) } ?? .standard }
        set { write(try? JSONEncoder().encode(newValue), "hotKey") }
    }
    var rightOption: Bool { d.object(forKey: "rightOption") as? Bool ?? true }
    var wakePhrase: Bool { d.object(forKey: "wakePhrase") as? Bool ?? false }

    var login: Binding<Bool> {
        Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { SMAppService.openSystemSettingsLoginItems() }
            self.write(!on, "loginOff")
        })
    }
    var sound: Binding<String> {
        Binding(get: { self.model.soundName }, set: { self.model.soundName = $0; self.refresh() })
    }

    // The evening recap: the hour, or -1 when off. Unset means 6 PM.
    private var recapHour: Int? {
        d.object(forKey: "recapHour") == nil ? 18 : (d.integer(forKey: "recapHour") < 0 ? nil : d.integer(forKey: "recapHour"))
    }
    var recapOn: Binding<Bool> {
        Binding(get: { self.recapHour != nil }, set: { self.write($0 ? (self.d.object(forKey: "recapHourChosen") as? Int ?? 18) : -1, "recapHour") })
    }
    var recapAt: Binding<Int> {
        Binding(get: { self.recapHour ?? (self.d.object(forKey: "recapHourChosen") as? Int ?? 18) }, set: {
            self.d.set($0, forKey: "recapHourChosen")
            self.write($0, "recapHour")
        })
    }

    // MARK: Memory health

    enum Health { case ok, off, unknown }
    struct Fix { let title: String; let run: () -> Void }
    struct Check: Identifiable {
        let id: String, health: Health, title: String, detail: String
        var fix: Fix? = nil
    }

    static func openPane(_ anchor: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(u) }
    }

    /// What memory can and cannot do right now, and why, each with a fix where there is one.
    func health() -> [Check] {
        var out: [Check] = []
        let ax = AXIsProcessTrusted()
        let openAX = Fix(title: "Open Settings") { Prefs.openPane("Privacy_Accessibility") }
        out.append(Check(id: "ax", health: ax ? .ok : .off, title: "Accessibility",
                         detail: ax ? "Allowed: open files, the last thing you were doing and Firefox tabs."
                                    : "Off: open files, the last thing you were doing and the Firefox tab limit need it.",
                         fix: ax ? nil : openAX))
        for id in Places.scripted where NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
            let name = Places.name(of: id)
            switch Places.automation(id) {
            case .allowed:
                out.append(Check(id: id, health: .ok, title: name, detail: "Allowed: its tabs are remembered and drift nudges see the site."))
            case .notAsked:
                let ask = Fix(title: "Allow…") { [weak self] in self?.askAutomation(id) }
                out.append(Check(id: id, health: .off, title: name, detail: "Not allowed yet: its tabs and sites are not seen.", fix: ask))
            case .denied:
                let open = Fix(title: "Open Settings") { Prefs.openPane("Privacy_Automation") }
                out.append(Check(id: id, health: .off, title: name, detail: "Turned off in Privacy, Automation: its tabs and sites are not seen.", fix: open))
            case .notRunning:
                out.append(Check(id: id, health: .unknown, title: name, detail: "Not open, so it can't be checked. Open it to see."))
            }
        }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Places.firefox) != nil {
            out.append(Check(id: "fox", health: .ok, title: "Firefox", detail: "Tabs come from its own session file. Nothing to allow."))
        }
        let drift = d.object(forKey: "driftCheck") as? Bool ?? true
        let turnOn = Fix(title: "Turn On") { [weak self] in self?.write(true, "driftCheck") }
        out.append(Check(id: "drift", health: drift ? .ok : .off, title: "Drift nudges", detail: drift ? "On." : "Off: drifting is not noticed.",
                         fix: drift ? nil : turnOn))
        let some = hasSessions()
        out.append(Check(id: "sessions", health: some ? .ok : .off, title: "Sessions recorded",
                         detail: some ? "At least one. Estimates need three of the same task." : "None yet. Finish a task of a minute or more."))
        return out
    }

    /// Shows macOS's question about controlling this browser. Waits for the answer off the main thread.
    private func askAutomation(_ id: String) {
        DispatchQueue.global().async {
            _ = Places.automation(id, ask: true)
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
    }
}

final class SettingsWindow: NSWindow {
    init(_ prefs: Prefs) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 540, height: 620), styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "Not A Goldfish Settings"
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: SettingsView(p: prefs))
        center()
    }
}

struct SettingsView: View {
    @ObservedObject var p: Prefs
    var body: some View {
        TabView {
            GeneralPane(p: p).tabItem { Label("General", systemImage: "gearshape") }
            FocusPane(p: p).tabItem { Label("Focus", systemImage: "scope") }
            MemoryPane(p: p).tabItem { Label("Memory", systemImage: "fish") }
            VoicePane(p: p).tabItem { Label("Voice", systemImage: "mic") }
        }
        .padding(.top, 10)
        .frame(width: 540, height: 620)
    }
}

private func note(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var p: Prefs
    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: p.login)
                Picker("Alarm sound", selection: p.sound) { ForEach(Model.sounds + ["None"], id: \.self) { Text($0).tag($0) } }
                LabeledContent("Shortcut") { HotKeyRecorder(p: p) }
                note("Tap it to type a task. Hold it to say one.")
                Toggle("Warn before time runs out", isOn: p.flag("warnBeforeEnd", true))
                note("A minute, then 30 seconds, before a focus task of 3 minutes or more ends, the ring asks if you need more.")
            }
            Section("Recap") {
                Toggle("Evening recap", isOn: p.recapOn)
                Picker("Shows at", selection: p.recapAt) { ForEach(15...22, id: \.self) { Text(hourText($0)).tag($0) } }
                    .disabled(!p.recapOn.wrappedValue)
                Toggle("Weekly card on Sundays", isOn: p.flag("weeklyCard", true))
                note("The recap shows what got done, what is open, what was parked and where attention went. On Sunday evening the weekly card takes its place.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then type the new shortcut. Escape leaves it as it was.
private struct HotKeyRecorder: View {
    @ObservedObject var p: Prefs
    @State private var recording = false
    @State private var monitor: Any?
    var body: some View {
        HStack(spacing: 8) {
            Button(recording ? "Type a shortcut…" : p.hotKey.label) { recording ? stop() : start() }
                .frame(minWidth: 120)
            if p.hotKey != .standard, !recording { Button("Reset") { p.hotKey = .standard } }
        }
        .onDisappear(perform: stop)
    }
    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let used = MainActor.assumeIsolated { take(e) }
            return used ? nil : e
        }
    }
    private func take(_ e: NSEvent) -> Bool {
        guard recording else { return false }
        if e.keyCode == 53 { stop(); return true }          // Escape
        let k = hotKey(from: e)
        if k.isUsable { p.hotKey = k; stop() } else { NSSound.beep() }
        return true
    }
    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

private let keyNames: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                          122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                                          101: "F9", 109: "F10", 103: "F11", 111: "F12"]

private func hotKey(from e: NSEvent) -> HotKey {
    let f = e.modifierFlags
    let key = keyNames[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
    return HotKey(keyCode: Int(e.keyCode), key: key, command: f.contains(.command), option: f.contains(.option),
                  control: f.contains(.control), shift: f.contains(.shift))
}

// MARK: Focus

private struct FocusPane: View {
    @ObservedObject var p: Prefs
    var body: some View {
        let limit = p.number("tabLimit", tabLimit)
        Form {
            Section {
                Toggle("Focus mode", isOn: p.flag("focusMode", true))
                Picker("Apps it keeps", selection: p.number("focusApps", focusApps)) {
                    ForEach(focusAppChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                note("Starting a task gives you 30 seconds to open what it needs. Then it keeps you to the apps you used last, until you pause, take a break or finish. It stays on at time's up, so more time carries on, until 10 minutes go by unanswered. Nothing is closed; other apps are hidden.")
            }
            Section {
                AppList(ids: p.list("alwaysAllowed", defaultAlwaysAllowed))
            } header: {
                Text("Always allowed")
            } footer: {
                note("Never hidden, so calls and coding agents stay reachable. Finder and System Settings are always allowed.")
            }
            Section("Browser tabs") {
                Picker("Tab limit", selection: limit) {
                    Text("Off").tag(0)
                    ForEach(tabLimitChoices.filter { $0 > 0 }, id: \.self) { Text("\($0) tabs").tag($0) }
                }
                Picker("Over the limit", selection: Binding(get: { p.d.string(forKey: "tabOverLimit") ?? TabOverflow.warn.rawValue },
                                                            set: { p.write($0, "tabOverLimit") })) {
                    Text("Warn, close nothing").tag(TabOverflow.warn.rawValue)
                    Text("Close the new tab").tag(TabOverflow.close.rawValue)
                }
                .pickerStyle(.radioGroup)
                .disabled(limit.wrappedValue == 0)
                note("Safari, Chrome, Arc, Microsoft Edge, Brave and Firefox, while one of the task's apps. Tabs open when the task locks are never closed, and private windows are left alone (Safari does not say which of its windows are private). Firefox needs Accessibility; the others ask once to be controlled.")
            }
        }
        .formStyle(.grouped)
    }
}

private func appName(_ id: String) -> String {
    if let n = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName { return n }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
        let n = FileManager.default.displayName(atPath: url.path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }
    return knownAppNames[id] ?? id
}

private func appIcon(_ id: String) -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return NSWorkspace.shared.icon(forFile: url.path) }
    return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
}

/// Apps by identifier, each with a remove button, and a menu of running apps to add.
private struct AppList: View {
    @Binding var ids: [String]
    var body: some View {
        ForEach(ids, id: \.self) { id in
            HStack(spacing: 8) {
                Image(nsImage: appIcon(id)).resizable().frame(width: 18, height: 18)
                Text(appName(id))
                Spacer()
                Button { ids.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Remove")
            }
        }
        Menu("Add a Running App") {
            ForEach(candidates, id: \.self) { id in Button(appName(id)) { ids.append(id) } }
        }
        .disabled(candidates.isEmpty)
    }
    private var candidates: [String] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }.compactMap(\.bundleIdentifier)
        return Set(running).filter { !ids.contains($0) && !systemAllowed.contains($0) }
            .sorted { appName($0).localizedCaseInsensitiveCompare(appName($1)) == .orderedAscending }
    }
}

/// Words, sites or app names, each with a remove button, and a field to add more (commas add several).
private struct WordList: View {
    @Binding var items: [String]
    let placeholder: String
    @State private var new = ""
    var body: some View {
        ForEach(items, id: \.self) { item in
            HStack {
                Text(item)
                Spacer()
                Button { items.removeAll { $0 == item } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Remove")
            }
        }
        HStack {
            TextField("Add", text: $new, prompt: Text(placeholder)).labelsHidden().onSubmit(add)
            Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
    private func add() {
        let more = neverList(new).filter { n in !items.contains { $0.lowercased() == n.lowercased() } }
        if !more.isEmpty { items += more }
        new = ""
    }
}

// MARK: Memory

private struct MemoryPane: View {
    @ObservedObject var p: Prefs
    @State private var forgetting = ""
    @State private var renamingTask = ""
    @State private var newName = ""
    var body: some View {
        let names = p.recentTasks()
        Form {
            Section {
                ForEach(p.health()) { c in HealthRow(check: c) }
            } header: {
                Text("Memory health")
            }
            Section {
                Toggle("Reopen tabs and files", isOn: p.flag("reopen", true))
                Toggle("Share tabs and files with assistants", isOn: p.flag("shareDetailsWithAssistants", false))
                note("Off: assistants connected through the MCP server get app names and counts, never addresses, titles or file paths.")
            }
            Section {
                WordList(items: p.list("neverRecord", []), placeholder: "bank.com or an app name")
            } header: {
                Text("Never record")
            } footer: {
                note("Never stored from now on. A site also covers its subdomains; an app is matched by name.")
            }
            Section {
                Toggle("Drift nudges", isOn: p.flag("driftCheck", true))
                WordList(items: p.list("distractionSites", defaultDistractions), placeholder: "youtube.com or an app name")
            } header: {
                Text("Drifting")
            } footer: {
                note("Three minutes on one of these, or five in an app the task does not use, and the ring asks if you are still on it. A site matches by its address (subdomains included), an app by its exact name. Nothing is blocked.")
            }
            Section("Rename and forget") {
                HStack {
                    Picker("Rename a task", selection: $renamingTask) {
                        Text("Choose…").tag("")
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: renamingTask) { _, t in newName = t }
                    TextField("New name", text: $newName, prompt: Text("New name")).labelsHidden().frame(width: 140)
                        .onSubmit(renameTask)
                    Button("Rename", action: renameTask).disabled(renamingTask.isEmpty || newTaskName(newName, from: renamingTask) == nil)
                }
                HStack {
                    Picker("Forget a task", selection: $forgetting) {
                        Text("Choose…").tag("")
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Forget…") { p.forget(forgetting); forgetting = ""; p.refresh() }.disabled(forgetting.isEmpty)
                }
                Button("Clear All Memory…", role: .destructive) { p.clearAll(); p.refresh() }
                note("Renaming covers every session of the task, its history and Start Again; a name you already use merges the two. Forget and Clear All ask first, and neither can be undone.")
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in p.refresh() }
    }

    private func renameTask() {
        guard !renamingTask.isEmpty, newTaskName(newName, from: renamingTask) != nil else { return }
        p.rename(renamingTask, newName); renamingTask = ""; newName = ""; p.refresh()
    }
}

private struct HealthRow: View {
    let check: Prefs.Check
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: check.health == .ok ? "checkmark.circle.fill" : check.health == .off ? "exclamationmark.circle.fill" : "circle.dashed")
                .foregroundStyle(check.health == .ok ? Color.green : check.health == .off ? fish : Color.secondary)
                .font(.system(size: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                Text(check.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let fix = check.fix { Button(fix.title, action: fix.run).controlSize(.small) }
        }
    }
}

// MARK: Voice

private struct VoicePane: View {
    @ObservedObject var p: Prefs
    var body: some View {
        Form {
            Section {
                Toggle("Hold right Option to talk", isOn: p.flag("rightOption", true))
                note("Hold the right Option key on its own, say the task, and let go. Clicking or pressing another key while holding it cancels. Needs macOS 26 and the microphone; speech is recognised on this Mac.")
            }
            Section {
                Toggle(isOn: p.flag("wakePhrase", false)) {
                    HStack(spacing: 6) {
                        Text("“Pomo” wake phrase")
                        Text("Experimental").font(.caption.weight(.semibold)).foregroundStyle(fish)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(fish.opacity(0.12), in: Capsule())
                    }
                }
                note("Starts listening when macOS Vocal Shortcuts hears your phrase (System Settings, Accessibility, Vocal Shortcuts). It follows the system log for that, so any Vocal Shortcut phrase triggers it and a macOS update could break it. Off, nothing is watched.")
            }
        }
        .formStyle(.grouped)
    }
}
