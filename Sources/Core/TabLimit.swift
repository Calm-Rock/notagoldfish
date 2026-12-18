/// Which browser tabs a task may keep, for browsers that give each tab an id. Tabs already open are never closed,
/// only new ones past the limit.
struct TabLimit {
    var most: Int
    private(set) var accepted: Set<String>?
    private var warned: Set<String> = []
    init(most: Int = 4) { self.most = most }

    /// Takes the tabs open now, oldest first, and returns the ones to close.
    mutating func extra(in now: [String]) -> [String] {
        guard var keep = accepted?.intersection(now) else { accepted = Set(now); return [] }
        // Not one familiar tab left: another window, or the browser renumbered them. Start over rather than close the wrong ones.
        if keep.isEmpty, accepted?.isEmpty == false { accepted = Set(now); return [] }
        var close: [String] = []
        for id in now where !keep.contains(id) {
            if keep.count < most { keep.insert(id) } else { close.append(id) }
        }
        accepted = keep
        return close
    }

    /// For warning instead of closing: the tabs past the limit not mentioned before. A tab stays over the limit
    /// until another one closes and makes room for it.
    mutating func unwarned(in now: [String]) -> [String] {
        let over = extra(in: now)
        warned.formIntersection(over)
        let fresh = over.filter { !warned.contains($0) }
        warned.formUnion(fresh)
        return fresh
    }
}

/// The same limit for browsers whose tabs have no id (Safari, Arc): only the count is followed.
/// As many as were open at the start are allowed, never fewer than `most`; closing tabs lowers that again.
struct CountLimit {
    var most: Int
    private(set) var allowed: Int?
    private var last = 0
    init(most: Int = 4) { self.most = most }

    /// The number of tabs open now. True when it just grew past what is allowed.
    mutating func opened(_ n: Int) -> Bool {
        defer { last = n }
        guard let a = allowed else { allowed = max(most, n); return false }
        if n < a { allowed = max(most, n) }
        return n > allowed! && n > last
    }
}

/// Where one tab was added to a window's list of addresses, or nil if more than that changed.
/// New tabs can open beside the current one, so the newest is not always the last.
func insertedIndex(old: [String], new: [String]) -> Int? {
    guard new.count == old.count + 1 else { return nil }
    var i = 0
    while i < old.count, old[i] == new[i] { i += 1 }
    return Array(old[i...]) == Array(new[(i + 1)...]) ? i : nil
}
