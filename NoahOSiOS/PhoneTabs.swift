import SwiftUI
import UniformTypeIdentifiers

/// Where the person is among the app's top-level screens: Home, the notes, Tasks, the inbox and the Feed (the Mac keeps Tasks and the Feed in
/// its right sidebar, and the inbox below Home). The tab bar (`PhoneTabs`) changes it, and so does a note opened from elsewhere (`show`).
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case home
        case notes
        case inbox
        case side(RightSidebarTab)

        var name: String {
            switch self {
            case .home: "Home"
            case .notes: "Notes"
            case .inbox: "Inbox"
            case .side(let tab): tab.title
            }
        }

        var symbol: String {
            switch self {
            case .home: "house"
            case .notes: "folder"
            case .inbox: "tray"
            case .side(.tasks): "checklist"      // a list with checks, where the Mac's sidebar has a circle
            case .side(let tab): tab.symbol
            }
        }
    }

    var place = Place.home      // where the app opens

    /// A note was opened (`PhoneVault.open`): it is read in the tab it belongs to.
    func show(_ noteID: String, in vault: PhoneVault) {
        place = vault.isInInbox(noteID) ? .inbox : .notes
    }

    init() {
        // Debug builds: `-devTab home|notes|inbox|tasks|feed` starts on that tab, for the simulator; opening a vault starts on the notes.
        if let name = PhoneVault.launchValue("-devTab") {
            if name == "home" { place = .home } else if name == "notes" { place = .notes } else if name == "inbox" { place = .inbox } else if let tab = RightSidebarTab(rawValue: name) { place = .side(tab) }
        } else if PhoneVault.launchValue("-devVault") != nil { place = .notes }
    }
}

/// The screens, chosen with the system's tab bar (Liquid Glass) at the bottom: one icon for each, no labels (Home, Notes, Tasks, Inbox, Feed). Each screen keeps where it is (the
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
            Tab(value: PhoneNavigation.Place.notes) { VaultRootView().searchPage() } label: { icon(.notes) }
            Tab(value: PhoneNavigation.Place.side(.tasks)) { TasksScreen().searchPage() } label: { icon(.side(.tasks)) }
            Tab(value: PhoneNavigation.Place.inbox) { InboxScreen().searchPage() } label: { icon(.inbox) }
            Tab(value: PhoneNavigation.Place.side(.feed)) { FeedScreen().searchPage() } label: { icon(.side(.feed)) }
        }
        .onChange(of: navigation.place) { vault.endSearch() }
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
