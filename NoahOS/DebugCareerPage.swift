#if DEBUG
import AppKit
import SwiftUI

/// Invented roles for Career Discovery's page, so that it can be looked at and driven without a cloud.
enum DebugCareerRoles {
    static let sample: [CareerRole] = [
        CareerRole(id: "1", company: "Linear", title: "Senior / Staff Product Designer", url: "https://example.com/1", location: "North America", eligibility: .eligible, salaryText: "$220,000 - $268,250",
                   firstSeenAt: "2027-01-01T06:41:00Z", priority: .high, fitSummary: "A staff product design role on a B2B product for engineering teams, with ownership of whole areas and close work with engineers.", caveats: "Levels are combined, so the scope may be senior rather than staff."),
        CareerRole(id: "2", company: "Ramp", title: "Principal Product Designer, Design Systems Lead", url: "https://example.com/2", location: "New York, NY (HQ); San Francisco, CA; Remote (US)", eligibility: .eligible, salaryText: "$280K - $385K",
                   firstSeenAt: "2027-01-01T06:41:00Z", priority: .high, fitSummary: "Principal-level, leads a design system on a data-dense finance product, and remote in the US is offered.", caveats: ""),
        CareerRole(id: "3", company: "Wintermeyer Ventures", title: "Founding Designer", url: "https://example.com/3", location: "United States", eligibility: .eligible, salaryText: "150000 - 180000 USD annual",
                   firstSeenAt: "2026-12-31T06:41:00Z", priority: .medium, fitSummary: "The first design hire at an early-stage fintech, shaping the product and visual identity.", caveats: "Hired through a recruiter and the company is not named."),
        CareerRole(id: "4", company: "Acme", title: "Design Manager", url: "https://example.com/4", location: "Worldwide", eligibility: .unclear, firstSeenAt: "2026-12-30T06:41:00Z", priority: .low),
        CareerRole(id: "5", company: "Northwind", title: "Director of Product Design", url: "https://example.com/5", location: "Remote", eligibility: .eligible, firstSeenAt: "2026-12-20T06:41:00Z", priority: .high,
                   fitSummary: "A director role over product design at a SaaS company.", listed: false, seen: true, userState: .saved),
        CareerRole(id: "6", company: "Contoso", title: "UX Designer", url: "https://example.com/6", location: "Remote - US", eligibility: .eligible, firstSeenAt: "2026-12-28T06:41:00Z", priority: .low, seen: true),
        CareerRole(id: "7", company: "Globex", title: "Product Designer", url: "https://example.com/7", location: "Remote - US", eligibility: .eligible, firstSeenAt: "2026-12-27T06:41:00Z", priority: .medium, seen: true, userState: .dismissed),
    ]

    static let status = CareerStatus(
        ok: true, enabled: true, updatedAt: nil, lastRunAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3 * 3600)), watching: 2, roles: 5, sources: [
            CareerSourceStatus(kind: "jobicy", address: "https://jobicy.com", name: "Jobicy", checkedAt: nil, ok: false, error: "The site answered 503.", listings: 0)],
        model: CareerModelStatus(configured: true, name: "gpt-5.4-nano", calls: 12, costUsd: 0.03, limitReached: false), counts: nil)
}

extension CareerModel {
    /// `-devCareerPage` (with `-devWorkspace` on a disposable workspace and `-devFeedPage`): the Feed opens on Career Discovery's page over invented roles, to be looked at (add `-devHold`).
    func prepareDebugPage(store: WorkspaceStore) {
        store.updateState { $0.career.enabled = true }
        UserDefaults.standard.set(Feed.careerTag, forKey: WindowLayout.feedTopic)
        useOfflineRoles(DebugCareerRoles.sample, status: DebugCareerRoles.status)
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
            career.useOfflineRoles(DebugCareerRoles.sample)
            @MainActor func ids() -> [String] { career.roles.map(\.id) }

            s.check("it opens on what is new, the strongest first (\(ids()))", ids() == ["1", "2", "3", "4"] && career.filter == .new)
            s.check("the counts are those of every filter (\(String(describing: career.counts)))", career.counts == CareerCounts(new: 4, open: 5, saved: 1, dismissed: 1))
            career.act(on: career.roles[0], .saved)
            s.check("saving a card takes it out of New (\(ids()))", ids() == ["2", "3", "4"])
            s.check("…and the counts follow (\(String(describing: career.counts)))", career.counts == CareerCounts(new: 3, open: 4, saved: 2, dismissed: 1))
            career.act(on: career.roles[1], .dismissed)
            s.check("dismissing another takes it out too (\(ids()))", ids() == ["2", "4"])
            career.filter = .dismissed
            s.check("it is in Dismissed (\(ids()))", ids() == ["3", "7"])
            career.act(on: career.roles[0], .open)
            s.check("put back, it leaves Dismissed and is open again (\(ids()), \(String(describing: career.counts)))", ids() == ["7"] && career.counts == CareerCounts(new: 2, open: 4, saved: 2, dismissed: 1))
            career.filter = .saved
            s.check("Saved keeps a role that is gone, marked so (\(career.roles.map { "\($0.id):\($0.listed)" }))", career.roles.map { "\($0.id):\($0.listed)" } == ["1:true", "5:false"])
            career.filter = .new
            s.check("New no longer has the one that was acted on, which counts as seen (\(ids()))", ids() == ["2", "4"])
            career.pageLeft()
            s.check("leaving the page marks what was on it seen: no more is new (\(String(describing: career.counts?.new)))", career.counts?.new == 0)
            career.filter = .open
            s.check("…and Open still has the roles (\(ids()))", Set(ids()) == ["2", "3", "4", "6"])
            career.search = "contoso"
            try? await Task.sleep(for: .milliseconds(600))
            s.check("search finds by company (\(ids()))", ids() == ["6"])
            career.search = ""
            s.finish()
        }
    }
}
#endif
