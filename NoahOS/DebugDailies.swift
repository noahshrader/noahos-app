#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devDailies` (with `-devVault` on a disposable vault holding `Unsorted/u.md`, `Planner/2025/p.md`,
    /// `Planner/2024/p.md`, `2026/2026-12-16.md` and `Resources/Templates/Day Template.md`; add `-devHold` to look at the Settings window) runs
    /// Dailies on the real store and files: today's note made from the template and pinned, the day before's unpinned, the new year moving
    /// the old one into the planner folder and taking its place in the sidebar, and what turning it off, and running it twice, does.
    func runDailiesScenario() {
        Task { @MainActor in
            let s = Scenario()
            let check = s.check
            guard let root = vaultURL, await s.wait(15, { index.notes.count >= 5 }) else { check("vault indexed", false); s.finish() }
            func file(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            var calendar = Calendar.current
            calendar.timeZone = .current
            func day(_ year: Int, _ month: Int, _ date: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: date, hour: 12))! }
            let dailies = DailiesModel(store: self)

            updateState {
                $0.pins = ["2026/2026-12-16.md", "Unsorted/u.md"]
                $0.folderOrder = ["": ["Unsorted", "2026", "Planner", "Resources"]]
                $0.dailyNote = DailyNoteSettings(folder: "{yyyy}", template: "Resources/Templates/Day Template.md", enabled: false, pinnedDay: "2026-12-16")
            }
            await dailies.roll(on: day(2026, 12, 17))
            check("nothing happens while it is off", !exists("2026/2026-12-17.md") && state.pins.first == "2026/2026-12-16.md")

            dailies.setEnabled(true)
            check("turning it on makes today's note from the template", await s.wait(10) { file("2026/2026-12-17.md") == file("Resources/Templates/Day Template.md") && file("2026/2026-12-17.md") != nil })
            check("…pins it at the top and unpins the day before's", await s.wait(10) { state.pins == ["2026/2026-12-17.md", "Unsorted/u.md"] })
            check("…and leaves the folders where they were", folderTree.map(\.name) == ["Unsorted", "2026", "Planner", "Resources"])

            await dailies.roll(on: day(2026, 12, 17))
            updateState { $0.pins.removeAll { $0 == "2026/2026-12-17.md" } }
            await dailies.roll(on: day(2026, 12, 17))
            check("running again the same day changes nothing, and a note unpinned by hand stays so", state.pins == ["Unsorted/u.md"] && (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("2026").path))?.count == 2)

            updateState { $0.pins.insert("2026/2026-12-17.md", at: 0) }
            await dailies.roll(on: day(2027, 1, 1))
            check("a new year moves the old year's folder into the planner folder", exists("Planner/2026/2026-12-17.md") && !exists("2026"))
            check("…makes the new year's note from the template", file("2027/2027-01-01.md") == file("Resources/Templates/Day Template.md"))
            check("…which is where the old year was in the sidebar", folderTree.map(\.name) == ["Unsorted", "2027", "Planner", "Resources"])
            check("…and pins it, unpinning the last day's note in its new place", state.pins == ["2027/2027-01-01.md", "Unsorted/u.md"])
            check("…the planner's own years stay", exists("Planner/2025/p.md") && exists("Planner/2024/p.md"))

            dailies.setEnabled(false)
            await dailies.roll(on: day(2027, 1, 2))
            check("off again, the next day makes nothing", !exists("2027/2027-01-02.md") && state.pins.first == "2027/2027-01-01.md")
            flushState()
            check("the settings are in the state file", (file(".noahos/state.json") ?? "").contains("\"pinnedDay\" : \"2027-01-01\""))
            if CommandLine.arguments.contains("-devHold") {      // to look at the Settings window, opened through the app menu's item as ⌘, would
                dailies.setEnabled(true)
                NSApp.activate(ignoringOtherApps: true)
                let appMenu = NSApp.mainMenu?.items.first?.submenu
                if let item = appMenu?.items.first(where: { $0.title.hasPrefix("Settings") }), let appMenu { appMenu.performActionForItem(at: appMenu.index(of: item)) }
                try? await Task.sleep(for: .seconds(60))
            }
            s.finish()
        }
    }
}
#endif
