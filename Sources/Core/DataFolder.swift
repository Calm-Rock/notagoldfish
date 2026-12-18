import Foundation

// Where the app, the MCP server and the hooks keep their files. The app was first called OneTask and its folder
// carried that name. The folder now carries the app's name; the app moves the old one across once, at launch.

struct DataFolders: Equatable {
    var new: URL
    var old: URL?      // the folder from before the rename; nil for GOLDFISH_DATA and test profiles, which never moved
}

/// GOLDFISH_DATA wins, then a test profile (ONETASK_SUITE), then ~/Library/Application Support/Not A Goldfish.
func dataFolders(env: [String: String] = ProcessInfo.processInfo.environment, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DataFolders {
    if let d = env["GOLDFISH_DATA"] { return DataFolders(new: URL(fileURLWithPath: d), old: nil) }
    let base = home.appendingPathComponent("Library/Application Support")
    if let s = env["ONETASK_SUITE"] { return DataFolders(new: base.appendingPathComponent(s), old: nil) }
    return DataFolders(new: base.appendingPathComponent("Not A Goldfish"), old: base.appendingPathComponent("OneTask"))
}

enum DataFolderStep: Equatable { case useNew, moveOld, useOld }

/// Only the old folder there: the app moves it, the MCP server (which never moves anything) reads it where it is.
/// Both there: the new one wins and the old one is left alone.
func dataFolderStep(newExists: Bool, oldExists: Bool, canMove: Bool) -> DataFolderStep {
    guard oldExists, !newExists else { return .useNew }
    return canMove ? .moveOld : .useOld
}

/// The folder to use. A move that fails leaves everything where it was, and the old folder is used: nothing is lost.
func settleDataFolder(_ f: DataFolders, canMove: Bool, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                      move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) -> URL {
    guard let old = f.old else { return f.new }
    switch dataFolderStep(newExists: exists(f.new), oldExists: exists(old), canMove: canMove) {
    case .useNew: return f.new
    case .useOld: return old
    case .moveOld:
        do { try move(old, f.new); return f.new } catch {
            NSLog("OneTask: could not move %@ to %@, using it where it is: %@", old.path, f.new.path, error.localizedDescription)
            return old
        }
    }
}
