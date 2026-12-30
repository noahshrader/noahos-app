import Foundation

extension PhoneWorkspace {
    /// Brings the workspace's settings and the app's page in the system's Settings app together (`SystemSettings`): what the person changed there is made in the workspace's
    /// settings first, and then the page is made to show them. Only once the settings have been read from the workspace's file (until then what is held is the copy the last scan
    /// kept, which may be older, and is not what the page should be compared with or show), and not for a file that could not be read.
    func reconcileSystemSettings(defaults: UserDefaults = .standard) {
        guard settings.canSave else { return }
        if let change = SystemSettings.pageChange(in: defaults, comparedTo: state) { updateState(change) }
        SystemSettings.mirror(state, to: defaults)
    }
}
