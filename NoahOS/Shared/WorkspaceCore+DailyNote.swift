import Foundation

/// A day's note, made when the person chooses a day of the planner's that has none (`PlannerDays`; the Mac and the phone both ask first, `confirmingDailyNote`).
extension WorkspaceCore {
    func openDailyNote(on date: Date = Date(), inPlace: Bool = false) {
        Task { if let note = await ensureDailyNote(for: date) { open(noteID: note.path, focus: note.isNew, inPlace: inPlace) } }
    }

    /// What a new daily note starts with: the text of the template note, or nothing where there is none, it is missing or it leads out of the workspace.
    func dailyNoteTemplate() async -> Data {
        guard let root = workspaceURL else { return Data() }
        let path = state.dailyNote.template
        return await offMain { DailyNote.template(at: path, in: root) }
    }

    /// The daily note of `date`: the one it has (`DailyNote.note`), or one made from the template, in the year's folder (made too, where it is not there yet), if it has none (a template
    /// that is missing or leads out of the workspace means a blank note). Nil if it could not be made, which the person has been told.
    func ensureDailyNote(for date: Date = Date()) async -> (path: String, isNew: Bool)? {
        guard let root = workspaceURL else { return nil }
        if let note = DailyNote.note(on: DailyNote.day(for: date), planner: state.goals.plannerFolder, in: index) { return (note.id, false) }
        let path = state.dailyNotePath(on: date)
        let isThere = await offMain { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
        if isThere {
            if index.notesByID[path] == nil { await refreshIndex() }
            return (path, false)
        }
        let template = await dailyNoteTemplate()
        let folder = FolderPath.parent(of: path), name = DailyNote.name(for: date)
        let made = await perform("“\(name)” could not be created") { root in
            do { return Outcome(id: try WorkspaceOperations.createNote(titled: name, inFolder: folder, root: root, contents: template, uniquely: false)) }
            catch OperationError.alreadyExists { return Outcome(id: path) }    // made by someone else a moment ago: that one
        }
        return made.map { ($0, true) }
    }
}
