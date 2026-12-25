import Foundation

/// What the Reminders tab says before it may read the reminders, one wording for the Mac's sidebar and the phone's screen: the same title and the same promise, and the one step that differs
/// because the settings are somewhere else on each.
enum RemindersAccessCopy {
    static func title(denied: Bool) -> String { denied ? "Reminders Is Turned Off" : "Show Your Reminders Here" }

    static func message(denied: Bool) -> String {
        #if os(macOS)
        denied ? "Allow access in System Settings > Privacy & Security > Reminders."
               : "NoahOS reads and changes your reminders in the Reminders app. Nothing leaves your Mac except through iCloud."
        #else
        denied ? "Allow NoahOS to use Reminders in Settings."
               : "NoahOS reads and changes your reminders in the Reminders app. Nothing leaves your devices except through iCloud."
        #endif
    }

    #if os(macOS)
    static let openSettingsTitle = "Open Privacy Settings"
    #else
    static let openSettingsTitle = "Open Settings"
    #endif
    static let allowTitle = "Allow Access"
}
