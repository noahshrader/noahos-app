import Foundation

nonisolated enum GranolaOwnershipVerdict: Equatable, Sendable { case owned, notOwned, unknown }

/// Why the "only meetings I recorded" check could not be applied to some meetings.
nonisolated enum GranolaOwnerFilterState: Equatable, Sendable {
    case applied
    case noIdentity
    case identityUnmatched
}

/// Granola workspaces share notes across the organization, so a sync would otherwise import meetings a teammate recorded.
/// Granola says who recorded a meeting (`captured_by_me`); when it does not, the connected account is matched against the
/// meeting's participants, by email or by name.
nonisolated struct GranolaOwnerIdentities: Equatable, Sendable {
    var emails: Set<String> = []
    var names: Set<String> = []

    var isEmpty: Bool { emails.isEmpty && names.isEmpty }

    init(emails: Set<String> = [], names: Set<String> = []) { self.emails = emails; self.names = names }

    init(_ identity: GranolaAccountIdentity) {
        emails = Set(Self.emailSeparators.split(identity.email).compactMap(Self.normalizeEmail))
        names = Set(Self.nameSeparators.split(identity.name).compactMap(Self.normalizeName))
    }

    private static let emailSeparators = GranolaPattern("[,;\\s]+")
    private static let nameSeparators = GranolaPattern("[,;\\n]+")

    private static let wrapping = GranolaPattern("^[<(\"'\\[]+|[>)\"'\\],.;]+$")
    private static let tags = GranolaPattern("<[^>]*>")
    private static let emailShape = GranolaPattern("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$")

    private static func stripWrapping(_ value: String) -> String {
        wrapping.replacing(in: value.trimmingCharacters(in: .whitespacesAndNewlines), with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizeEmail(_ value: String) -> String? {
        let email = stripWrapping(value).lowercased()
        return emailShape.test(email) ? email : nil
    }

    static func normalizeName(_ value: String) -> String? {
        let name = GranolaText.collapseWhitespace(stripWrapping(Self.tags.replacing(in: value, with: ""))).lowercased()
        return name.isEmpty || name.contains("@") ? nil : name
    }

    func matches(_ participant: GranolaParticipant) -> Bool {
        if let email = Self.normalizeEmail(participant.email), emails.contains(email) { return true }
        if let name = Self.normalizeName(participant.name) { return names.contains(name) }
        return false
    }
}

nonisolated enum GranolaOwnership {
    static func verdict(for meeting: GranolaMeetingSummary, identities: GranolaOwnerIdentities) -> GranolaOwnershipVerdict {
        if let mine = meeting.capturedByMe { return mine ? .owned : .notOwned }
        guard !identities.isEmpty, !meeting.participants.isEmpty else { return .unknown }
        let creators = meeting.participants.filter(\.isCreator)
        let decisive = creators.isEmpty ? meeting.participants : creators
        return decisive.contains(where: identities.matches) ? .owned : .notOwned
    }

    /// The verdict on every meeting, and whether the check could be trusted for the ones Granola did not label.
    /// `identityConfirmed` is true once the account has matched a meeting before: until then, an account that matches none
    /// of the unlabelled meetings is more likely a name mismatch than a workspace of other people's meetings.
    static func resolve(_ meetings: [GranolaMeetingSummary], identities: GranolaOwnerIdentities, identityConfirmed: Bool) -> (verdicts: [GranolaOwnershipVerdict], state: GranolaOwnerFilterState) {
        guard !meetings.isEmpty else { return ([], .applied) }
        let verdicts = meetings.map { verdict(for: $0, identities: identities) }
        let unlabelled = zip(meetings, verdicts).filter { $0.0.capturedByMe == nil }.map(\.1)
        if unlabelled.isEmpty { return (verdicts, .applied) }
        if identities.isEmpty { return (verdicts, .noIdentity) }
        if !identityConfirmed, unlabelled.contains(where: { $0 != .unknown }), !unlabelled.contains(.owned) {
            return (zip(meetings, verdicts).map { $0.0.capturedByMe == nil ? .unknown : $0.1 }, .identityUnmatched)
        }
        return (verdicts, .applied)
    }
}
