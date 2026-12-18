import SwiftUI

/// Where the person is among the app's top-level screens: the notes, then what the Mac keeps in its right sidebar (Tasks, Goals, the
/// Feed). The bar at the bottom (`PhoneTabBar`) changes it, and so does a link followed in the Feed.
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case notes
        case side(RightSidebarTab)
    }

    var place = Place.notes
    /// Whether the notes' search field is showing: it is not there until the search icon at the end of the bar asks for it, and
    /// the field's own close button puts it away again.
    var searchShown = false
    /// How many times the search icon was tapped, so that a screen can bring the notes list forward each time, not only the first.
    private(set) var searchRequests = 0

    func showSearch() {
        place = .notes
        searchShown = true
        searchRequests += 1
    }

    init() {
        // Debug builds: `-devTab tasks|goals|feed` starts on that tab, for the simulator.
        if let name = PhoneVault.launchValue("-devTab"), let tab = RightSidebarTab(rawValue: name) { place = .side(tab) }
    }
}

/// The screen chosen at the bottom. Notes stays where it is (the folder and note open) while another screen is shown; the others
/// are made when first chosen, so Reminders access is asked for when Tasks is opened, not at launch.
struct PhoneTabs: View {
    @State private var navigation = PhoneNavigation()

    var body: some View {
        ZStack {
            VaultRootView()
                .opacity(navigation.place == .notes ? 1 : 0)
                .allowsHitTesting(navigation.place == .notes)
                .accessibilityHidden(navigation.place != .notes)
            switch navigation.place {
            case .notes: EmptyView()
            case .side(.tasks): TasksScreen()
            case .side(.goals): GoalsScreen()
            case .side(.feed): FeedScreen()
            }
        }
        .environment(navigation)
    }
}

/// The icons at the bottom, one for each screen, with a rounded shape behind the one shown: no labels, no bar of its own. After
/// them, the search icon, which is not a screen: it brings up the notes' search field.
private struct PhoneTabBar: View {
    @Environment(PhoneNavigation.self) private var navigation
    @Environment(PhoneVault.self) private var vault

    private let items: [(place: PhoneNavigation.Place, name: String, symbol: String)] = [
        (.notes, "Notes", "note.text"),
        (.side(.tasks), RightSidebarTab.tasks.title, RightSidebarTab.tasks.symbol),
        (.side(.goals), RightSidebarTab.goals.title, RightSidebarTab.goals.symbol),
        (.side(.feed), RightSidebarTab.feed.title, RightSidebarTab.feed.symbol),
    ]

    private func icon(_ symbol: String, isSelected: Bool) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(width: 64, height: 44)
            .background { if isSelected { Capsule().fill(Color.primary.opacity(0.1)) } }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.place) { item in
                let isSelected = navigation.place == item.place
                Button { navigation.place = item.place } label: { icon(item.symbol, isSelected: isSelected) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Button { navigation.showSearch() } label: { icon("magnifyingglass", isSelected: false) }
                .buttonStyle(.plain)
                .disabled(vault.url == nil)   // there are no notes to search until a vault is chosen
                .accessibilityLabel("Search")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 6)
        .background {
            // The app's own background, as a scrim over what scrolls under the bar (which the system blurs): light at the bar's top edge
            // so that it shows, heavy behind the icons so the bar reads as the app's black. It runs on under the home indicator.
            LinearGradient(colors: [Color(uiColor: .systemBackground).opacity(0.2), Color(uiColor: .systemBackground).opacity(0.8)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

extension View {
    /// Puts the bar of icons at the bottom of a top-level screen, with what scrolls running under it (and clear of it at the end). A
    /// note being read has the whole screen, so it does not have it.
    func phoneTabBar() -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) { PhoneTabBar() }
    }
}
