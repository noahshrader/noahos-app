import Foundation

/// How a change to the settings is put together with what another device wrote to the file meanwhile. Both the Mac and the phone
/// write the one `state.json` through iCloud, so a device that writes the settings it holds would undo whatever the other changed
/// since it last read them: it writes what it changed, on top of what is there.
extension WorkspaceState {
    /// The settings in the file now (`remote`) with the changes `local` made since `base`, the file as this device last read or wrote it.
    /// Pure: it reads and writes nothing. Field by field:
    /// - Lists and sets (the pins, the opened folders, the suggestions used): what `local` added and took away, on top of `remote`. An added pin goes after
    ///   the pin that was before it on this device (or first, if none), so the order the person made is kept.
    /// - Entries by key (a folder's sort, a folder's order, a note's folds): each entry `local` changed or removed is `local`'s, the
    ///   others are `remote`'s. Both changing the same entry is settled for the one writing now, who has just made the change.
    /// - A block that one side owns (the daily note, the timeline, Granola, the goals, the feed, the inbox, MCP, Career Discovery): `local`'s if it changed it, else `remote`'s.
    ///
    /// Where `local` changed nothing, the result is `remote`; where `remote` changed nothing, it is `local`. A pin moved without being
    /// added or taken away is kept only when `remote` did not change the pins: two devices ordering them at once is not settled.
    static func merged(base: WorkspaceState, local: WorkspaceState, remote: WorkspaceState) -> WorkspaceState {
        var result = remote
        result.version = max(local.version, remote.version)
        result.pins = mergedPins(base: base.pins, local: local.pins, remote: remote.pins)
        result.expandedFolders = Set(remote.expandedFolders).union(added(base.expandedFolders, local.expandedFolders))
            .subtracting(removed(base.expandedFolders, local.expandedFolders)).sorted()
        result.usedSuggestions = Set(remote.usedSuggestions).union(added(base.usedSuggestions, local.usedSuggestions)).sorted()      // only ever added to
        result.sortByFolder = mergedEntries(base: base.sortByFolder, local: local.sortByFolder, remote: remote.sortByFolder)
        result.folderOrder = mergedEntries(base: base.folderOrder, local: local.folderOrder, remote: remote.folderOrder)
        result.folds = mergedEntries(base: base.folds, local: local.folds, remote: remote.folds)
        result.dailyNote = chosen(base.dailyNote, local.dailyNote, remote.dailyNote)
        result.timeline = chosen(base.timeline, local.timeline, remote.timeline)
        result.granola = chosen(base.granola, local.granola, remote.granola)
        result.goals = chosen(base.goals, local.goals, remote.goals)
        result.feed = chosen(base.feed, local.feed, remote.feed)
        result.inbox = chosen(base.inbox, local.inbox, remote.inbox)
        result.mcp = chosen(base.mcp, local.mcp, remote.mcp)
        result.career = chosen(base.career, local.career, remote.career)
        result.theme = chosen(base.theme, local.theme, remote.theme)
        result.accent = chosen(base.accent, local.accent, remote.accent)
        result.linkChips = chosen(base.linkChips, local.linkChips, remote.linkChips)
        return result
    }

    private static func added(_ base: [String], _ local: [String]) -> [String] { local.filter { !base.contains($0) } }
    private static func removed(_ base: [String], _ local: [String]) -> Set<String> { Set(base).subtracting(local) }

    /// `local`'s block if this device changed it, otherwise whatever is there now.
    private static func chosen<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T { local == base ? remote : local }

    private static func mergedEntries<Value: Equatable>(base: [String: Value], local: [String: Value], remote: [String: Value]) -> [String: Value] {
        var result = remote
        for key in Set(base.keys).union(local.keys) where local[key] != base[key] { result[key] = local[key] }   // nil takes the entry away
        return result
    }

    private static func mergedPins(base: [String], local: [String], remote: [String]) -> [String] {
        if remote == base { return local }
        var result = remote.filter { !removed(base, local).contains($0) }
        for pin in added(base, local) where !result.contains(pin) {
            let before = local.prefix(upTo: local.firstIndex(of: pin)!).reversed().compactMap { result.firstIndex(of: $0) }.first
            result.insert(pin, at: before.map { $0 + 1 } ?? 0)
        }
        return result
    }
}
