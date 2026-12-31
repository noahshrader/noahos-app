import SwiftUI

/// Home: the greeting with the day and the Timeline's dots under it, and under them the goals check's briefing (`HomeDashboard`, the Mac's Home too), one column that scrolls, with the margins the Notes list gives its cards. Nothing
/// is written. Right of search, in a bubble of its own, is today's note (once the Mac has made it), the calendar page of the day of the month, pushed over Home with the way back.
struct HomeScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    /// Today's note, pushed over Home from its bubble, with Back to Home: it opens where it was asked for, not in the Planner.
    @State private var todaysNoteID: String?
    #if DEBUG
    @State private var debugPosition = ScrollPosition()
    #endif

    var body: some View {
        NavigationStack {
            Group { if workspace.workspaceURL == nil { NeedsWorkspace() } else { page } }
                .paperPage()
                #if DEBUG
                .devListScroll()
                #endif
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner(topInset: 32, bottomInset: 40, isCentered: true, timeline: workspace.state.timeline)
                HomeDashboard(content: workspace.goalsContent, progressNote: workspace.state.goals.progressNote)
            }
            .padding(.horizontal, HomeLayout.sideInsetPhone)
            .padding(.bottom, HomeLayout.sideInsetPhone)
        }
        #if DEBUG
        .scrollPosition($debugPosition)
        .task {      // `-devScroll <points>`: down by that much once the workspace is read, for a screenshot of what is below (Debug builds only)
            guard let points = LaunchArguments.value(after: "-devScroll").flatMap(Double.init) else { return }
            try? await Task.sleep(for: .seconds(2))
            debugPosition.scrollTo(y: points)
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SearchToolbarItem()
            if let openTodaysNote {
                ToolbarItem(placement: .topBarTrailing) {      // a bubble of its own
                    Button("Today’s note", systemImage: Greeting.calendarSymbol(at: .now), action: openTodaysNote).barIcon()
                }
            }
        }
        .navigationDestination(item: $todaysNoteID) { id in
            if let note = workspace.index.notesByID[id] { NoteEditorScreen(note: note) }      // the note as the index has it now, renamed or edited
        }
        #if DEBUG
        .task { if CommandLine.arguments.contains("-devTodaysNote") { try? await Task.sleep(for: .seconds(2)); openTodaysNote?() } }      // today's note, pushed, for a screenshot
        #endif
    }

    /// Pushes today's note over Home, once the Mac has made it (the phone never makes a daily note: two devices making one through iCloud would be two notes).
    private var openTodaysNote: (() -> Void)? {
        guard let note = workspace.state.daysNote(in: workspace.index) else { return nil }
        return { todaysNoteID = note.id }
    }
}
