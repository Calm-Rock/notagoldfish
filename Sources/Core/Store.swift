import Foundation

// The files in the data folder, handled with care: one bad read must never cost the history.
// Pure Foundation, so the app, the MCP server and the tests share it.

// MARK: memory.json

/// memory.json since version 2. Version 1 was a bare array of sessions, which is still read.
struct MemoryFile: Codable { var version = 2; var sessions: [Session] }

func encodeMemory(_ sessions: [Session]) -> Data? {
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    return try? enc.encode(MemoryFile(sessions: sessions))
}

/// Nil when the data is neither format.
func decodeMemory(_ d: Data) -> [Session]? {
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    if let f = try? dec.decode(MemoryFile.self, from: d) { return f.sessions }
    return try? dec.decode([Session].self, from: d)
}

/// "2026-12-18T10-22-33Z": an ISO date that is safe in a file name.
func fileStamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d).replacingOccurrences(of: ":", with: "-") }

private func modified(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date }

/// Copies a file that could not be read to "<name>-unreadable-<ISO date>.<ext>" beside it, before anything rewrites it.
/// Nil when the copy could not be made.
@discardableResult
func quarantine(_ url: URL, now: Date) -> URL? {
    let dir = url.deletingLastPathComponent(), ext = url.pathExtension
    let name = url.deletingPathExtension().lastPathComponent + "-unreadable-" + fileStamp(now)
    var to = dir.appendingPathComponent(name).appendingPathExtension(ext), n = 1
    while FileManager.default.fileExists(atPath: to.path) { n += 1; to = dir.appendingPathComponent("\(name)-\(n)").appendingPathExtension(ext) }
    do { try FileManager.default.copyItem(at: url, to: to) } catch {
        NSLog("OneTask: %@ could not be read, and no copy could be made: %@", url.lastPathComponent, error.localizedDescription)
        return nil
    }
    NSLog("OneTask: %@ could not be read. A copy was kept at %@", url.lastPathComponent, to.path)
    return to
}

/// Removes the copies quarantine() made of this file.
func removeQuarantined(of url: URL) {
    let dir = url.deletingLastPathComponent(), start = url.deletingPathExtension().lastPathComponent + "-unreadable-"
    for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasPrefix(start) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
    }
}

enum MemoryLoad: Equatable {
    case missing                 // no file yet
    case read([Session])
    case restored([Session])     // unreadable: a copy was kept and the backup was used
    case fresh                   // unreadable: a copy was kept, and there was no backup to use
    case locked                  // unreadable and could not be copied: it must not be overwritten
}

struct MemoryStore {
    let url: URL
    var backup: URL { url.deletingLastPathComponent().appendingPathComponent("memory.bak.json") }

    func load(now: Date) -> MemoryLoad {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        if let d = try? Data(contentsOf: url), let s = decodeMemory(d) { return .read(s) }
        guard quarantine(url, now: now) != nil else { return .locked }
        if let d = try? Data(contentsOf: backup), let s = decodeMemory(d) {
            NSLog("OneTask: memory restored from memory.bak.json (%ld sessions)", s.count)
            return .restored(s)
        }
        return .fresh
    }

    /// Atomic, so a crash halfway leaves the old file whole.
    @discardableResult
    func save(_ sessions: [Session], now: Date) -> Bool {
        guard let d = encodeMemory(sessions) else { return false }
        refreshBackup(now: now)
        do { try d.write(to: url, options: .atomic); return true } catch {
            NSLog("OneTask: could not save memory: %@", error.localizedDescription)
            return false
        }
    }

    /// One rolling backup, refreshed at most once a day, and only from a file that reads back with something in it.
    private func refreshBackup(now: Date) {
        if let made = modified(backup), abs(now.timeIntervalSince(made)) < 86400 { return }
        guard let old = try? Data(contentsOf: url), let s = decodeMemory(old), !s.isEmpty else { return }
        try? old.write(to: backup, options: .atomic)
    }

    /// After forgetting a task: the backup must not remember it either.
    func rewriteBackup(_ sessions: [Session]) {
        guard FileManager.default.fileExists(atPath: backup.path), let d = encodeMemory(sessions) else { return }
        try? d.write(to: backup, options: .atomic)
    }

    func removeBackups() {
        try? FileManager.default.removeItem(at: backup)
        removeQuarantined(of: url)
    }
}

// MARK: later.txt

/// One note per line. Bytes that are not text are replaced rather than losing the list.
func readLater(_ url: URL) -> [String] {
    guard let d = try? Data(contentsOf: url) else { return [] }
    return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
}

/// A list that exists but cannot be read is kept aside before it is replaced.
func writeLater(_ notes: [String], to url: URL, now: Date) {
    if FileManager.default.fileExists(atPath: url.path), (try? Data(contentsOf: url)) == nil { quarantine(url, now: now) }
    try? Data((notes.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
}

// MARK: state.json

/// The timer as the app last wrote it, for the MCP server. The timer's own keys stay at the top level, as in version 1,
/// with the version and what the user lets assistants see beside them.
struct StateFile: Codable, Equatable {
    var timer = TimerCore()
    var shareDetails = false          // "Share tabs and files with assistants"
    var blockStart: Date?             // when the focus block on now began: agents typed to just before it are with you
    var withYou: [String] = []        // agent folders marked "With me" for this task
    var waitingTask: String?          // during a break: the focus task that ending it goes back to
    var waitingLeft: TimeInterval?    // that task's time left; nil when the break came at its time's up
    private enum Keys: String, CodingKey { case version, shareDetailsWithAssistants, focusBlockStart, agentsWithYou, waitingTask, waitingSecondsLeft }

    init(timer: TimerCore = TimerCore(), shareDetails: Bool = false, blockStart: Date? = nil, withYou: [String] = [],
         waitingTask: String? = nil, waitingLeft: TimeInterval? = nil) {
        self.timer = timer; self.shareDetails = shareDetails; self.blockStart = blockStart; self.withYou = withYou
        self.waitingTask = waitingTask; self.waitingLeft = waitingLeft
    }
    init(from d: Decoder) throws {
        timer = try TimerCore(from: d)
        let c = try d.container(keyedBy: Keys.self)
        shareDetails = (try? c.decodeIfPresent(Bool.self, forKey: .shareDetailsWithAssistants)) ?? false
        blockStart = (try? c.decodeIfPresent(Date.self, forKey: .focusBlockStart)) ?? nil
        withYou = (try? c.decodeIfPresent([String].self, forKey: .agentsWithYou)) ?? []
        waitingTask = (try? c.decodeIfPresent(String.self, forKey: .waitingTask)) ?? nil
        waitingLeft = (try? c.decodeIfPresent(Double.self, forKey: .waitingSecondsLeft)) ?? nil
    }
    func encode(to e: Encoder) throws {
        try timer.encode(to: e)
        var c = e.container(keyedBy: Keys.self)
        try c.encode(2, forKey: .version)
        try c.encode(shareDetails, forKey: .shareDetailsWithAssistants)
        try c.encodeIfPresent(blockStart, forKey: .focusBlockStart)
        try c.encode(withYou, forKey: .agentsWithYou)
        try c.encodeIfPresent(waitingTask, forKey: .waitingTask)
        try c.encodeIfPresent(waitingLeft, forKey: .waitingSecondsLeft)
    }
}

func encodeState(_ s: StateFile) -> Data? {
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    return try? enc.encode(s)
}

func decodeState(_ d: Data) -> StateFile? {
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    return try? dec.decode(StateFile.self, from: d)
}

// MARK: The token that onetask:// links must carry

func newToken() -> String { (0..<16).map { _ in String(format: "%02x", Int(UInt8.random(in: 0...255))) }.joined() }
func isToken(_ s: String) -> Bool { s.utf8.count == 32 && s.allSatisfy { $0.isASCII && $0.isHexDigit } }

func readToken(in dir: URL) -> String? {
    guard let s = try? String(contentsOf: dir.appendingPathComponent("token"), encoding: .utf8) else { return nil }
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return isToken(t) ? t : nil
}

/// The install's token, made on first use: 32 hex characters in the file "token", readable by this user only.
func ensureToken(in dir: URL) -> String {
    let fm = FileManager.default, path = dir.appendingPathComponent("token").path
    if let t = readToken(in: dir) { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path); return t }
    let t = newToken()
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try? fm.removeItem(atPath: path)
    _ = fm.createFile(atPath: path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600])
    return t
}

/// Compares every character, so the time taken says nothing about how much matched.
func tokenMatches(_ given: String?, _ real: String) -> Bool {
    guard let given, isToken(real) else { return false }
    let a = Array(given.utf8), b = Array(real.utf8)
    guard a.count == b.count else { return false }
    return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
}
