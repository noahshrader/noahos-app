#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devGoals` (with `-devVault` on a disposable vault holding a goals check at the default path, and a development
    /// plan in `Planner`) checks what the Goals view reads: the progress note, and the areas from the plan; that it follows both notes as
    /// they change on disk; and that it says so when the note is gone or cannot be read. Launch with `-rightSidebarVisible YES
    /// -rightSidebarTab goals` (and `-devHold`) to look at the view.
    func runGoalsScenario() {
        Task { @MainActor in
            let s = Scenario()
            let root = vaultURL
            guard let root else { s.check("a vault is open", false); s.finish() }
            let progress = root.appending(path: state.goals.progressNote)
            let plan = root.appending(path: "Planner/2026 Development Plan.md")
            func reread() async { await refreshIndex(); try? await Task.sleep(for: .milliseconds(200)) }

            await reread()
            guard case .ready(let dashboard, let areas) = goalsContent else { s.check("the goals check is read (\(goalsContent))", false); s.finish() }
            s.check("the goals check is read: its week and status", dashboard.periodEnd == "2026-12-13" && dashboard.weekStatus != nil)
            s.check("the areas come from the plan (\(areas.map(\.area)))", areas.map(\.area) == ["Health", "Writing", "Craft", "Money"])

            try? "## Areas of Improvement\n| Area | Placement |\n|---|---|\n| Craft | 1 |\n| Health | 2 |\n".write(to: plan, atomically: true, encoding: .utf8)
            await reread()
            if case .ready(_, let changed) = goalsContent { s.check("a change to the plan changes the areas (\(changed.map(\.area)))", changed.map(\.area) == ["Craft", "Health"]) } else { s.check("still readable", false) }

            let original = (try? String(contentsOf: progress, encoding: .utf8)) ?? ""
            try? original.replacingOccurrences(of: "\"periodEnd\": \"2026-12-13\"", with: "\"periodEnd\": \"2026-12-20\"").write(to: progress, atomically: true, encoding: .utf8)
            await reread()
            if case .ready(let changed, _) = goalsContent { s.check("a new goals check is picked up", changed.periodEnd == "2026-12-20") } else { s.check("still readable", false) }

            try? "{ not json".write(to: progress, atomically: true, encoding: .utf8)
            await reread()
            s.check("a note that cannot be read says so (\(goalsContent))", goalsContent == .unreadable("The note is not valid JSON."))

            try? FileManager.default.removeItem(at: progress)
            await reread()
            s.check("no note, no goals check", goalsContent == .missing)

            try? original.write(to: progress, atomically: true, encoding: .utf8)
            try? "# nothing".write(to: plan, atomically: true, encoding: .utf8)
            await reread()
            if case .ready(_, let stored) = goalsContent { s.check("a plan with no areas falls back to the note's own (\(stored.map(\.area)))", stored.map(\.area) == ["Health", "Writing", "Craft"]) } else { s.check("readable again", false) }

            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(40)) }
            s.finish()
        }
    }
}
#endif
