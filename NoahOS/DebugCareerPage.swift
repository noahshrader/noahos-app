#if DEBUG
import AppKit
import SwiftUI

extension CareerModel {
    /// `-devCareerPage` (with `-devWorkspace` on a disposable workspace and `-devFeedPage`): the Feed opens on Career Discovery's page over invented roles, to be looked at (add `-devHold`).
    func prepareDebugPage(store: WorkspaceStore) {
        store.updateState { $0.career.enabled = true }
        UserDefaults.standard.set(Feed.careerTag, forKey: WindowLayout.feedTopic)
        feed.useOfflineRoles(DebugCareerRoles.sample, status: DebugCareerRoles.status)
    }

    /// `-devCareerCards` (no workspace needed): draws the cards of invented roles to `careercards-light.png` and `careercards-dark.png` in the temporary directory, since the window cannot be looked at
    /// while another is in front.
    @MainActor static func renderCards() {
        Task { @MainActor in
            for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let page = VStack(alignment: .leading, spacing: SectionCard.cardGap) {
                    ForEach(DebugCareerRoles.sample.prefix(5)) { CareerRoleCard(role: $0) { _ in } }
                }
                .frame(width: 640).padding(24)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: page)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("careercards-\(name).png"))
                }
            }
            print("SCENARIO DONE cards written to \(FileManager.default.temporaryDirectory.path)")
            NSApp.terminate(nil)
        }
    }

    /// `-devCareerRoles` (with `-devWorkspace` on a disposable workspace): the model's handling of the roles, over invented ones: the filters and their counts, Save and Dismiss taking a card out of the
    /// list it no longer belongs to, a role put back, the roles on the page marked seen when it is left, and the search.
    static func runRolesScenario(store: WorkspaceStore) {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { store.index.notes.count >= 2 && !store.isIndexing }) else { s.check("the workspace was read", false); s.finish() }
            store.updateState { $0.career = CareerSettings() }
            store.updateState { $0.career.enabled = true }
            let career = CareerModel(store: store, cloud: CloudModel.makeDebug(store: store, server: DebugCloudServer()))
            career.feed.useOfflineRoles(DebugCareerRoles.sample)
            @MainActor func ids() -> [String] { career.feed.roles.map(\.id) }

            s.check("it opens on what is new, the strongest first (\(ids()))", ids() == ["1", "2", "3", "4"] && career.feed.filter == .new)
            s.check("the counts are those of every filter (\(String(describing: career.feed.counts)))", career.feed.counts == CareerCounts(new: 4, open: 5, saved: 1, dismissed: 1))
            career.feed.act(on: career.feed.roles[0], .saved)
            s.check("saving a card takes it out of New (\(ids()))", ids() == ["2", "3", "4"])
            s.check("…and the counts follow (\(String(describing: career.feed.counts)))", career.feed.counts == CareerCounts(new: 3, open: 4, saved: 2, dismissed: 1))
            career.feed.act(on: career.feed.roles[1], .dismissed)
            s.check("dismissing another takes it out too (\(ids()))", ids() == ["2", "4"])
            career.feed.filter = .dismissed
            s.check("it is in Dismissed (\(ids()))", ids() == ["3", "7"])
            career.feed.act(on: career.feed.roles[0], .open)
            s.check("put back, it leaves Dismissed and is open again (\(ids()), \(String(describing: career.feed.counts)))", ids() == ["7"] && career.feed.counts == CareerCounts(new: 2, open: 4, saved: 2, dismissed: 1))
            career.feed.filter = .saved
            s.check("Saved keeps a role that is gone, marked so (\(career.feed.roles.map { "\($0.id):\($0.listed)" }))", career.feed.roles.map { "\($0.id):\($0.listed)" } == ["1:true", "5:false"])
            career.feed.filter = .new
            s.check("New no longer has the one that was acted on, which counts as seen (\(ids()))", ids() == ["2", "4"])
            career.feed.pageLeft()
            s.check("leaving the page marks what was on it seen: no more is new (\(String(describing: career.feed.counts?.new)))", career.feed.counts?.new == 0)
            career.feed.filter = .open
            s.check("…and Open still has the roles (\(ids()))", Set(ids()) == ["2", "3", "4", "6"])
            career.feed.search = "contoso"
            try? await Task.sleep(for: .milliseconds(600))
            s.check("search finds by company (\(ids()))", ids() == ["6"])
            career.feed.search = ""
            s.finish()
        }
    }
}
#endif
