import SwiftUI

/// One role found by Career Discovery, with what is needed to decide and nothing that opens a detail screen: the role and company, the priority, where and what it pays and when it was found,
/// why it fits (the model's words) and what to check, a **View job** link to the original posting, and Save and Dismiss. Shared by the Mac's page and the phone's (`CareerPage`).
struct CareerRoleCard: View {
    let role: CareerRole
    let act: (CareerUserState) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(role.title).themedFont(.headline, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                    Text(role.company).themedFont(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let priority = role.priority { PriorityTag(priority: priority) }
            }
            Text(details).themedFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let fit = role.fitSummary, !fit.isEmpty {
                Text(fit).themedFont(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let caveats = role.caveats, !caveats.isEmpty {
                Text("Check: \(caveats)").themedFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !role.listed { Text("No longer listed").themedFont(.caption, weight: .semibold).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                if let link = role.link { Button("View job") { openURL(link) }.buttonStyle(.borderedProminent) }
                switch role.userState {
                case .open:
                    Button("Save") { act(.saved) }
                    Button("Dismiss") { act(.dismissed) }
                case .saved:
                    Button("Saved", systemImage: "checkmark") { act(.open) }.accessibilityHint("Takes it out of Saved")
                    Button("Dismiss") { act(.dismissed) }
                case .dismissed:
                    Button("Put back") { act(.open) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .sectionCard(.outlined)
        .accessibilityElement(children: .contain)
    }

    /// Where, whether it may be done from here, what it pays, and when it was found: the parts that are known.
    private var details: String {
        var parts: [String] = []
        if !role.location.isEmpty { parts.append(role.location) }
        parts.append(role.eligibility.title)
        if let pay = role.salaryText, !pay.isEmpty { parts.append(pay) }
        if let found = role.foundDate { parts.append("Found \(found.formatted(.relative(presentation: .named)))") }
        return parts.joined(separator: " · ")
    }
}

/// The priority as a small label: the strongest in the accent, the others outlined.
private struct PriorityTag: View {
    let priority: CareerPriority
    @Environment(\.accentSolid) private var accentSolid

    var body: some View {
        let strongest = priority == .high
        Text(priority.rawValue)
            .themedFont(.caption, weight: .semibold)
            .foregroundStyle(strongest ? Color.white : (priority == .medium ? Color.primary : Color.secondary))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background { if strongest { Capsule().fill(accentSolid) } else { Capsule().strokeBorder(Color(Palette.Line.border)) } }
            .accessibilityLabel("Priority \(priority.rawValue)")
    }
}
