import Foundation

nonisolated extension WorkspaceIndex {
    /// The files in the attachments folder that note `id` embeds and no other note uses: what can go with the note without another note losing
    /// a picture. Only the app's own folder (a file the person keeps elsewhere is theirs to file), and none at all when some other note was not read
    /// (an iCloud placeholder), since it may use the file: what is not known is never deleted. A reference by name that several files answer to, or
    /// that is a plain `[[link]]` to the file, counts as a use.
    func attachmentsOnlyUsed(by id: String) -> [String] {
        guard let record = notesByID[id], let text = texts[id] else { return [] }
        let folder = WorkspaceOperations.attachmentFolder + "/"
        var files: [String] = []
        for ref in EmbedFinder.find(in: text, workspaceExtensions: attachmentExtensions) {
            if case .found(let path) = EmbedResolver.resolve(ref, noteFolder: record.folder, index: self), path.hasPrefix(folder), !files.contains(path) { files.append(path) }
        }
        guard !files.isEmpty else { return [] }
        var used = Set<String>()
        for other in notes where other.id != id {
            guard let otherText = texts[other.id] else { return [] }
            var refs = (links[other.id] ?? []).filter { EmbedFinder.isAttachment($0, workspaceExtensions: attachmentExtensions) }.map { EmbedRef(raw: $0, kind: .wiki) }
            if otherText.contains("![") { refs += EmbedFinder.markdownEmbeds(in: otherText, workspaceExtensions: attachmentExtensions).map(\.1) }
            for ref in refs {
                switch EmbedResolver.resolve(ref, noteFolder: other.folder, index: self) {
                case .found(let path): used.insert(path)
                case .ambiguous(let paths): used.formUnion(paths)
                case .missing: break
                }
            }
        }
        return files.filter { !used.contains($0) }
    }
}
