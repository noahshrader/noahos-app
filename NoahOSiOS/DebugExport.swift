#if DEBUG
import UIKit

/// Debug builds only. `-devExportPDF <file>` (with `-devWorkspace` on a disposable workspace in the app's container, as `ExportPDFChecks` describes) exports the fixture note as its
/// menu does, through the page renderer in the app's window, and checks the PDF (`ExportPDFChecks`). Prints PASS/FAIL lines to stderr and exits.
enum ExportScenario {
    @MainActor static func run(workspace: PhoneWorkspace) async {
        let s = Scenario()
        guard await s.wait(20, { workspace.index.notesByID[ExportPDFChecks.noteID] != nil }) else { s.check("the workspace has the note", false); s.finish() }
        await ExportPDFChecks.run(s, workspace: workspace)
        s.finish()
    }
}
#endif
