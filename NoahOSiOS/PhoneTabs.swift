import SwiftUI
import UniformTypeIdentifiers

/// Where the person is among the app's top-level screens: Home, today's note (while dailies are enabled), Tasks, the notes and the inbox (the
/// Mac keeps Tasks in its right sidebar, the year's folder and the inbox below Home; the Feed, which it keeps there too, is a screen pushed from the
/// notes, `FeedScreen`). The tab bar (`PhoneTabs`) changes it, and so does a note opened from elsewhere (`show`).
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case home
        case today
        case notes
        case tasks
        case inbox

        var name: String {
            switch self {
            case .home: "Home"
            case .today: "Today"
            case .notes: "Notes"
            case .tasks: RightSidebarTab.tasks.title
            case .inbox: "Inbox"
            }
        }

        var symbol: String {
            switch self {
            case .home: "house"
            case .today: "calendar"
            case .notes: "folder"
            case .tasks: "checklist"      // a list with checks, where the Mac's sidebar has a circle
            case .inbox: "tray"
            }
        }
    }

    var place = Place.home      // where the app opens

    /// A note was opened (`PhoneVault.open`): it is read in the tab it belongs to.
    func show(_ noteID: String, in vault: PhoneVault) {
        place = vault.isInInbox(noteID) ? .inbox : .notes
    }

    init() {
        // Debug builds: `-devTab home|today|notes|tasks|inbox` starts on that tab, for the simulator; opening a vault starts on the notes.
        if let name = PhoneVault.launchValue("-devTab") {
            switch name {
            case "home": place = .home
            case "today": place = .today
            case "notes": place = .notes
            case "tasks": place = .tasks
            case "inbox": place = .inbox
            default: break
            }
        } else if PhoneVault.launchValue("-devVault") != nil { place = .notes }
    }
}

/// The screens, chosen with the system's tab bar (Liquid Glass) at the bottom: one icon for each, no labels (Home, Today, Tasks, Notes, Inbox). Each screen keeps where it is (the
/// notes, the folder and note open) while another is shown, and is made when first chosen, so Reminders access is asked for when Tasks is opened,
/// not at launch. The bar is on every view: a note being read and the search page too.
struct PhoneTabs: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigation = PhoneNavigation()

    var body: some View {
        @Bindable var navigation = navigation
        @Bindable var vault = vault
        TabView(selection: $navigation.place) {
            Tab(value: PhoneNavigation.Place.home) { HomeScreen().searchPage() } label: { icon(.home) }
            if vault.state.dailyNote.enabled {      // while dailies are enabled in Settings on the Mac
                Tab(value: PhoneNavigation.Place.today) { TodayScreen().searchPage() } label: { icon(.today) }
            }
            Tab(value: PhoneNavigation.Place.tasks) { TasksScreen().searchPage() } label: { icon(.tasks) }
            Tab(value: PhoneNavigation.Place.notes) { VaultRootView().searchPage() } label: { icon(.notes) }
            if vault.state.inbox.enabled {      // while the inbox is enabled in Settings on the Mac
                Tab(value: PhoneNavigation.Place.inbox) { InboxScreen().searchPage() } label: { icon(.inbox) }
            }
        }
        .onChange(of: navigation.place, initial: true) { _, place in      // the Today tab is opened on today's note each time it is chosen, and when the app opens on it
            vault.endSearch()
            if place == .today { vault.showToday() }
        }
        .onChange(of: vault.state.dailyNote.enabled) { if !vault.state.dailyNote.enabled && navigation.place == .today { navigation.place = .home } }      // the tab is gone
        .onChange(of: vault.state.inbox.enabled) { if !vault.state.inbox.enabled && navigation.place == .inbox { navigation.place = .home } }
        .fileImporter(isPresented: $vault.isChoosingFolder, allowedContentTypes: [.folder]) { vault.choose($0) }      // over any tab: the Settings app's switch can ask from any
        .task { vault.takeFolderRequestFromSettings() }
        .onChange(of: scenePhase) { if scenePhase == .active { vault.takeFolderRequestFromSettings() } }
        .environment(navigation)
    }

    /// A tab's icon: the name is for what is read out, and is not shown.
    private func icon(_ place: PhoneNavigation.Place) -> some View {
        Image(systemName: place.symbol).accessibilityLabel(place.name)
    }
}

private extension View {
    /// The search page over this screen, the bar of tabs left showing under it.
    func searchPage() -> some View { modifier(SearchPageOverlay()) }
}

private struct SearchPageOverlay: ViewModifier {
    @Environment(PhoneVault.self) private var vault

    func body(content: Content) -> some View {
        content
            .overlay { if vault.isSearchActive { SearchScreen().transition(.opacity) } }
            .animation(.default, value: vault.isSearchActive)
    }
}

/// A choice among a screen's own parts (the Feed's topics) as a Liquid Glass select above the tab bar.
struct PhoneSelect {
    /// What the select is, for what is read out.
    let label: String
    let options: [String]
    let selection: String
    let choose: (String) -> Void
}

private struct PhoneSelectRow: View {
    let select: PhoneSelect

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            Menu {
                ForEach(select.options, id: \.self) { name in
                    Button { select.choose(name) } label: {
                        if name == select.selection { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(select.selection).lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .contentShape(Capsule())
            }
            .menuOrder(.fixed)      // top to bottom as listed: the system reverses a menu that opens upward from the bottom of the screen
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Capsule())
            .accessibilityLabel(select.label)
            .accessibilityValue(select.selection)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 6)
    }
}

extension View {
    /// Puts a select at the bottom of a screen, above the tab bar, with what scrolls running under it (and clear of it at the end).
    func phoneSelect(_ select: PhoneSelect?) -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) { if let select { PhoneSelectRow(select: select) } }
    }
}
