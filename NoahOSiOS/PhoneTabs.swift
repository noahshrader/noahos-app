import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Where the person is among the app's top-level screens: Home, the planner (while it is on), the notes, Tasks and More, which holds the Timeline (with the planner on), the Feed,
/// the Scratchpad and the inbox (while it is on) (the Mac keeps Tasks in its right sidebar, the planner and the inbox above its folders). The tab bar (`PhoneTabs`) changes it,
/// and so does a note opened from elsewhere (`show`).
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case home
        case planner
        case tasks
        case notes
        case more

        var name: String {
            switch self {
            case .home: "Home"
            case .planner: "Planner"
            case .notes: "Notes"
            case .more: "More"
            case .tasks: RightSidebarTab.tasks.title
            }
        }

        var symbol: String {
            switch self {
            case .home: "house"
            case .planner: Planner.folderSymbol
            case .notes: "text.book.closed"      // a notebook
            case .more: "ellipsis"
            case .tasks: RightSidebarTab.tasks.symbol
            }
        }

        /// Whether the tab is in the bar: the planner's while dailies are kept.
        func isShown(in state: VaultState) -> Bool {
            switch self {
            case .planner: state.plannerFolder != nil
            case .home, .notes, .tasks, .more: true
            }
        }
    }

    /// What More shows: the screen chosen in its menu (`MoreMenu`), which stays until another is.
    enum MoreItem: Hashable, CaseIterable {
        case inbox, scratchpad, feed, timeline      // in the order of More's menu

        var title: String {
            switch self {
            case .timeline: "Timeline"
            case .feed: RightSidebarTab.feed.title
            case .scratchpad: Scratchpad.name
            case .inbox: "Inbox"
            }
        }

        var symbol: String {
            switch self {
            case .timeline: TimelinePage.symbol
            case .feed: RightSidebarTab.feed.symbol
            case .scratchpad: Scratchpad.symbol
            case .inbox: InboxSettings.symbol
            }
        }

        /// Whether the menu offers it: the inbox while it is on in Settings, the Timeline while dailies are kept (it is made of their pictures).
        func isShown(in state: VaultState) -> Bool {
            switch self {
            case .inbox: state.inbox.enabled
            case .timeline: state.plannerFolder != nil
            case .scratchpad, .feed: true
            }
        }
    }

    var place = Place.home      // where the app opens
    /// What More shows, once something has been chosen in its menu; More is not a place before that.
    var moreItem: MoreItem?
    /// The screen shown when More's menu was opened from another tab, as a picture (`TabBarChrome.backdrop`), which More shows behind the menu while the bar lights it; nil
    /// once the menu is closed.
    var backdrop: UIImage?

    /// A note was opened (`PhoneVault.open`): it is read in the tab it belongs to, the Scratchpad and the inbox's in More.
    func show(_ noteID: String, in vault: PhoneVault) {
        if vault.isScratchpad(noteID) {
            place = .more; moreItem = .scratchpad
        } else if vault.isInInbox(noteID) {
            place = .more; moreItem = .inbox
        } else {
            place = vault.isInPlanner(noteID) ? .planner : .notes
        }
    }

    #if DEBUG
    init() {
        // Debug builds: `-devTab home|planner|tasks|notes|timeline|feed|inbox|scratchpad` starts on that tab (the last four in More), for the simulator; a launch on a vault of its own (`-devVault`, the scenarios')
        // starts on Notes, where they drive the lists and the notes.
        if LaunchArguments.value(after: "-devVault") != nil { place = .notes }
        if let name = LaunchArguments.value(after: "-devTab") {
            switch name {
            case "home": place = .home
            case "planner": place = .planner
            case "notes": place = .notes
            case "tasks": place = .tasks
            case "timeline": place = .more; moreItem = .timeline
            case "feed": place = .more; moreItem = .feed
            case "inbox": place = .more; moreItem = .inbox
            case "scratchpad": place = .more; moreItem = .scratchpad
            default: break
            }
        }
    }
    #endif
}

/// The screens, chosen with the system's tab bar (Liquid Glass) at the bottom: an icon and a label for each (Home, Planner, Notes, Tasks, More). Each screen keeps where it is (the
/// notes, the folder and note open) while another is shown, and is made when first chosen, so Reminders access is asked for when Tasks is opened,
/// not at launch. The bar is on every view: a note being read and the search page too.
struct PhoneTabs: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TasksModel.self) private var tasks
    @State private var navigation = PhoneNavigation()
    /// Where More's icon is in the window while its menu is open (`TabBarChrome.frame(ofTab:)`), which the menu points at; nil while it is closed.
    @State private var moreMenuAnchor: CGRect?

    /// The tabs' badges (the day's open tasks) are the accent colour with white text, not the system's red. Set once, before the bar is made.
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
            if isShown(.planner) {      // while dailies are kept
                Tab(value: PhoneNavigation.Place.planner) { PlannerScreen().searchPage() } label: { tabLabel(.planner) }
            }
            Tab(value: PhoneNavigation.Place.notes) { VaultRootView().searchPage() } label: { tabLabel(.notes) }
            Tab(value: PhoneNavigation.Place.tasks) { TasksScreen().searchPage() } label: { tabLabel(.tasks) }
                .badge(tasks.remainingToday)
            Tab(value: PhoneNavigation.Place.more) { MoreScreen().searchPage() } label: { tabLabel(.more) }
        }
        .overlay { moreMenu }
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
        .task { if ProcessInfo.processInfo.arguments.contains("-devMoreMenu") { try? await Task.sleep(for: .seconds(2)); openMoreMenu() } }      // More's menu up, for a screenshot
        .task { if ProcessInfo.processInfo.arguments.contains("-devNavigation") { await NavigationScenario.run(vault: vault, navigation: navigation) } }
        #endif
    }

    /// The tab shown: the one the person is in, or the Notes while that tab is not there (the planner's while dailies are not kept, More's while what it shows is not offered).
    /// A tap on More does not change it: it opens and closes More's menu, and only a choice in the menu does; the bar lights More while the menu is open, and lights the tab
    /// that was shown again once it is closed with no choice. A tap on another tab closes the menu and goes there at once (`TabBarPassthrough`).
    private var shownPlace: Binding<PhoneNavigation.Place> {
        Binding(get: {
            if moreMenuAnchor != nil { return .more }
            return isShown(navigation.place) ? navigation.place : .notes
        }, set: { place in
            if place == .more { moreMenuAnchor == nil ? openMoreMenu() : closeMoreMenu(); return }
            let menuWasOpen = moreMenuAnchor != nil
            closeMoreMenu()
            if place == navigation.place, !menuWasOpen { DispatchQueue.main.async { ShownTabToTop.scroll() } }      // the tab shown, tapped again; after the tab view's own answer, which this replaces
            navigation.place = place
        })
    }

    private func isShown(_ place: PhoneNavigation.Place) -> Bool {
        guard place.isShown(in: vault.state) else { return false }
        return place != .more || navigation.moreItem?.isShown(in: vault.state) == true
    }

    private func openMoreMenu() {
        guard let anchor = TabBarChrome.frame(ofTab: PhoneNavigation.Place.more.name) else { return }
        if navigation.place != .more { navigation.backdrop = TabBarChrome.backdrop() }      // the screen being left, kept behind the menu
        moreMenuAnchor = anchor
    }

    private func closeMoreMenu() {
        moreMenuAnchor = nil
        navigation.backdrop = nil
    }

    /// More's menu, a native popover pointing at More's icon (on a phone too, where a popover would otherwise come up as a sheet), with what More holds now.
    private var moreMenu: some View {
        let isPresented = Binding(get: { moreMenuAnchor != nil }, set: { if !$0 { closeMoreMenu() } })
        let anchor = moreMenuAnchor ?? .zero
        return GeometryReader { window in      // the window's space, as the anchor is (the overlay runs under the safe areas)
            Color.clear
                .frame(width: anchor.width, height: anchor.height)
                .popover(isPresented: isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: anchor.midY > window.size.height / 2 ? .bottom : .top) {      // the bar below, or above on an iPad
                    MoreMenu(items: PhoneNavigation.MoreItem.allCases.filter { $0.isShown(in: vault.state) }, inboxCount: vault.inboxFolderNode?.ownCount ?? 0) { item in
                        closeMoreMenu()
                        navigation.moreItem = item
                        navigation.place = .more
                    }
                    .presentationCompactAdaptation(.popover)
                }
                .position(x: anchor.midX, y: anchor.midY)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// A tab's icon and the label under it.
    private func tabLabel(_ place: PhoneNavigation.Place) -> some View {
        Label(place.name, systemImage: place.symbol)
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
