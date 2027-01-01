import SwiftUI

// Career Discovery in the Mac's Feed: a row in a section of its own above the topics (only while the feature is switched on in Settings, with a badge of what is new), and, where a topic's summary would be,
// its page: a top line, a filter and search, and a card for each role, the strongest first. The data is the model's (`CareerModel`, read from the cloud); nothing here is a note.

/// The Career section's row: its name, when discovery last ran, and a badge of what is new. The same height and selection as a topic's row.
struct CareerFeedRow: View {
    @Environment(CareerModel.self) private var career
    @Environment(\.typography) private var typography
    @Environment(\.accentSolid) private var accentSolid
    let onAccent: Bool
    let isSelected: Bool

    var body: some View {
        let colors = RowTextColors(onAccent: onAccent)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Feed.careerTitle).lineLimit(1).font(typography.font(.listTitle)).foregroundStyle(colors.title)
                Text(CareerSummary.lastRan(career.status)).lineLimit(1).rowDetailStyle(typography, colors: colors)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CountBadge(count: career.newCount)
                .environment(\.backgroundProminence, onAccent ? .increased : .standard)      // the row draws its own selection, so the badge is told it is on one
        }
        .frame(height: NoteThumbnail.side)
        .background { if isSelected { NoteRow.selection(onAccent: onAccent, accent: accentSolid) } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Feed.careerTitle), \(career.newCount) new")
    }
}

/// The words of the row and the page's top line, from the cloud's status.
enum CareerSummary {
    /// "Ran 2 hours ago", or that it has not.
    static func lastRan(_ status: CareerStatus?) -> String {
        guard let last = status?.lastRunAt.flatMap(CareerDate.parse) else { return "Not run yet" }
        return "Ran \(last.formatted(.relative(presentation: .named)))"
    }
}

/// The page: what it says at the top, the filter and search, and the cards.
struct CareerPage: View {
    @Environment(CareerModel.self) private var career

    var body: some View {
        @Bindable var career = career
        VStack(alignment: .leading, spacing: 14) {
            topLine
            HStack(spacing: 12) {
                Picker("Show", selection: $career.filter) {
                    ForEach(CareerFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField("Search", text: $career.search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            }
            if let problem = career.pageProblem { Text(problem).themedFont(.callout).foregroundStyle(.red) }
            cards
        }
        .frame(maxWidth: 720, alignment: .leading)
        .task { career.loadRoles() }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApp.didBecomeActive)) { _ in career.loadRoles() }
        .onDisappear { career.pageLeft() }
    }

    /// How many are new, when it last ran, and whether every source was read (a failed one is named and leads to Settings).
    @ViewBuilder private var topLine: some View {
        let failed = (career.status?.sources ?? []).filter { $0.ok == false }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(career.newCount) new · \(CareerSummary.lastRan(career.status))").themedFont(.callout).foregroundStyle(.secondary)
            if !failed.isEmpty {
                SettingsLink {
                    Label("\(failed.map(\.name).formatted(.list(type: .and))) could not be read", systemImage: "exclamationmark.triangle")
                        .themedFont(.callout)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var cards: some View {
        if career.roles.isEmpty {
            if career.hasLoaded { Text(emptyText).themedFont(.callout).foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        } else {
            LazyVStack(alignment: .leading, spacing: SectionCard.cardGap) {
                ForEach(career.roles) { role in
                    CareerRoleCard(role: role) { state in career.act(on: role, state) }
                }
            }
        }
    }

    /// Said plainly, never filler.
    private var emptyText: String {
        if !career.search.trimmingCharacters(in: .whitespaces).isEmpty { return "No roles match." }
        switch career.filter {
        case .new:
            guard let last = career.status?.lastRunAt.flatMap(CareerDate.parse) else { return "Nothing yet. Career Discovery has not looked for roles." }
            return "Nothing new since \(last.formatted(.relative(presentation: .named)))."
        case .open: return "No open roles."
        case .saved: return "Nothing saved."
        case .dismissed: return "Nothing dismissed."
        }
    }
}
