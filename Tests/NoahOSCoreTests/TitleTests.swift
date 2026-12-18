import Testing
import Foundation
@testable import NoahOSCore

@Suite struct TitleReturnTests {
    private func result(_ text: String) -> String? { Formatting.lineBelowTitle(in: text).map { $0.applied(to: text) } }

    @Test func returnInTheTitleMakesALineAtTheTop() {
        #expect(result("first\nsecond") == "\nfirst\nsecond")
        #expect(Formatting.lineBelowTitle(in: "first")?.selection == NSRange(location: 0, length: 0))
        #expect(Formatting.lineBelowTitle(in: "") == nil)
    }

    @Test func theLineGoesBelowTheProperties() {
        let text = "---\ntags: a\n---\nbody"
        #expect(result(text) == "---\ntags: a\n---\n\nbody")
        #expect(Formatting.lineBelowTitle(in: text)?.selection == NSRange(location: 16, length: 0))
        #expect(result("---\ntags: a\n---") == "---\ntags: a\n---\n\n")
    }
}
