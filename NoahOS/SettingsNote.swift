import SwiftUI

/// What a note in a settings pane looks like, written once: a line under a setting that explains it (secondary), says it needs something (warning) or says what went wrong (problem).
enum SettingsNoteKind {
    case secondary, warning, problem

    /// How a sync's outcome is said: a success is just told, a warning needs a look, an error went wrong.
    init(_ status: GranolaSyncStatus) {
        switch status {
        case .success: self = .secondary
        case .warning: self = .warning
        case .error: self = .problem
        }
    }

    fileprivate var style: Color {
        switch self {
        case .secondary: .secondary
        case .warning: .orange
        case .problem: .red
        }
    }
}

extension View {
    func settingsNote(_ kind: SettingsNoteKind = .secondary) -> some View { font(.callout).foregroundStyle(kind.style) }
}
