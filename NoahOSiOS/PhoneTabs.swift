import SwiftUI

/// Where the person is among the app's top-level screens: the notes, then what the Mac keeps in its right sidebar (Tasks, Goals, the
/// Feed). The bar at the bottom (`PhoneTabBar`) changes it, and so does a link followed in the Feed.
@MainActor @Observable final class PhoneNavigation {
    enum Place: Hashable {
        case notes
        case side(RightSidebarTab)
    }

    var place = Place.notes
    /// How many times the search field was tapped on a screen that cannot take the typing itself (the folders), so that the notes list
    /// is brought forward each time, not only the first.
    private(set) var searchRequests = 0
    /// How many times the Notes icon was tapped while the notes were already showing, so that they go back to the folders each time.
    private(set) var foldersRequests = 0
    /// Set by such a tap until the notes list's own field has taken the keyboard.
    private(set) var wantsSearchFocus = false

    func showSearch() {
        place = .notes
        wantsSearchFocus = true
        searchRequests += 1
    }

    /// The Notes icon: the notes if something else is showing, and the folders if the notes already are, as in Apple Notes.
    func chooseNotes() {
        if place == .notes { foldersRequests += 1 } else { place = .notes }
    }

    /// The field that types has been asked for the keyboard: the request is answered, once.
    func takeSearchFocusRequest() -> Bool {
        defer { wantsSearchFocus = false }
        return wantsSearchFocus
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

/// What the bar shows above its icons on a screen of the notes.
enum PhoneSearch {
    case none
    /// A field that, tapped, brings the notes list forward with the keyboard up (the folders).
    case opensList
    /// The field itself (the notes list). What is typed searches every note, wherever the list is.
    case field
}

/// A choice among a screen's own parts (the Feed's topics) as a Liquid Glass select above the bar's icons, in the place of the search field.
struct PhoneSelect {
    /// What the select is, for what is read out.
    let label: String
    let options: [String]
    let selection: String
    let choose: (String) -> Void
}

/// The bar at the bottom: the search field when the screen has one (Liquid Glass, as the system's own), and under it the icons, one for
/// each screen, with a rounded shape behind the one shown: no labels, no bar of its own. While the field has the keyboard the icons give
/// way to its close button, a glass circle with an X that clears the search and puts the keyboard away.
private struct PhoneTabBar: View {
    @Environment(PhoneNavigation.self) private var navigation
    @Environment(PhoneVault.self) private var vault
    @FocusState private var isTyping: Bool
    let search: PhoneSearch
    let select: PhoneSelect?
    /// Whether this screen's field is the one to type in (not the folders', which only opens the list).
    private var types: Bool { search == .field }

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
            .frame(maxWidth: .infinity)       // spread evenly across the bar
            .contentShape(Rectangle())
    }

    var body: some View {
        VStack(spacing: 0) {
            if search != .none { searchRow.padding(.bottom, isTyping ? 0 : 10) }
            if let select { selectRow(select).padding(.bottom, 10) }
            if !isTyping { icons }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, isTyping ? 6 : -8)      // lower, closer to the home indicator, as there is room there
        .animation(.default, value: isTyping)
        .background {
            // The app's own background, as a scrim over what scrolls under the bar (which the system blurs): light at the bar's top edge
            // so that it shows, heavy behind the icons so the bar reads as the app's black. It runs on under the home indicator.
            LinearGradient(colors: [Color(uiColor: .systemBackground).opacity(0.2), Color(uiColor: .systemBackground).opacity(0.8)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
        .onAppear { takeKeyboardIfAsked() }
        .onChange(of: navigation.wantsSearchFocus) { takeKeyboardIfAsked() }
    }

    private var icons: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.place) { item in
                let isSelected = navigation.place == item.place
                Button { if item.place == .notes { navigation.chooseNotes() } else { navigation.place = item.place } } label: { icon(item.symbol, isSelected: isSelected) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var searchRow: some View {
        @Bindable var vault = vault
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    if types {
                        TextField("Search", text: $vault.searchText)
                            .focused($isTyping)
                            .submitLabel(.search)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { isTyping = false }        // the keyboard goes, the results stay
                    } else {
                        Text(vault.searchText.isEmpty ? "Search" : vault.searchText)
                            .foregroundStyle(vault.searchText.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .contentShape(Capsule())
                .onTapGesture { if types { isTyping = true } else { navigation.showSearch() } }
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityElement(children: types ? .contain : .ignore)
                .accessibilityLabel("Search")
                .accessibilityAddTraits(types ? [] : .isButton)
                if isTyping {
                    Button { vault.searchText = ""; isTyping = false } label: {
                        Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
                    .accessibilityLabel("Close Search")
                }
            }
        }
    }

    private func selectRow(_ select: PhoneSelect) -> some View {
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
    }

    /// The folders' field asked for the keyboard, and the notes list, which has the field to type in, has come forward.
    private func takeKeyboardIfAsked() {
        guard types, navigation.takeSearchFocusRequest() else { return }
        isTyping = true
    }
}

extension View {
    /// Puts the bar of icons at the bottom of a top-level screen, with what scrolls running under it (and clear of it at the end), and
    /// above them the search field, or a select, if the screen has one. A note being read has the whole screen, so it does not have the bar.
    func phoneTabBar(search: PhoneSearch = .none, select: PhoneSelect? = nil) -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) { PhoneTabBar(search: search, select: select) }
    }
}
