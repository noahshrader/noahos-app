import Foundation
import Testing
@testable import NoahOSCore

struct AccentChoiceTests {
    /// The deep shade is what text, icons and rings are set in on the light page, and what white is set on: it reads on both.
    @Test func theDeepShadeReadsOnThePageAndUnderWhite() {
        let white = AccentChoice.RGB(0xFFFFFF)
        for choice in AccentChoice.allCases {
            #expect(choice.deep.contrast(with: AccentChoice.lightPage) >= 4.5, "\(choice.label) on the page")
            #expect(choice.deep.contrast(with: white) >= 4.5, "white on \(choice.label)")
        }
    }

    /// Only the Noah Shrader theme has the choice: the default theme keeps the system's blue, whatever is kept.
    @Test func onlyTheNoahShraderThemeHasAnAccent() {
        #expect(Typography(theme: .standard, accent: .rust).accent == nil)
        #expect(Typography(theme: .noahShrader, accent: .rust).accent == .rust)
        #expect(Typography(theme: .standard, accent: .rust) == Typography(theme: .standard, accent: .sage))      // so a change of it restyles nothing there
        #expect(Typography(theme: .noahShrader, accent: .rust) != Typography(theme: .noahShrader, accent: .sage))
    }

    @Test func theChoiceIsKeptSyncedAndMirroredToTheSettingsPage() throws {
        var state = WorkspaceState()
        #expect(state.accent == AccentChoice.standard)
        state.accent = .lilac
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state)).accent == .lilac)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"accent":"mauve"}"#.utf8)).accent == AccentChoice.standard)      // one this version does not know
        #expect(SystemSettings(state).values["accent"] as? String == "lilac")
        let page = SystemSettings(values: ["accent": "clay"], fallback: SystemSettings(WorkspaceState()))
        #expect(page.applied(to: WorkspaceState(), changedFrom: SystemSettings(WorkspaceState())).accent == .clay)
    }

    @Test func theColoursBesideTheAccentAreTheOthersWithoutIt() {
        for accent in AccentChoice.allCases {
            let others = accent.companions()
            #expect(others.count == AccentChoice.allCases.count - 1)
            #expect(!others.contains(accent))
            #expect(Set(others).count == others.count)
        }
        #expect(AccentChoice.slate.companions().prefix(4) == [.sage, .clay, .lilac, .jade])
    }
}
