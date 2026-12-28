import SwiftUI

/// Home: the greeting, and under it the goals check's briefing (`HomeDashboard`, the Mac's Home too), one column that scrolls, with the margins the Notes list gives its cards. Nothing
/// is written. Right of search, in one bubble, are the Timeline (with the planner on) and the Feed, each pushed over Home with the way back.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @State private var showsTimeline = false
    @State private var showsFeed = false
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
                GreetingBanner()
                HomeDashboard(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
                    .padding(.horizontal, SectionCard.inset)
            }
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
        }
        .navigationDestination(isPresented: $showsTimeline) {
            TimelineScreen { id in
                showsTimeline = false
                vault.open(noteID: id)      // in Notes, as a search's result is
                navigation.show(id, in: vault)
            }
        }
        .navigationDestination(isPresented: $showsFeed) { FeedScreen() }
        #if DEBUG
        .task {      // the Feed or the Timeline, pushed, for a screenshot
            if CommandLine.arguments.contains("-devFeed") { showsFeed = true }
            if CommandLine.arguments.contains("-devTimeline") { showsTimeline = true }
        }
        #endif
    }
}
