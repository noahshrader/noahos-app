#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devDailies` (with `-devWorkspace` on a disposable workspace holding `Unsorted/u.md`, `Planner/2025/p.md`,
    /// `Planner/2024/p.md`, `2026/2026-12-16.md` (a year folder left at the top by an older version) and `Resources/Templates/Day Template.md`;
    /// add `-devHold` to look at the Settings window) runs Dailies on the real store and files: the stray year folder gathered into the planner,
    /// today's note made from the template in the planner's year folder and pinned, the day before's unpinned, the year's folder shown apart
    /// from the planner's, the new year taking its place, a stray folder of a year the planner has merged in, a day years ahead given its note (the planner's
    /// days) and a renamed day's note kept as the day's, and what turning it off, and running it twice, does.
    func runDailiesScenario() {
        Task { @MainActor in
            let s = Scenario()
            let check = s.check
            guard let root = workspaceURL, await s.wait(15, { index.notes.count >= 5 }) else { check("workspace indexed", false); s.finish() }
            func file(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            var calendar = Calendar.current
            calendar.timeZone = .current
            func day(_ year: Int, _ month: Int, _ date: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: date, hour: 12))! }
            // The days are today and the new year after it: the app's own Dailies rolls for the real day whenever it comes to the front, and the days
            // of the scenario must not be ones that it can undo.
            let today = Date(), year = calendar.component(.year, from: today), nextYear = year + 1
            let todayName = DailyNote.name(for: today), newYearDay = day(nextYear, 1, 1), newYearName = DailyNote.name(for: newYearDay)
            @MainActor func shown() -> [String] {      // the planner folder shown above the folders (none while dailies are off), and the years in it
                let planner = folderTree.separatingFolder(state.plannerFolder).folder
                return [planner?.id ?? "-"] + (planner?.children?.map(\.id) ?? [])
            }
            let dailies = DailiesModel(store: self)

            updateState {
                $0.pins = ["2026/2026-12-16.md", "Unsorted/u.md"]
                $0.folderOrder = ["": ["Unsorted", "2026", "Planner", "Resources"]]
                $0.dailyNote = DailyNoteSettings(template: "Resources/Templates/Day Template.md", enabled: false, pinnedDay: "2026-12-16")
            }
            await dailies.roll(on: today)
            check("nothing happens while it is off", !exists("Planner/\(year)/\(todayName).md") && exists("2026/2026-12-16.md") && state.pins.first == "2026/2026-12-16.md")
            check("…and no planner folder above the folders", shown().first == "-")

            _ = await s.wait(10) { NSApp.isActive }          // the app's own Dailies rolls as it comes to the front: not while this one runs
            try? await Task.sleep(for: .seconds(1))
            updateState { $0.dailyNote.enabled = true }       // as turning it on does, but with the roll for the scenario's own model
            await dailies.roll(on: today)
            let thisYear = "Planner/\(year)"
            check("turning it on gathers the year folder at the top into the planner", await s.wait(10) { exists("Planner/2026/2026-12-16.md") && !exists("2026") })
            check("…makes today's note from the template in the year's folder", await s.wait(10) { file("\(thisYear)/\(todayName).md") == file("Resources/Templates/Day Template.md") && file("\(thisYear)/\(todayName).md") != nil })
            check("…pins it at the top and unpins the day before's", await s.wait(10) { state.pins == ["\(thisYear)/\(todayName).md", "Unsorted/u.md"] })
            check("…shows the planner folder above the folders, with the year's folder in it and the other years", await s.wait(5) { shown().first == "Planner" && shown().contains(thisYear) && shown().contains("Planner/2025") })

            let plan = "Planner/\(Planner.developmentPlanName).md"
            check("…keeps an empty development plan in the planner folder", await s.wait(10) { file(plan) == "" })
            try? "my notes".write(to: root.appendingPathComponent(plan), atomically: true, encoding: .utf8)
            await dailies.roll(on: today)
            check("…and leaves one that is there as it is", file(plan) == "my notes")
            check("The Scratchpad was made empty at the top of the workspace when the workspace was opened, whether or not dailies were on", file("Scratchpad.md") == "")
            try? "kept here".write(to: root.appendingPathComponent("Scratchpad.md"), atomically: true, encoding: .utf8)
            await refreshIndex()
            await ensureScratchpad()
            check("…and one that is there is left as it is", file("Scratchpad.md") == "kept here")
            updateState { $0.pins.removeAll { $0 == "\(thisYear)/\(todayName).md" } }
            await dailies.roll(on: today)
            check("running again the same day changes nothing, and a note unpinned by hand stays so", state.pins == ["Unsorted/u.md"] && exists("\(thisYear)/\(todayName).md"))

            updateState { $0.pins.insert("\(thisYear)/\(todayName).md", at: 0) }
            await dailies.roll(on: newYearDay)
            check("a new year makes its note in a folder of its own in the planner", file("Planner/\(nextYear)/\(newYearName).md") == file("Resources/Templates/Day Template.md"))
            check("…leaves the old year where it is", exists("\(thisYear)/\(todayName).md") && !exists("\(year)") && !exists("\(nextYear)"))
            check("…which the planner folder above the folders lists with the new year's", await s.wait(5) { shown().first == "Planner" && shown().contains("Planner/\(nextYear)") && shown().contains(thisYear) })
            check("…and pins the new note, unpinning the last day's", state.pins == ["Planner/\(nextYear)/\(newYearName).md", "Unsorted/u.md"])

            try? FileManager.default.createDirectory(at: root.appendingPathComponent("2025"), withIntermediateDirectories: true)
            try? "old".write(to: root.appendingPathComponent("2025/old.md"), atomically: true, encoding: .utf8)
            try? "clash".write(to: root.appendingPathComponent("2025/p.md"), atomically: true, encoding: .utf8)
            await refreshIndex()
            await dailies.roll(on: newYearDay)
            check("a stray folder of a year the planner has is merged in, nothing replaced", exists("Planner/2025/old.md") && file("Planner/2025/p.md") != "clash" && file("2025/p.md") == "clash" && !exists("2025/old.md"))

            let later = day(year + 2, 3, 4), laterName = DailyNote.name(for: later), laterPath = "Planner/\(year + 2)/\(laterName).md"
            let made = await ensureDailyNote(for: later)      // what the planner's days do for a day chosen that has no note
            check("a day years ahead gets its note from the template, in a year's folder made for it", made?.path == laterPath && made?.isNew == true && file(laterPath) == file("Resources/Templates/Day Template.md"))
            check("…and asked again, it is that note, not another", await ensureDailyNote(for: later).map { $0 == (laterPath, false) } == true)
            let renamed = "Planner/\(year + 2)/\(laterName) 🚢.md"
            try? FileManager.default.moveItem(at: root.appendingPathComponent(laterPath), to: root.appendingPathComponent(renamed))
            await refreshIndex()
            check("a day's note the person renamed is still the day's: no other is made for it", await ensureDailyNote(for: later).map { $0 == (renamed, false) } == true && !exists(laterPath))

            updateState { $0.dailyNote.enabled = false }
            await dailies.roll(on: day(nextYear, 1, 2))
            check("off again, the next day makes nothing", !exists("Planner/\(nextYear)/\(DailyNote.name(for: day(nextYear, 1, 2))).md") && state.pins.first == "Planner/\(nextYear)/\(newYearName).md")
            settings.flush()
            check("the settings are in the state file", (file(".noahos/state.json") ?? "").contains("\"pinnedDay\" : \"\(newYearName)\""))
            if CommandLine.arguments.contains("-devHold") {      // to look at the Settings window, opened through the app menu's item as ⌘, would
                updateState { $0.dailyNote.enabled = true }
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
