import Testing
import Foundation
@testable import NoahOSCore

/// The goals check's suggested tasks (invented titles): read from its JSON, kept once each, and left out once used or already like a reminder.
@Suite struct TaskSuggestionTests {
    @Test func theChecksSuggestionsAreReadWithTheirNotes() throws {
        let text = #"{"generatedAt": "2026-12-27T20:00:00Z", "periodStart": "2026-12-21", "periodEnd": "2026-12-27", "suggestedTasks": [{"title": " Send Brit the filter mockup ", "notes": "Promised on Monday.", "sourcePaths": ["Meetings/Brit.md"]}, {"notes": "No title."}, {"title": "Update Jira"}]}"#
        guard case .ready(let dashboard) = GoalsProgressNote.read(text) else { Issue.record("unreadable"); return }
        let suggestions = try #require(dashboard.suggestedTasks)
        #expect(suggestions.first == TaskSuggestion(title: "Send Brit the filter mockup", notes: "Promised on Monday."))
        #expect(suggestions.last == TaskSuggestion(title: "Update Jira"))
        #expect(TaskSuggestion.shown(suggestions).map(\.title) == ["Send Brit the filter mockup", "Update Jira"])      // one with no title is left out, not the check
    }

    @Test func aSuggestionIsKnownByItsWordsHoweverItIsWritten() {
        #expect(TaskSuggestion(title: "Update Jira, post the MRs!").id == "update jira post the mrs")
        #expect(TaskSuggestion(title: "update JIRA post the MRs").id == TaskSuggestion(title: "Update Jira, post the MRs!").id)
    }

    @Test func oneUsedOrRepeatedIsLeftOut() {
        let suggestions = [TaskSuggestion(title: "Call Sam"), TaskSuggestion(title: "Update Jira"), TaskSuggestion(title: "update jira.")]
        #expect(TaskSuggestion.shown(suggestions, used: ["call sam"]).map(\.title) == ["Update Jira"])
    }

    @Test func oneLikeAReminderIsLeftOut() {
        let suggestions = [TaskSuggestion(title: "Send Brit the filter mockup"), TaskSuggestion(title: "Update Jira"), TaskSuggestion(title: "Book the dentist")]
        let shown = TaskSuggestion.shown(suggestions, reminders: ["Send the filter nesting mockup to Brit", "Update the budget"])
        #expect(shown.map(\.title) == ["Update Jira", "Book the dentist"])
    }

    @Test func titlesAreLikeWhenTheirWordsMatchNotWhenOneWordDoes() {
        #expect(TaskSuggestion.isLike("Update Jira", "update jira"))
        #expect(TaskSuggestion.isLike("Send Almog the design link", "Send the design link to Almog today"))
        #expect(!TaskSuggestion.isLike("Update Jira", "Update the budget"))
        #expect(!TaskSuggestion.isLike("Call Sam", "Call the bank"))
        #expect(!TaskSuggestion.isLike("Plan the trip", "Write the plan"))
    }

    @Test func usedSuggestionsAreKeptInTheWorkspacesSettings() throws {
        var state = WorkspaceState()
        state.usedSuggestions = ["call sam"]
        let decoded = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(decoded.usedSuggestions == ["call sam"])
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data("{}".utf8)).usedSuggestions.isEmpty)
    }
}
