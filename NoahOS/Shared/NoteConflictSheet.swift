import SwiftUI

/// What the person is asked when a note changed on disk under their unsaved edits and the two cannot be combined (`TextMerge`): the
/// places where both changed the same lines, side by side, and what else differs, so that the choice of a version is made knowing
/// what it would lose. The same on the Mac and the phone.
struct NoteConflictSheet: View {
    let session: NoteFileSession
    let onDisk: Data

    @State private var review = Review.loading

    var body: some View {
        ComparisonSheet(title: "This Note Changed on Disk", summary: summary, review: review, labels: .init(mine: "Yours", theirs: "On disk")) {
            ChoiceNote("Keep My Version makes the file your text. Use Version on Disk drops your changes. Save Mine as a Copy puts your text in “\(session.name) (my edits)” and shows the file.")
            ChoiceButton("Keep My Version") { await session.keepMine(overwriting: onDisk) }
            ChoiceButton("Use Version on Disk", role: .destructive) { await session.useDiskVersion() }
            ChoiceButton("Save Mine as a Copy") { await session.saveMineAsCopy() }
            Button("Cancel", role: .cancel) { session.conflict = nil }
        }
        .task { review = await Review(base: session.baseText, mine: session.liveText(), theirs: onDisk) }
    }

    private var summary: String {
        let places = if case .regions(let regions) = review { regions.filter { $0.kind == .conflict }.count } else { 0 }
        let ending = "Nothing has been overwritten. Choose which version to keep."
        switch places {
        case 0: return "Something else changed this note after you opened it, and the two versions cannot be combined. \(ending)"
        case 1: return "One place was changed in both versions, so they cannot be combined. \(ending)"
        default: return "\(places) places were changed in both versions, so they cannot be combined. \(ending)"
        }
    }
}

/// What the person is asked when iCloud kept another version of a note, from a change made on two devices at once: how it differs
/// from the note, and which to keep (or both). Nothing is lost whichever is chosen, as the other can be kept as a note of its own.
struct NoteVersionSheet: View {
    let session: NoteFileSession
    let other: ConflictingVersion

    @State private var review = Review.loading

    var body: some View {
        ComparisonSheet(title: "Two Versions of This Note", summary: summary, review: review, labels: .init(mine: "This version", theirs: "Other version", oneSided: "Where they differ")) {
            ChoiceNote("Keep This Version drops the other. Use Other Version replaces the note with it. Keep Both saves the other as “\(session.name) (conflicted copy)”.")
            ChoiceButton("Keep This Version") { await session.keepThisVersion(over: other) }
            ChoiceButton("Use Other Version", role: .destructive) { await session.useOtherVersion(other) }
            ChoiceButton("Keep Both") { await session.keepBoth(with: other) }
            Button("Decide Later", role: .cancel) { session.conflict = nil }
        }
        .task { review = await Review(base: session.baseText, mine: session.baseText, theirs: other.data) }
    }

    private var summary: String {
        var saved = "iCloud kept another version of this note, from a change made on two devices at once."
        if let device = other.device, let date = other.modified { saved += " It was saved on \(device), \(date.formatted(date: .abbreviated, time: .shortened))." }
        else if let date = other.modified { saved += " It was saved \(date.formatted(date: .abbreviated, time: .shortened))." }
        return saved + " Nothing has been overwritten."
    }
}

/// A small mark for a note that has another version waiting for a choice, in its row of a list.
struct ConflictingVersionsBadge: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Has two versions to choose between")
    }
}

/// What is known of how two versions of a text differ, once it has been worked out.
private enum Review {
    case loading, regions([TextMerge.Region]), notComparable

    /// The places where each side changed the note, from the text as it was, as the person has it, and as the file has it.
    init(base: String, mine: String?, theirs: Data) async {
        guard case .editable(let theirs) = NoteContent.decode(theirs), let mine else { self = .notComparable; return }
        let regions = await offMain { TextMerge.regions(base: base, mine: mine, theirs: theirs) }
        self = regions.map { .regions($0.filter { $0.kind != .same }) } ?? .notComparable
    }
}

private struct Labels {
    let mine: String
    let theirs: String
    var oneSided = "Changed in one version only"    // the heading of the places where only one version differs from the original
}

/// The layout of both sheets: what happened, the places that differ, and the choices, which are kept in view at the bottom.
private struct ComparisonSheet<Choices: View>: View {
    let title: String
    let summary: String
    let review: Review
    let labels: Labels
    @ViewBuilder let choices: Choices

    var body: some View {
        #if os(iOS)
        NavigationStack { page.sheetCloseButton().navigationBarTitleDisplayMode(.inline) }.threeQuarterSheet()
        #else
        page
        #endif
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).themedFont(.title3, weight: .semibold)
                    Text(summary).foregroundStyle(.secondary)
                }
                switch review {
                case .loading: ProgressView().frame(maxWidth: .infinity)
                case .notComparable: EmptyView()
                case .regions(let regions): RegionList(regions: regions, labels: labels)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) { choices }
                .padding(.horizontal, 20).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        #if os(macOS)
        .frame(width: 540, height: 600)
        #endif
    }
}

/// What the choices below it do.
private struct ChoiceNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).themedFont(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
}

private struct ChoiceButton: View {
    let title: String
    let role: ButtonRole?
    let action: () async -> Void
    @Environment(\.accentTint) private var accentTint

    init(_ title: String, role: ButtonRole? = nil, action: @escaping () async -> Void) { self.title = title; self.role = role; self.action = action }

    var body: some View {
        Button(role: role) { Task { await action() } } label: { Text(title).themedFont(.body).fontWeight(.medium).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(role == .destructive ? .red : accentTint)      // the theme's accent, but red for the one that discards
    }
}

/// The places, those changed in both versions first: these are what the choice is between. The others are what each choice would
/// also take along.
private struct RegionList: View {
    let regions: [TextMerge.Region]
    let labels: Labels

    var body: some View {
        let both = regions.filter { $0.kind == .conflict }, one = regions.filter { $0.kind != .conflict }
        VStack(alignment: .leading, spacing: 24) {
            if !both.isEmpty { group("Changed in both", both) }
            if !one.isEmpty { group(labels.oneSided, one, note: "Whichever version you keep, the other one’s changes here are not kept.") }
        }
    }

    private func group(_ title: String, _ regions: [TextMerge.Region], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).themedFont(.headline)
                if let note { Text(note).themedFont(.caption).foregroundStyle(.secondary) }
            }
            ForEach(regions) { RegionView(region: $0, labels: labels) }
        }
    }
}

private struct RegionView: View {
    let region: TextMerge.Region
    let labels: Labels

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Line \(region.line)").themedFont(.subheadline).foregroundStyle(.secondary)
            Lines(title: labels.mine, lines: region.mine, unchanged: region.kind == .theirs)
            Lines(title: labels.theirs, lines: region.theirs, unchanged: region.kind == .mine)
        }
    }
}

/// One version of a place: its lines in a box, or that there are none (deleted, or not there), or that it is as it was.
private struct Lines: View {
    let title: String
    let lines: [String]
    let unchanged: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(unchanged ? "\(title) (unchanged)" : title).themedFont(.caption).foregroundStyle(.secondary)
            Group {
                if lines.isEmpty { Text("Nothing").italic().foregroundStyle(.secondary) }
                else { Text(lines.joined(separator: "\n")).lineLimit(8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(unchanged ? Palette.Fill.subtle : Palette.Fill.muted), in: RoundedRectangle(radius: Radius.box))
            .foregroundStyle(unchanged ? .secondary : .primary)
        }
    }
}
