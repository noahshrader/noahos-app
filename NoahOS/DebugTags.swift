#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devTags` (with `-devWorkspace` and `-devNote` on a disposable note holding `Intro`) checks `#tag` as typed in
    /// the real text view: while the caret is at the end of the word it is plain text; Space ends it and it takes the accent colour;
    /// moving the caret away ends it too; a heading or a code span is not a tag; and once saved the tag is in the sidebar's list.
    func runTagScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView, let storage = tv.textContentStorage?.textStorage else {
                s.check("editor became ready", false); s.finish()
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            func colour(of word: String) -> NSColor? {
                let at = (tv.string as NSString).range(of: word).location
                return at == NSNotFound ? nil : storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor
            }
            func type(_ text: String) { tv.insertText(text, replacementRange: tv.selectedRange()) }
            func isAccent(_ word: String) -> Bool { colour(of: word) == NSColor.controlAccentColor }

            tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0)); await settle()
            type("\n#brand-new"); await settle()
            s.check("a tag being typed is plain text, with the caret at the end of the word", !isAccent("#brand-new"))
            type(" "); await settle()
            s.check("a space after it makes it a tag, in the accent colour", isAccent("#brand-new"))
            type("and more\n#second"); await settle()
            s.check("the next one is plain while it is being typed…", !isAccent("#second"))
            tv.setSelectedRange(NSRange(location: 0, length: 0)); await settle()
            s.check("…and is a tag once the caret has gone elsewhere", isAccent("#second") && isAccent("#brand-new"))
            s.check("words around a tag keep their colour", !isAccent("and more") && !isAccent("Intro"))

            tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0)); await settle()
            type("\n# Heading\n`#code` [[#Link]] "); await settle()
            s.check("a heading's # is not a tag", !isAccent("# Heading"))
            s.check("a code span and a link to a heading are not tags", !isAccent("#code") && !isAccent("#Link"))

            await editor.save()
            await refreshIndex()
            let names = Set(index.tags.map(\.name))
            s.check("saved, the tags are in the sidebar's list (\(names.sorted()))", names.isSuperset(of: ["brand-new", "second"]) && !names.contains("code") && !names.contains("link"))
            s.finish()
        }
    }
}
#endif
