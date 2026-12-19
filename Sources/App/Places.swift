import AppKit
import Compression

/// Reads and restores what was open for a task: apps, browser tabs and documents.
/// Never asks macOS for a new permission. Each source is used only if it is already allowed, and skipped otherwise:
/// Chrome and Safari tabs need Automation, documents and window titles need Accessibility. Firefox tabs come from its own
/// session file, which needs neither.
@MainActor
enum Places {
    static let chrome = "com.google.Chrome", safari = "com.apple.Safari", firefox = "org.mozilla.firefox"
    static let edge = "com.microsoft.edgemac", brave = "com.brave.Browser", arc = "company.thebrowser.Browser"
    /// Browsers that share Chrome's AppleScript dictionary.
    static let chromium: Set<String> = [chrome, edge, brave]
    /// Browsers that answer AppleScript, in the order Settings lists them.
    static let scripted = [safari, chrome, arc, edge, brave]
    static let maxTabs = 6

    static func name(of id: String) -> String {
        [chrome: "Chrome", safari: "Safari", firefox: "Firefox", edge: "Microsoft Edge", brave: "Brave", arc: "Arc"][id] ?? id
    }

    // MARK: Capture

    /// `never` is the never record list: apps on it are not looked at, and matching tabs and files are dropped.
    /// Private browsing windows are never recorded.
    static func capture(apps used: [String], front: String?, never: [String] = []) -> Snapshot {
        var snap = Snapshot()
        let running = used.compactMap { id in NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
            .filter { !neverRecords(app: $0.localizedName ?? "", id: $0.bundleIdentifier ?? "", never) }
        let kept = Set(running.compactMap(\.bundleIdentifier))
        func isPrivate(_ app: NSRunningApplication) -> Bool { windowTitle(of: app).map(privateWindow) ?? false }
        snap.apps = running.prefix(3).compactMap { a in a.bundleIdentifier.map { AppRef(id: $0, name: a.localizedName ?? $0) } }
        for id in used.prefix(3) where kept.contains(id) {
            switch id {
            case firefox:
                // A private window's tabs are not in the session file; what is there belongs to another window.
                if let app = running.first(where: { $0.bundleIdentifier == firefox }), !isPrivate(app) { snap.tabs += firefoxTabs(allWindows: false) }
            case chrome, safari, edge, brave: snap.tabs += scriptedTabs(id, allWindows: false)
            default: break
            }
        }
        if AXIsProcessTrusted() {
            snap.files = running.prefix(3).compactMap { isPrivate($0) ? nil : document(of: $0) }
            if let f = running.first(where: { $0.bundleIdentifier == front }) ?? running.first, let title = windowTitle(of: f), !title.isEmpty, !privateWindow(title) {
                snap.last = "\(f.localizedName ?? "App"): \(title)"
            }
        }
        snap = scrub(snap, never: never)
        snap.tabs = Array(snap.tabs.prefix(maxTabs))
        if snap.last == nil, let t = snap.tabs.first { snap.last = t.title }
        return snap
    }

    /// URLs and files open right now, so reopening never doubles them.
    static func openNow(for snap: Snapshot) -> (urls: Set<String>, files: Set<String>) {
        var urls = Set<String>()
        for id in Set(snap.tabs.map(\.browser)) {
            let tabs = id == firefox ? firefoxTabs(allWindows: true) : scriptedTabs(id, allWindows: true)
            urls.formUnion(tabs.map(\.url))
        }
        var files = Set<String>()
        if AXIsProcessTrusted() {
            for a in snap.apps { for app in NSRunningApplication.runningApplications(withBundleIdentifier: a.id) { files.formUnion(documents(of: app)) } }
        }
        return (urls, files)
    }

    // MARK: Restore

    /// Reopens what is missing. Returns what was reopened.
    @discardableResult
    static func reopen(_ snap: Snapshot) -> (tabs: Int, files: Int) {
        let now = openNow(for: snap)
        let gone = missing(snap, openURLs: now.urls, openFiles: now.files)
        var tabs = 0
        for (browser, list) in Dictionary(grouping: gone.tabs, by: \.browser) {
            let urls = list.compactMap { URL(string: $0.url) }
            guard !urls.isEmpty, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) else { continue }
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            tabs += urls.count
        }
        let files = gone.files.filter(isDocument)       // sessions from before may hold a terminal's folder
        for f in files { NSWorkspace.shared.open(URL(fileURLWithPath: f)) }
        // Apps with nothing else to reopen are just started, never brought forward over what is in front.
        for a in snap.apps where NSRunningApplication.runningApplications(withBundleIdentifier: a.id).isEmpty && !gone.tabs.contains(where: { $0.browser == a.id }) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.id) {
                let c = NSWorkspace.OpenConfiguration(); c.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: c)
            }
        }
        return (tabs, files.count)
    }

    // MARK: Browsers

    /// Allowed already? Never shows the question.
    private static func mayScript(_ id: String) -> Bool {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return false }
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr
    }

    enum Automation { case allowed, notAsked, denied, notRunning }

    /// Whether this app may control a browser. Asks only when `ask` is set (a button the user pressed).
    /// Asking waits for the answer, so call that off the main thread.
    nonisolated static func automation(_ id: String, ask: Bool = false) -> Automation {
        switch AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(bundleIdentifier: id).aeDesc, typeWildCard, typeWildCard, ask) {
        case 0: return .allowed
        case -1743: return .denied            // errAEEventNotPermitted
        case -600: return .notRunning          // procNotFound
        default: return .notAsked
        }
    }

    private static var frontScripts: [String: NSAppleScript] = [:]

    /// The address in a browser's front window, if it may already be read. Nil for private windows.
    static func frontURL(of app: NSRunningApplication) -> String? {
        guard let id = app.bundleIdentifier else { return nil }
        if let title = windowTitle(of: app), privateWindow(title) { return nil }
        if id == firefox { return firefoxFrontURL() }
        guard scripted.contains(id), mayScript(id) else { return nil }
        if frontScripts[id] == nil {
            let skip = chromium.contains(id) ? "if mode of front window is \"incognito\" then return \"\"" : ""
            let tab = id == safari ? "current tab" : "active tab"
            frontScripts[id] = NSAppleScript(source: """
                tell application id "\(id)"
                if (count of windows) is 0 then return ""
                \(skip)
                return (URL of \(tab) of front window) as text
                end tell
                """)
        }
        var err: NSDictionary?
        guard let reply = frontScripts[id]?.executeAndReturnError(&err), err == nil, let url = reply.stringValue, url.hasPrefix("http") else { return nil }
        return url
    }

    /// The distraction the app in front is on: the app itself by name, or the site in its front window.
    static func driftSite(in app: NSRunningApplication, task: String, list: [String]) -> String? {
        if let hit = distraction(host: nil, app: app.localizedName ?? "", task: task, list: list) { return hit }
        guard let id = app.bundleIdentifier, id == firefox || scripted.contains(id), let url = frontURL(of: app) else { return nil }
        return distraction(host: url, app: "", task: task, list: list)
    }

    private static func scriptedTabs(_ id: String, allWindows: Bool) -> [Tab] {
        guard mayScript(id) else { return [] }
        let windows = allWindows ? "windows" : "{front window}"
        let (url, title) = id == safari ? ("URL", "name") : ("URL", "title")
        // Incognito windows are never read. Only Chrome's family of windows have a mode.
        let normal = chromium.contains(id) ? "mode of w is not \"incognito\"" : "true"
        let src = """
            set out to {}
            tell application id "\(id)"
            if (count of windows) is 0 then return out
            repeat with w in \(windows)
            if \(normal) then
            repeat with t in tabs of w
            set end of out to (\(url) of t as text) & (ASCII character 9) & (\(title) of t as text)
            end repeat
            end if
            end repeat
            end tell
            return out
            """
        var err: NSDictionary?
        guard let list = NSAppleScript(source: src)?.executeAndReturnError(&err), err == nil else { return [] }
        return (0..<list.numberOfItems).compactMap { i in
            let parts = (list.atIndex(i + 1)?.stringValue ?? "").split(separator: "\t", maxSplits: 1).map(String.init)
            guard let u = parts.first, u.hasPrefix("http") else { return nil }
            return Tab(browser: id, title: parts.count > 1 ? parts[1] : u, url: u)
        }
    }

    /// Firefox keeps its open windows in a compressed file that it updates every few seconds.
    static func firefoxTabs(allWindows: Bool) -> [Tab] {
        guard let root = firefoxRoot(), let windows = root["windows"] as? [[String: Any]], !windows.isEmpty else { return [] }
        let pick = allWindows ? windows : [windows[min(max((root["selectedWindow"] as? Int ?? 1) - 1, 0), windows.count - 1)]]
        return pick.flatMap { w in
            (w["tabs"] as? [[String: Any]] ?? []).compactMap { t -> Tab? in
                let entries = t["entries"] as? [[String: Any]] ?? []
                let i = min(max((t["index"] as? Int ?? entries.count) - 1, 0), max(entries.count - 1, 0))
                guard entries.indices.contains(i), let u = entries[i]["url"] as? String, u.hasPrefix("http") else { return nil }
                return Tab(browser: firefox, title: entries[i]["title"] as? String ?? u, url: u)
            }
        }
    }

    /// The session file, read again only when Firefox has rewritten it.
    private static var foxCache: (file: URL, date: Date, root: [String: Any])?
    private static func firefoxRoot() -> [String: Any]? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: firefox).isEmpty, let file = firefoxSession() else { return nil }
        let date = modified(file)
        if let c = foxCache, c.file == file, c.date == date { return c.root }
        guard let data = try? Data(contentsOf: file), let json = mozLz4(data),
              let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        foxCache = (file, date, root)
        return root
    }

    /// The address of the tab in front in Firefox's front window.
    private static func firefoxFrontURL() -> String? {
        guard let root = firefoxRoot(), let windows = root["windows"] as? [[String: Any]], !windows.isEmpty else { return nil }
        let w = windows[min(max((root["selectedWindow"] as? Int ?? 1) - 1, 0), windows.count - 1)]
        let tabs = w["tabs"] as? [[String: Any]] ?? []
        guard !tabs.isEmpty else { return nil }
        let t = tabs[min(max((w["selected"] as? Int ?? 1) - 1, 0), tabs.count - 1)]
        let entries = t["entries"] as? [[String: Any]] ?? []
        let i = min(max((t["index"] as? Int ?? entries.count) - 1, 0), max(entries.count - 1, 0))
        return entries.indices.contains(i) ? entries[i]["url"] as? String : nil
    }

    private static func firefoxSession() -> URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Firefox")
        let ini = (try? String(contentsOf: base.appendingPathComponent("profiles.ini"), encoding: .utf8)) ?? ""
        var dirs: [URL] = []
        var inInstall = false
        for line in ini.split(separator: "\n") {
            if line.hasPrefix("[") { inInstall = line.hasPrefix("[Install") }
            if inInstall, line.hasPrefix("Default=") { dirs.append(base.appendingPathComponent(String(line.dropFirst(8)))) }
        }
        let all = (try? FileManager.default.contentsOfDirectory(at: base.appendingPathComponent("Profiles"), includingPropertiesForKeys: nil)) ?? []
        let files = (dirs + all).map { $0.appendingPathComponent("sessionstore-backups/recovery.jsonlz4") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        return files.max { modified($0) < modified($1) }
    }
    private static func modified(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }

    /// "mozLz40\0", the size as 4 bytes, then one LZ4 block.
    static func mozLz4(_ d: Data) -> Data? {
        guard d.count > 12, d.prefix(8) == Data("mozLz40\0".utf8) else { return nil }
        let size = d.subdata(in: 8..<12).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        guard size > 0, size < 200_000_000 else { return nil }
        var out = Data(count: size)
        let src = d.subdata(in: 12..<d.count)
        let n = out.withUnsafeMutableBytes { o in src.withUnsafeBytes { i in
            compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size, i.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_LZ4_RAW)
        } }
        return n == size ? out : nil
    }

    // MARK: Windows, with Accessibility when it is already allowed

    private static func axApp(_ app: NSRunningApplication) -> AXUIElement {
        let ax = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(ax, 0.3); return ax
    }
    private static func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    private static func focusedWindow(_ app: NSRunningApplication) -> AXUIElement? {
        let ax = axApp(app)
        return (value(ax, "AXFocusedWindow") ?? value(ax, "AXMainWindow")).map { $0 as! AXUIElement }
    }
    private static func path(_ w: AXUIElement) -> String? {
        guard let s = value(w, "AXDocument") as? String, let u = URL(string: s), u.isFileURL, isDocument(u.path) else { return nil }
        return u.path
    }
    private static func isDocument(_ path: String) -> Bool {
        var folder: ObjCBool = false
        let there = FileManager.default.fileExists(atPath: path, isDirectory: &folder)
        return worthReopening(exists: there, folder: folder.boolValue, package: NSWorkspace.shared.isFilePackage(atPath: path))
    }

    static func windowTitle(of app: NSRunningApplication) -> String? {
        guard AXIsProcessTrusted(), let w = focusedWindow(app) else { return nil }
        return value(w, "AXTitle") as? String
    }
    private static func document(of app: NSRunningApplication) -> String? { focusedWindow(app).flatMap(path) }
    private static func documents(of app: NSRunningApplication) -> [String] {
        ((value(axApp(app), "AXWindows") as? [AXUIElement]) ?? []).compactMap(path)
    }
}
