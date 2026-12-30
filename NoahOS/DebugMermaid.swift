#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devMermaid` (with `-devWorkspace` and `-devNote` on a disposable workspace: `Notes/Mermaid.md`, a note with a flowchart
    /// in a `mermaid` code block, a sequence diagram in another, a `mermaid` block that Mermaid cannot read, and a Swift code block)
    /// checks diagrams: a code block of the language `mermaid` is drawn as the diagram, as wide as the text, with its other lines at no
    /// height; the caret going into it shows the code, and out of it the diagram again; one Mermaid cannot read, and other code, stay
    /// code; and the text stays as written throughout.
    func runMermaidScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let layout = tv.textLayoutManager, let content = tv.textContentStorage else {
                s.check("editor became ready", false); s.finish()
            }
            let written = tv.string, ns = written as NSString
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            @MainActor func fragments(startingAt marker: String) -> [PreviewFragment] {
                guard let location = content.location(content.documentRange.location, offsetBy: ns.range(of: marker).location) else { return [] }
                var found: [PreviewFragment] = []
                layout.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { f in
                    if let f = f as? PreviewFragment { found.append(f) }
                    return found.count < 3
                }
                return found
            }
            @MainActor func look(_ marker: String) -> MermaidLook? { fragments(startingAt: marker).first?.mermaidLook }
            let flow = "```mermaid\ngraph TD", sequence = "```mermaid\nsequenceDiagram", broken = "```mermaid\ngraph TD\n  this is not valid", swift = "```swift"
            let line = (tv.textContainer?.size.width ?? 0) - 2 * (tv.textContainer?.lineFragmentPadding ?? 0)

            // drawn by Mermaid, a moment after the note is shown
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            s.check("the flowchart is drawn as a diagram", await s.wait(20) { look(flow) != nil })
            s.check("the sequence diagram is too", await s.wait(20) { look(sequence) != nil })
            await settle()
            let diagram = look(flow)
            s.check("it is as wide as the text and has height (\(diagram?.size ?? .zero) / \(line))", abs((diagram?.size.width ?? 0) - line) < 1 && (diagram?.size.height ?? 0) > 50)
            s.check("the lines under its first have no height", fragments(startingAt: flow).dropFirst().first.map { $0.layoutFragmentFrame.height < 1 } == true)
            s.check("a block Mermaid cannot read stays code", look(broken) == nil && (fragments(startingAt: broken).first?.layoutFragmentFrame.height ?? 0) > 5)
            s.check("so does a block of another language", look(swift) == nil)
            s.check("the text is as it was written", tv.string == written)

            // the caret goes in: the code shows
            tv.setSelectedRange(NSRange(location: ns.range(of: "A[Start]").location, length: 0)); await settle()
            s.check("with the caret in the block its code shows, not the diagram", look(flow) == nil && (fragments(startingAt: flow).dropFirst().first?.layoutFragmentFrame.height ?? 0) > 5)
            s.check("the other diagram is still drawn", look(sequence) != nil)
            s.check("the text is as it was written (in)", tv.string == written)

            // and out again
            tv.setSelectedRange(NSRange(location: ns.range(of: "Text between").location, length: 0)); await settle()
            s.check("with the caret out of it the diagram is back", look(flow) != nil)

            // a diagram that is edited is made again for what it says now
            let edit = NSRange(location: ns.range(of: "Great").location, length: 5)
            tv.setSelectedRange(edit); tv.insertText("Fine", replacementRange: edit); await settle()
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            s.check("an edited diagram is drawn again, for its new text", await s.wait(20) { look(flow) != nil } && tv.string.contains("C[Fine]"))
            s.finish()
        }
    }
}
#endif
