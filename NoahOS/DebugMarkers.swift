#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devMarkers` (with `-devWorkspace` and `-devNote` on a disposable note holding the lines `- [ ] `, `- [ ] x`,
    /// `- ` and `- x`) checks that a list item's bullet or checkbox sits at the same height with nothing after the marker as with
    /// text: it must not drop until the first letter is typed.
    func runMarkerScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView, let layout = tv.textLayoutManager, let content = tv.textContentStorage else {
                s.check("editor became ready", false); s.finish()
            }
            layout.ensureLayout(for: layout.documentRange)
            let ns = tv.string as NSString
            func markerMidY(ofLine text: String) -> CGFloat? {
                var found: CGFloat?
                ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { line, range, _, stop in
                    guard line == text,
                          let start = content.location(content.documentRange.location, offsetBy: range.location),
                          let fragment = layout.textLayoutFragment(for: start) as? PreviewFragment else { return }
                    found = fragment.markerMidY; stop.pointee = true
                }
                return found
            }
            let emptyTask = markerMidY(ofLine: "- [ ] "), task = markerMidY(ofLine: "- [ ] x")
            let emptyBullet = markerMidY(ofLine: "- "), bullet = markerMidY(ofLine: "- x")
            s.check("an empty checkbox item has its checkbox where a full one does (\(emptyTask ?? -1) and \(task ?? -1))", emptyTask != nil && emptyTask == task)
            s.check("an empty bullet item has its bullet where a full one does (\(emptyBullet ?? -1) and \(bullet ?? -1))", emptyBullet != nil && emptyBullet == bullet)
            s.finish()
        }
    }
}
#endif
