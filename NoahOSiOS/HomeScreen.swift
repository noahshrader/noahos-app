import SwiftUI

/// Home: the greeting, and under it the goals check's briefing (`HomeDashboard`, the Mac's Home too), one column that scrolls, with the margins the Notes list gives its cards. Nothing
/// is written. Right of search, in one bubble, are the Timeline (with the planner on) and the Feed, and in a bubble of its own after it today's note (once the Mac has made it), the calendar
/// page of the day; each is pushed over Home with the way back.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @State private var showsTimeline = false
    @State private var showsFeed = false
    /// Today's note, pushed over Home from its bubble, with Back to Home: it opens where it was asked for, not in Notes.
    @State private var todaysNoteID: String?
    #if DEBUG
    @State private var debugPosition = ScrollPosition()
    #endif

    var body: some View {
        NavigationStack {
            if vault.vaultURL == nil { NeedsVault() } else { page }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner(topInset: 32, bottomInset: 40, isCentered: true)
                HomeDashboard(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
            }
            .padding(.horizontal, SectionCard.inset)
            .padding(.bottom, HomeLayout.sectionGap)
        }
        #if DEBUG
        .scrollPosition($debugPosition)
        .task {      // `-devScroll <points>`: down by that much once the vault is read, for a screenshot of what is below (Debug builds only)
            guard let points = LaunchArguments.value(after: "-devScroll").flatMap(Double.init) else { return }
            try? await Task.sleep(for: .seconds(2))
            debugPosition.scrollTo(y: points)
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SearchToolbarItem()
            ToolbarItemGroup(placement: .topBarTrailing) {      // one bubble
                if vault.state.plannerFolder != nil {
                    Button("Timeline", systemImage: TimelinePage.symbol) { showsTimeline = true }
                }
                Button(RightSidebarTab.feed.title, systemImage: RightSidebarTab.feed.symbol) { showsFeed = true }
            }
            if let openTodaysNote {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {      // a bubble of its own
                    Button("Today’s note", systemImage: Greeting.calendarSymbol(at: .now), action: openTodaysNote)
                }
            }
        }
        .navigationDestination(isPresented: $showsTimeline) {
            TimelineScreen { id in
                showsTimeline = false
                vault.open(noteID: id)      // in Notes, as a search's result is
                navigation.show(id, in: vault)
            }
        }
        .navigationDestination(isPresented: $showsFeed) { FeedScreen() }
        .navigationDestination(item: $todaysNoteID) { id in
            if let note = vault.index.notesByID[id] { NoteEditorScreen(note: note) }      // the note as the index has it now, renamed or edited
        }
        #if DEBUG
        .task {      // the Feed, the Timeline or today's note (once the vault is read), pushed, for a screenshot
            if CommandLine.arguments.contains("-devFeed") { showsFeed = true }
            if CommandLine.arguments.contains("-devTimeline") { showsTimeline = true }
            if CommandLine.arguments.contains("-devTodaysNote") { try? await Task.sleep(for: .seconds(2)); openTodaysNote?() }
        }
        #endif
    }

    /// Pushes today's note over Home, once the Mac has made it (the phone never makes a daily note: two devices making one through iCloud would be two notes).
    private var openTodaysNote: (() -> Void)? {
        guard let note = vault.state.daysNote(in: vault.index) else { return nil }
        return { todaysNoteID = note.id }
    }
}
