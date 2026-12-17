/// Which browser tabs a task may keep. Tabs already open are never closed, only new ones past the limit.
struct TabLimit {
    static let most = 4
    private(set) var accepted: Set<String>?
    /// Takes the tabs open now, oldest first, and returns the ones to close.
    mutating func extra(in now: [String]) -> [String] {
        guard var keep = accepted?.intersection(now) else { accepted = Set(now); return [] }
        // Not one familiar tab left: another window, or the browser renumbered them. Start over rather than close the wrong ones.
        if keep.isEmpty, accepted?.isEmpty == false { accepted = Set(now); return [] }
        var close: [String] = []
        for id in now where !keep.contains(id) {
            if keep.count < Self.most { keep.insert(id) } else { close.append(id) }
        }
        accepted = keep
        return close
    }
}
