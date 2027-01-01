import Foundation

extension PhoneWorkspace {
    /// Brings the workspace's settings and the app's page in the system's Settings app together (`SystemSettings`): what the person changed there is made in the workspace's
    /// settings first, and then the page is made to show them. Only once the settings have been read from the workspace's file (until then what is held is the copy the last scan
    /// kept, which may be older, and is not what the page should be compared with or show), and not for a file that could not be read.
    /// Returns Career Discovery's settings when the person changed them on the page, for the cloud to be told (`CareerFeed.tell`): only a change made here is told from here, never what
    /// another device's file brought, which may be older than what that device has told the cloud.
    @discardableResult
    func reconcileSystemSettings(defaults: UserDefaults = .standard) -> CareerSettings? {
        guard settings.canSave else { return nil }
        let before = state.career
        if let change = SystemSettings.pageChange(in: defaults, comparedTo: state) { updateState(change) }
        SystemSettings.mirror(state, to: defaults)
        return state.career == before ? nil : state.career
    }
}
