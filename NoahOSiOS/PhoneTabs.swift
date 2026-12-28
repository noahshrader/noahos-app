import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Where the person is among the app's top-level screens: Home, the notes (which hold the planner's folder first among the folders, as the Mac's sidebar does), the inbox
/// (while it is on), Tasks and the Scratchpad (the Mac keeps Tasks in its right sidebar, the inbox above its folders; the Feed and the Timeline are pushed from Home). The tab bar (`PhoneTabs`) changes it, and so does a note opened from elsewhere (`show`).
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case home
        case tasks
        case notes
        case inbox
        case scratchpad

        var name: String {
            switch self {
            case .home: "Home"
            case .notes: "Notes"
            case .inbox: "Inbox"
            case .tasks: RightSidebarTab.tasks.title
            case .scratchpad: Scratchpad.name
            }
        }

        /// What the tab bar shows under the icon: the name, but for the Scratchpad's, which is short.
        var tabTitle: String { self == .scratchpad ? "Pad" : name }

        var symbol: String {
            switch self {
            case .home: "house"
            case .notes: "text.book.closed"      // a notebook
            case .inbox: InboxSettings.symbol
            case .tasks: RightSidebarTab.tasks.symbol
            case .scratchpad: Scratchpad.symbol
            }
        }
    }

    var place = Place.home      // where the app opens

    /// A note was opened (`PhoneVault.open`): it is read in the tab it belongs to.
    func show(_ noteID: String, in vault: PhoneVault) {
        place = vault.isScratchpad(noteID) ? .scratchpad : vault.isInInbox(noteID) ? .inbox : .notes
    }

    #if DEBUG
    init() {
        // Debug builds: `-devTab home|tasks|notes|inbox|scratchpad` starts on that tab, for the simulator; a launch on a vault of its own (`-devVault`, the scenarios')
        // starts on Notes, where they drive the lists and the notes.
        if LaunchArguments.value(after: "-devVault") != nil { place = .notes }
        if let name = LaunchArguments.value(after: "-devTab") {
            switch name {
            case "home": place = .home
            case "notes": place = .notes
            case "tasks": place = .tasks
            case "inbox": place = .inbox
            case "scratchpad": place = .scratchpad
            default: break
            }
        }
    }
    #endif
}

/// The screens, chosen with the system's tab bar (Liquid Glass) at the bottom: an icon and a label for each (Home, Notes, Inbox, Tasks, Pad). Each screen keeps where it is (the
/// notes, the folder and note open) while another is shown, and is made when first chosen, so Reminders access is asked for when Tasks is opened,
/// not at launch. The bar is on every view: a note being read and the search page too.
struct PhoneTabs: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TasksModel.self) private var tasks
    @State private var navigation = PhoneNavigation()

    /// The tabs' badges (the inbox's notes, the day's open tasks) are the accent colour with white text, not the system's red. Set once, before the bar is made.
    static func styleBadges() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.badgeBackgroundColor = Palette.accent
            layout.normal.badgeTextAttributes = [.foregroundColor: UIColor.white]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        @Bindable var vault = vault
        TabView(selection: shownPlace) {
            Tab(value: PhoneNavigation.Place.home) { HomeScreen().searchPage() } label: { tabLabel(.home) }
            Tab(value: PhoneNavigation.Place.notes) { VaultRootView().searchPage() } label: { tabLabel(.notes) }
            if isShown(.inbox) {      // while the inbox is enabled in Settings
                Tab(value: PhoneNavigation.Place.inbox) { InboxScreen().searchPage() } label: { tabLabel(.inbox) }
                    .badge(vault.inboxFolderNode?.ownCount ?? 0)
            }
            Tab(value: PhoneNavigation.Place.tasks) { TasksScreen().searchPage() } label: { tabLabel(.tasks) }
                .badge(tasks.remainingToday)
            Tab(value: PhoneNavigation.Place.scratchpad) { ScratchpadScreen().searchPage() } label: { tabLabel(.scratchpad) }
        }
        .onChange(of: navigation.place) { vault.endSearch() }
        .showsVaultMessages(of: vault)      // over any tab: a refused rename, a copy kept of edits and the like, wherever the person is
        .fileImporter(isPresented: $vault.isChoosingFolder, allowedContentTypes: [.folder]) { vault.choose($0) }      // over any tab: the Settings app's switch can ask from any
        .task { vault.takeFolderRequestFromSettings() }
        .task { await tasks.startIfAllowed() }      // for the Tasks tab's badge; Reminders access is asked for when the tab is opened
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                vault.takeFolderRequestFromSettings()
                vault.reconcileSystemSettings()      // what was changed in the Settings app
            }
        }
        .task(id: vault.settings.isLoading) { vault.reconcileSystemSettings() }      // a vault's settings have been read (or were): what the page shows is those
        .onChange(of: vault.state) { if scenePhase == .active { vault.reconcileSystemSettings() } }      // not while away: the person may be changing the page
        .environment(navigation)
        #if DEBUG
        .task { if ProcessInfo.processInfo.arguments.contains("-devNavigation") { await NavigationScenario.run(vault: vault, navigation: navigation) } }
        #endif
    }

    /// The tab shown: the one the person is in, or the Notes while that tab is not there (the inbox is a tab while the settings turn it on).
    private var shownPlace: Binding<PhoneNavigation.Place> {
        Binding(get: { isShown(navigation.place) ? navigation.place : .notes }, set: { place in
            if place == navigation.place { DispatchQueue.main.async { ShownTabToTop.scroll() } }      // the tab shown, tapped again; after the tab view's own answer, which this replaces
            navigation.place = place
        })
    }

    private func isShown(_ place: PhoneNavigation.Place) -> Bool {
        switch place {
        case .inbox: vault.state.inbox.enabled
        case .home, .notes, .tasks, .scratchpad: true
        }
    }

    /// A tab's icon and the label under it; what is read out is the screen's full name.
    private func tabLabel(_ place: PhoneNavigation.Place) -> some View {
        Label(place.tabTitle, systemImage: place.symbol).accessibilityLabel(place.name)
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
