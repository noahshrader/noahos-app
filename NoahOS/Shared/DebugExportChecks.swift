#if DEBUG
import Foundation
import PDFKit

/// Debug builds only. What both apps' `-devExportPDF` scenarios check of the PDF of the fixture note (`Notes/Quarterly Planning Notes.md`: properties, a heading that
/// repeats its title, every kind of line and inline element, two pictures, a PDF and a missing file embedded, a table, a Mermaid diagram, a web link and several pages of
/// sections): exported through the real pipeline from the workspace (`WorkspaceCore.noteToExport`), it has pages of one sheet of the paper (`NotePDF.paper`), the title first and once, no properties
/// and no Markdown marks, every part of the note, the code as written, the diagram drawn, no section's heading last on a page, and the web link to follow.
@MainActor enum ExportPDFChecks {
    static let noteID = "Notes/Quarterly Planning Notes.md"

    /// Exports the fixture note and checks it, keeping the PDF at the path after `-devExportPDF` (to look at).
    static func run(_ s: Scenario, workspace: WorkspaceCore) async {
        let paper = NotePDF.paper
        guard let note = workspace.noteToExport(noteID) else { s.check("the note is there to export", false); return }
        let started = Date()
        guard let data = await workspace.pdf(of: note) else { s.check("the note was exported", false); return }
        let seconds = Date().timeIntervalSince(started)
        if let output = LaunchArguments.value(after: "-devExportPDF") { try? data.write(to: URL(fileURLWithPath: output)) }
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { s.check("the export is a PDF with pages", false); return }
        let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0) }
        let texts = pages.map { $0.string ?? "" }
        let all = texts.joined(separator: "\n")
        s.check("it has several pages (\(pdf.pageCount))", pdf.pageCount >= 3)
        s.check("every page is one sheet of the paper (\(paper))", pages.allSatisfy { page in
            let size = page.bounds(for: .mediaBox).size
            return abs(size.width - paper.width) < 1 && abs(size.height - paper.height) < 1
        })
        s.check("the title is at the top of the first page", texts[0].hasPrefix("Quarterly Planning Notes"))
        s.check("the title is not said twice (the heading that repeated it is left out)", all.components(separatedBy: "Quarterly Planning Notes").count == 2)
        s.check("the properties are left out", !all.contains("status") && !all.contains("tags:") && !all.contains("draft"))
        s.check("no Markdown marks are left", !all.contains("**") && !all.contains("==") && !all.contains("~~") && !all.contains("[[") && !all.contains("](") && !all.contains("- [ ]"))
        for words in ["Goals for the quarter", "Ship the export feature", "PDF on the phone", "Share sheet", "An open task", "Nested numbered", "A nested quote inside it", "The picture",
                      "piped alias", "Report.pdf", "missing-file.jpg", "Coffee", "12.00", "struct Plan", "Section 8", "point three"] {
            s.check("it has “\(words)”", all.contains(words))
        }
        s.check("the code is written as it is (< and & kept)", all.contains("// < 80 chars & more"))
        s.check("the diagram is drawn, not printed as its code", !all.contains("graph TD") && !all.contains("B{Ready?}"))
        // the sections are headings over text ("The picture" is over a picture, which is no text, so it ends its page's text without being stranded)
        s.check("a section's heading is never the last thing on a page", texts.dropLast().allSatisfy { page in
            !(page.split(whereSeparator: \.isNewline).last.map(String.init) ?? "").hasPrefix("Section ")
        })
        let links = pages.flatMap(\.annotations).compactMap(\.url)
        s.check("the web link can be followed (\(links.count) links)", links.contains { $0.absoluteString.hasPrefix("https://example.com/plan") })
        s.check("it was quick (\(seconds) s)", seconds < 20)
    }
}
#endif
