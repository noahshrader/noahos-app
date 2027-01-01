import SwiftUI

// Career Discovery's page, the same on the Mac (in the Feed's reader) and on the phone and iPad (in the Feed's reader column, or the next screen of an iPhone): a top line, a filter and a
// search, and a card for each role, the strongest first. The data is the feed's (`CareerFeed`, read from the cloud); nothing here is a note.

/// The words of the Feed's row and the page's top line, from the cloud's status.
enum CareerSummary {
    /// "Ran 2 hours ago", or that it has not.
    static func lastRan(_ status: CareerStatus?) -> String {
        guard let last = status?.lastRunAt.flatMap(CareerDate.parse) else { return "Not run yet" }
        return "Ran \(last.formatted(.relative(presentation: .named)))"
    }
}

/// The page: what it says at the top, the filter and search, and the cards.
struct CareerPage: View {
    let feed: CareerFeed

    var body: some View {
        @Bindable var feed = feed
        VStack(alignment: .leading, spacing: 14) {
            topLine
            controls(filter: $feed.filter, search: $feed.search)
            if let problem = feed.problem { Text(problem).themedFont(.callout).foregroundStyle(.red) }
            cards
        }
        .frame(maxWidth: 720, alignment: .leading)
        .task { feed.loadRoles() }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApp.didBecomeActive)) { _ in feed.loadRoles(); feed.refreshStatus() }
        .onDisappear { feed.pageLeft() }
    }

    /// The filter and the search: side by side on the Mac, one over the other where the screen is narrow.
    @ViewBuilder private func controls(filter: Binding<CareerFilter>, search: Binding<String>) -> some View {
        let picker = Picker("Show", selection: filter) { ForEach(CareerFilter.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        let field = TextField("Search", text: search).textFieldStyle(.roundedBorder)
        #if os(macOS)
        HStack(spacing: 12) { picker.fixedSize(); field.frame(maxWidth: 240) }
        #else
        VStack(spacing: 10) { picker; field.autocorrectionDisabled().textInputAutocapitalization(.never) }
        #endif
    }

    /// How many are new, when it last ran, and whether every source was read (a failed one is named, and on the Mac leads to Settings).
    @ViewBuilder private var topLine: some View {
        let failed = (feed.status?.sources ?? []).filter { $0.ok == false }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(feed.newCount) new · \(CareerSummary.lastRan(feed.status))").themedFont(.callout).foregroundStyle(.secondary)
            if !failed.isEmpty {
                let label = Label("\(failed.map(\.name).formatted(.list(type: .and))) could not be read", systemImage: "exclamationmark.triangle").themedFont(.callout)
                #if os(macOS)
                SettingsLink { label }.buttonStyle(.plain).foregroundStyle(.secondary)
                #else
                label.foregroundStyle(.secondary)
                #endif
            }
        }
    }

    @ViewBuilder private var cards: some View {
        if feed.roles.isEmpty {
            if feed.hasLoaded { Text(emptyText).themedFont(.callout).foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        } else {
            LazyVStack(alignment: .leading, spacing: SectionCard.cardGap) {
                ForEach(feed.roles) { role in
                    CareerRoleCard(role: role) { state in feed.act(on: role, state) }
                }
            }
        }
    }

    /// Said plainly, never filler.
    private var emptyText: String {
        if !feed.search.trimmingCharacters(in: .whitespaces).isEmpty { return "No roles match." }
        switch feed.filter {
        case .new:
            guard let last = feed.status?.lastRunAt.flatMap(CareerDate.parse) else { return "Nothing yet. Career Discovery has not looked for roles." }
            return "Nothing new since \(last.formatted(.relative(presentation: .named)))."
        case .open: return "No open roles."
        case .saved: return "Nothing saved."
        case .dismissed: return "Nothing dismissed."
        }
    }
}
