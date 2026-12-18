import SwiftUI

/// What the person is asked when a note changed on disk under their unsaved edits and the two cannot be combined (`TextMerge`): the
/// places where both changed the same lines, side by side, and what else differs, so that the choice of a version is made knowing
/// what it would lose. The same on the Mac and the phone.
struct NoteConflictSheet: View {
    let session: NoteFileSession
    let onDisk: Data

    private enum Review { case loading, regions([TextMerge.Region]), notComparable }
    @State private var review = Review.loading

    private var name: String { session.url.deletingPathExtension().lastPathComponent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This Note Changed on Disk").font(.title3.weight(.semibold))
                    Text(summary).foregroundStyle(.secondary)
                }
                switch review {
                case .loading: ProgressView().frame(maxWidth: .infinity)
                case .notComparable: EmptyView()
                case .regions(let regions): RegionList(regions: regions)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { choices }
        .task { await compare() }
        #if os(macOS)
        .frame(width: 540, height: 600)
        #else
        .presentationDetents([.large])
        #endif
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

    private var choices: some View {
        VStack(spacing: 8) {
            Text("Keep My Version makes the file your text. Use Version on Disk drops your changes. Save Mine as a Copy puts your text in “\(name) (my edits)” and shows the file.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            choice("Keep My Version") { await session.keepMine(overwriting: onDisk) }
            choice("Use Version on Disk", role: .destructive) { await session.useDiskVersion() }
            choice("Save Mine as a Copy") { await session.saveMineAsCopy() }
            Button("Cancel", role: .cancel) { session.conflict = nil }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func choice(_ title: String, role: ButtonRole? = nil, action: @escaping () async -> Void) -> some View {
        Button(role: role) { Task { await action() } } label: { Text(title).fontWeight(.medium).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
            .controlSize(.large)
    }

    /// The places where each side changed the note, from the text as it was, as the person has it, and as the file has it.
    private func compare() async {
        guard case .editable(let theirs) = NoteContent.decode(onDisk), let mine = session.liveText() else { review = .notComparable; return }
        let base = session.baseText
        let regions = await Task.detached(priority: .userInitiated) { TextMerge.regions(base: base, mine: mine, theirs: theirs) }.value
        review = regions.map { .regions($0.filter { $0.kind != .same }) } ?? .notComparable
    }
}

/// The places, those changed in both versions first: these are what the choice is between. The others are what each choice would
/// also take along.
private struct RegionList: View {
    let regions: [TextMerge.Region]

    var body: some View {
        let both = regions.filter { $0.kind == .conflict }, one = regions.filter { $0.kind != .conflict }
        VStack(alignment: .leading, spacing: 24) {
            if !both.isEmpty { group("Changed in both", both) }
            if !one.isEmpty { group("Changed in one version only", one, note: "Whichever version you keep, the other one's changes here are not kept.") }
        }
    }

    private func group(_ title: String, _ regions: [TextMerge.Region], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            ForEach(regions) { RegionView(region: $0) }
        }
    }
}

private struct RegionView: View {
    let region: TextMerge.Region

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Line \(region.line)").font(.subheadline).foregroundStyle(.secondary)
            Lines(title: "Yours", lines: region.mine, unchanged: region.kind == .theirs)
            Lines(title: "On disk", lines: region.theirs, unchanged: region.kind == .mine)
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
            Text(unchanged ? "\(title) (unchanged)" : title).font(.caption).foregroundStyle(.secondary)
            Group {
                if lines.isEmpty { Text("Nothing").italic().foregroundStyle(.secondary) }
                else { Text(lines.joined(separator: "\n")).lineLimit(8) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(unchanged ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(unchanged ? .secondary : .primary)
        }
    }
}
