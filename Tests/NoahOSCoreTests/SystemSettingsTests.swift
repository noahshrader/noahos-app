import Foundation
import Testing
@testable import NoahOSCore

@Suite struct SystemSettingsTests {
    /// A page of its own, so that the tests do not share the app's.
    private func defaults() -> UserDefaults {
        let name = "SystemSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private var state: WorkspaceState {
        var state = WorkspaceState()
        state.defaultSort = .title
        state.inbox.folder = "Sort Later"
        state.dailyNote.enabled = true
        state.timeline.birthday = "1990-02-03"
        return state
    }

    @Test func theSettingsAreWhatTheWorkspaceHas() {
        let settings = SystemSettings(state)
        #expect(settings.sortField == .title && settings.sortDirection == .ascending && settings.inboxFolder == "Sort Later" && settings.plannerEnabled)
        #expect(settings.birthday == "1990-02-03" && settings.endingAge == 80 && settings.template == "Resources/Templates/Day Template.md")
        #expect(SystemSettings(values: settings.values, fallback: SystemSettings(WorkspaceState())) == settings)      // what the page holds reads back as it was
    }

    @Test func linkChipsAreOffUntilTurnedOnAndAreTheWorkspacesOnEveryDevice() throws {
        #expect(WorkspaceState().linkChips == false && SystemSettings(WorkspaceState()).linkChips == false)
        var on = WorkspaceState(); on.linkChips = true
        #expect(SystemSettings(on).linkChips && SystemSettings(values: ["linkChips": true], fallback: SystemSettings(WorkspaceState())).linkChips)
        #expect(SystemSettings(values: ["linkChips": true], fallback: SystemSettings(WorkspaceState())).applied(to: WorkspaceState(), changedFrom: SystemSettings(WorkspaceState())).linkChips)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(on)).linkChips)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"linkChips":"yes"}"#.utf8)).linkChips == false)
        let merged = WorkspaceState.merged(base: WorkspaceState(), local: on, remote: { var s = WorkspaceState(); s.pins = ["a.md"]; return s }())
        #expect(merged.linkChips && merged.pins == ["a.md"])
    }

    @Test func theThemeIsTheWorkspacesAndAThemeThatIsUnknownIsIgnored() throws {
        var themed = state
        themed.theme = .noahShrader
        #expect(SystemSettings(themed).theme == .noahShrader && SystemSettings(themed).values["theme"] as? String == "noahshrader")
        #expect(SystemSettings(values: ["theme": "nonsense"], fallback: SystemSettings(themed)).theme == .noahShrader)
        var changed = state
        changed = SystemSettings(values: ["theme": "noahshrader"], fallback: SystemSettings(state)).applied(to: changed, changedFrom: SystemSettings(state))
        #expect(changed.theme == .noahShrader)
        // the workspace's file carries it, and a file from a version that does not know the theme, or an app that knows one this does not, keeps the default
        let decoded = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(themed))
        #expect(decoded.theme == .noahShrader)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"theme":"midnight"}"#.utf8)).theme == .standard)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data("{}".utf8)).theme == .standard)
    }

    @Test func whatIsTypedThatIsNoUseIsIgnored() {
        let base = SystemSettings(state)
        let typed: [String: Any] = ["timelineBirthday": "2026-02-30", "timelineEndingAge": "200", "defaultSortField": "size", "inboxFolder": " ../Notes//Inbox/ ", "plannerTemplate": "  "]
        let settings = SystemSettings(values: typed, fallback: base)
        #expect(settings.birthday == base.birthday && settings.endingAge == base.endingAge && settings.sortField == base.sortField)
        #expect(settings.inboxFolder == "Notes/Inbox")      // a folder is cleaned, and cannot lead out of the workspace
        #expect(settings.template == "")                    // blank is no template
        #expect(SystemSettings(values: ["timelineBirthday": "", "timelineEndingAge": " 90 "], fallback: base).birthday == "")
        #expect(SystemSettings(values: ["timelineEndingAge": "90"], fallback: base).endingAge == 90)
    }

    @Test func onlyWhatThePersonChangedIsTaken() {
        let base = SystemSettings(state)
        var page = base
        page.sortDirection = .descending
        page.inboxEnabled = false
        var meanwhile = state            // another device changed these while the person did, and the sort field is one they changed too
        meanwhile.defaultSort = .created
        meanwhile.inbox.folder = "Elsewhere"
        let applied = page.applied(to: meanwhile, changedFrom: base)
        #expect(applied.defaultSort == .created && applied.inbox.enabled == false && applied.inbox.folder == "Elsewhere")      // `created` keeps what the other device said of the field, with the person's order
        var cleared = base
        cleared.template = ""
        cleared.birthday = ""
        let without = cleared.applied(to: state, changedFrom: base)
        #expect(without.dailyNote.template == nil && without.timeline.birthday == nil)
        #expect(base.applied(to: state, changedFrom: base) == state)      // no change, nothing touched
    }

    @Test func aChangeOnThePageIsFoundOnceTheWorkspaceIsMirroredThere() {
        let page = defaults()
        #expect(SystemSettings.pageChange(in: page, comparedTo: state) == nil)      // nothing was mirrored yet: nothing to tell a change from
        SystemSettings.mirror(state, to: page)
        #expect(page.string(forKey: "defaultSortField") == "title" && page.bool(forKey: "plannerEnabled") && page.string(forKey: "timelineEndingAge") == "80")
        #expect(SystemSettings.pageChange(in: page, comparedTo: state) == nil)
        page.set(false, forKey: "plannerEnabled")
        page.set("1991-05-06", forKey: "timelineBirthday")
        page.set("nonsense", forKey: "defaultSortDirection")
        var changed = state
        SystemSettings.pageChange(in: page, comparedTo: state)?(&changed)
        #expect(changed.dailyNote.enabled == false && changed.timeline.birthday == "1991-05-06" && changed.defaultSort == .title)
        SystemSettings.mirror(changed, to: page)
        #expect(page.string(forKey: "defaultSortDirection") == "ascending")      // what was no use is put back
        #expect(SystemSettings.pageChange(in: page, comparedTo: changed) == nil)
    }

    @Test func careerDiscoveryIsTurnedOnFromThePageAndTheWorkspaceKeepsTheChoices() {
        var base = WorkspaceState()
        let defaults = defaults()
        SystemSettings.mirror(base, to: defaults)
        defaults.set(true, forKey: "careerEnabled")
        defaults.set("anyRemote", forKey: "careerRegion")
        defaults.set("  Staff design roles  ", forKey: "careerLookingFor")
        let change = SystemSettings.pageChange(in: defaults, comparedTo: base)
        change?(&base)
        #expect(base.career.enabled && base.career.region == .anyRemote && base.career.lookingFor == "Staff design roles")
        // an empty text, or a place that is not one, is no use: what the workspace has is kept
        defaults.set("", forKey: "careerLookingFor")
        defaults.set("mars", forKey: "careerRegion")
        #expect(SystemSettings(values: Dictionary(uniqueKeysWithValues: SystemSettings.Key.allCases.compactMap { key in defaults.object(forKey: key.rawValue).map { (key.rawValue, $0) } }), fallback: SystemSettings(base)) == SystemSettings(base))
    }

    /// `Root.plist` is what the Settings app shows: its keys are the settings' keys, and its choices the ones read back.
    @Test func theSettingsPageHasTheSettingsKeysAndChoices() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("NoahOSiOS/Settings.bundle/Root.plist")
        let plist = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let specifiers = try #require(plist["PreferenceSpecifiers"] as? [[String: Any]])
        let keys = specifiers.compactMap { $0["Key"] as? String }
        #expect(Set(SystemSettings.Key.allCases.map(\.rawValue)).isSubset(of: keys) && keys.count == Set(keys).count)
        func values(_ key: SystemSettings.Key) -> [String] { specifiers.first { $0["Key"] as? String == key.rawValue }?["Values"] as? [String] ?? [] }
        #expect(values(.theme) == Theme.allCases.map(\.rawValue))
        #expect(values(.accent) == AccentChoice.allCases.map(\.rawValue))
        #expect(specifiers.first { $0["Key"] as? String == "linkChips" }?["Type"] as? String == "PSToggleSwitchSpecifier")
        #expect(values(.sortField) == NoteSortField.allCases.map(\.systemValue))
        #expect(values(.sortDirection) == NoteSortDirection.allCases.map(\.systemValue))
        // what the page shows before the workspace has been mirrored there is what a workspace with no settings has
        let fresh = SystemSettings(WorkspaceState()).values
        for key in SystemSettings.Key.allCases {
            let shown = specifiers.first { $0["Key"] as? String == key.rawValue }?["DefaultValue"]
            #expect((shown as? NSObject)?.isEqual(fresh[key.rawValue]) == true, "\(key.rawValue)")
        }
    }
}
