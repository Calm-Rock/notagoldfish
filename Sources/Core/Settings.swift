import Foundation

// Choices made in Settings and the first run window, and what they fall back to. Stored in the app's defaults.

// MARK: The global shortcut

/// A key with its modifiers. Key codes are the Mac's virtual key codes, e.g. 17 is T.
struct HotKey: Codable, Equatable {
    var keyCode: Int
    var key: String                   // what it shows, e.g. "T" or "Space"
    var command = false, option = false, control = false, shift = false

    static let standard = HotKey(keyCode: 17, key: "T", option: true, control: true)

    /// "⌃⌥T", in the order macOS menus use.
    var label: String { (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key }
    /// Shift alone would take a letter away from typing.
    var isUsable: Bool { (command || option || control) && !key.isEmpty }
}

// MARK: Focus mode

let focusAppChoices = [2, 3, 4]
let tabLimitChoices = [0, 3, 4, 6, 8]          // 0 is off

/// How many apps a locked task keeps. 3 unless a valid choice was stored.
func focusApps(_ stored: Int?) -> Int { stored.flatMap { focusAppChoices.contains($0) ? $0 : nil } ?? 3 }
/// The browser tab limit, 0 for none. 4 unless a valid choice was stored.
func tabLimit(_ stored: Int?) -> Int { stored.flatMap { tabLimitChoices.contains($0) ? $0 : nil } ?? 4 }

/// What happens to a tab past the limit.
enum TabOverflow: String { case warn, close }

func overLimitText(_ tabs: Int) -> String { "That's tab \(tabs). Close one?" }

/// Never hidden by Focus mode and not listed: needed to answer a system question.
let systemAllowed: Set<String> = ["com.apple.finder", "com.apple.systempreferences"]

/// Whether Focus mode may send the user back to an app: one the task keeps, or an always allowed one,
/// but never Finder, System Settings or this app (opening those only pops up a window).
func isPlace(_ id: String, allowed: [String], exempt: Set<String>, me: String?) -> Bool {
    id != me && !systemAllowed.contains(id) && (allowed.contains(id) || exempt.contains(id))
}

/// Where to go when a locked app comes up: the first running of the last place, the allowed app used last, then the allowed apps, latest first.
/// Nil when none is running: hiding the locked app is enough, and nothing is ever launched.
func backTo(place: String?, current: String?, allowed: [String], exempt: Set<String>, me: String?, running: Set<String>) -> String? {
    ([place, current].compactMap { $0 } + allowed.reversed()).first { running.contains($0) && isPlace($0, allowed: allowed, exempt: exempt, me: me) }
}

/// Names what a task kept, or the place the user is in when it kept no app.
func lockedText(apps: [String], place: String?) -> String {
    let shown = apps.isEmpty ? place.map { [$0] } ?? [] : apps
    return "Locked: \(shown.isEmpty ? "everything" : shown.joined(separator: " + ")) until you finish."
}

/// The always allowed list a new install starts with: calls, and terminals so coding agents stay reachable.
let defaultAlwaysAllowed = ["us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.tinyspeck.slackmacgap", "com.apple.FaceTime",
                            "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable"]

/// Names for the defaults, for when an app is not installed and has no name to read.
let knownAppNames = ["us.zoom.xos": "Zoom", "com.microsoft.teams2": "Microsoft Teams", "com.microsoft.teams": "Microsoft Teams (classic)",
                     "com.tinyspeck.slackmacgap": "Slack", "com.apple.FaceTime": "FaceTime", "com.apple.Terminal": "Terminal",
                     "com.googlecode.iterm2": "iTerm2", "com.mitchellh.ghostty": "Ghostty", "dev.warp.Warp-Stable": "Warp"]

// MARK: New installs

/// Settings to write when they have never been set. A new install starts with Focus mode and the wake phrase off;
/// someone updating keeps the wake phrase they already had (it was always on). Focus mode reads as on when unset.
func firstLaunchDefaults(launchedBefore: Bool) -> [String: Bool] {
    launchedBefore ? ["wakePhrase": true] : ["wakePhrase": false, "focusMode": false]
}
