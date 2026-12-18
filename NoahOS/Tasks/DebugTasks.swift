#if DEBUG
import Foundation

extension TasksModel {
    /// Debug builds only. `-devTasks` runs the Tasks model against in-memory reminders (the same seed `-devReminders` shows)
    /// through what the view does to it: syncing, the move of late reminders to today, completing, renaming, moving, deleting,
    /// adding, a change the store refuses, a change made behind its back, and the three states of access. It prints PASS/FAIL
    /// lines to stderr and exits.
    static func makeScenarioModel() -> TasksModel {
        let fake = FakeReminders()
        let model = TasksModel(backend: fake)
        Task { @MainActor in await model.runScenario(fake) }
        return model
    }

    private func runScenario(_ fake: FakeReminders) async {
        let s = Scenario()
        let check = s.check
        func titles(_ id: String) -> [String] { sections.first { $0.id == id }?.reminders.map(\.title) ?? ["<no section>"] }
        func shown(_ id: String) -> Reminder? { sections.flatMap(\.reminders).first { $0.id == id } }
        func stored(_ id: String) -> Reminder? { fake.items.first { $0.id == id } }
        let today = CalendarDay(Date()), todayID = "today-\(today.key)"

        await start()
        check("syncs the seeded reminders", await s.wait(5) { !sections.isEmpty && !isSyncing && !savingIDs.contains("1") })
        check("a late reminder that does not repeat moved to today in the store", stored("1")?.day == today)
        check("…and shows under Today", titles(todayID).contains("Renew passport"))
        check("a late repeating reminder stays in Past Due", titles("past-due") == ["Water the plants"] && stored("2")?.day == today.adding(days: -3))
        check("Today is ordered by time, then priority, then title, done last", titles(todayID) == ["Review Q1 roadmap", "Call Mom", "Renew passport", "Send invoice to Acme", "Buy groceries"])
        check("a year of months is laid out, empty or not", sections.filter { $0.kind == .month }.count == ReminderSchedule.monthCount)
        check("what is due past the last month shows under Later", titles("later") == ["Passport expires"])

        toggle("4")
        check("completing shows at once", shown("4")?.isCompleted == true)
        check("…and is stored", await s.wait(3) { stored("4")?.isCompleted == true && !savingIDs.contains("4") })
        check("…with the done reminder moved to the end", titles(todayID).suffix(2).contains("Send invoice to Acme"))
        toggle("4")
        check("completing again undoes it", await s.wait(3) { stored("4")?.isCompleted == false && shown("4")?.isCompleted == false })

        rename("4", to: "  Send the invoice  ")
        check("renaming trims and stores", await s.wait(3) { stored("4")?.title == "Send the invoice" })
        rename("4", to: "   ")
        try? await Task.sleep(for: .milliseconds(200))
        check("an empty title is ignored", stored("4")?.title == "Send the invoice")

        move("3", to: today.adding(days: 1))
        check("dragging to another day moves it and keeps its time", await s.wait(3) { stored("3")?.due == ReminderDue(day: today.adding(days: 1), time: TimeOfDay(hour: 9, minute: 30)) })
        check("…and it shows under that day", titles("tomorrow-\(today.adding(days: 1).key)").contains("Review Q1 roadmap"))

        drop("6", in: todayID, before: "5")   // a done one dropped above open ones
        drop("5", in: todayID, before: "1")
        check("dropping on a reminder puts the dragged one before it", titles(todayID).prefix(2) == ["Call Mom", "Renew passport"] && titles(todayID).last == "Buy groceries")
        drop("5", in: todayID)
        check("dropping on the section puts it last among the open ones", titles(todayID).dropLast().last == "Call Mom")
        drop("5", in: todayID, before: "1")
        drop("1", in: "past-due", before: "2")
        check("nothing is dropped into Past Due from another day", shown("1") != nil && titles("past-due") == ["Water the plants"])
        drop("9", in: todayID, before: "1")
        check("dropping from another day moves it there, at that place", await s.wait(3) { stored("9")?.day == today && titles(todayID).firstIndex(of: "Book flights").map { titles(todayID)[$0 + 1] } == "Renew passport" })

        delete("7")
        check("deleting removes it at once", shown("7") == nil)
        check("…and in the store", await s.wait(3) { stored("7") == nil })

        beginDraft(in: sections.first { $0.id == todayID }!)
        check("a new reminder opens a draft in that section", draft?.sectionID == todayID && draft?.day == today)
        commitDraft(title: "  Pay rent ")
        check("committing shows it at once and clears the draft", draft == nil && sections.flatMap(\.reminders).contains { $0.title == "Pay rent" })
        check("it is created due that day in the default list", await s.wait(3) { fake.items.contains { $0.title == "Pay rent" && $0.day == today && $0.list?.name == "Personal" } && !savingIDs.contains { $0.hasPrefix("new-") } })
        check("only one was created", fake.items.filter { $0.title == "Pay rent" }.count == 1 && sections.flatMap(\.reminders).filter { $0.title == "Pay rent" }.count == 1)
        beginDraft(in: sections.first { $0.id == todayID }!)
        commitDraft(title: "   ")
        check("an empty draft is dropped", draft == nil && fake.items.filter { $0.title.isEmpty }.isEmpty)

        fake.failNext = true
        toggle("5")
        check("a refused change is taken back", await s.wait(3) { shown("5")?.isCompleted == false && !savingIDs.contains("5") })
        check("…and says so", message != nil)
        message = nil

        fake.failNext = true
        delete("9")
        check("a refused delete puts the reminder back", await s.wait(3) { shown("9") != nil && !savingIDs.contains("9") } && message != nil)

        fake.changeExternally("5") { $0.title = "Call Dad" }
        check("a change made elsewhere shows after the store reports it", await s.wait(5) { shown("5")?.title == "Call Dad" })

        let denied = TasksModel(backend: FakeReminders(access: .denied))
        await denied.start()
        check("without access there is nothing to show", denied.access == .denied && denied.sections.flatMap(\.reminders).isEmpty)
        let asking = TasksModel(backend: FakeReminders(access: .notDetermined))
        await asking.start()
        check("the first start asks for access, and shows what it is given", asking.access == .granted && !asking.sections.flatMap(\.reminders).isEmpty)

        s.finish()
    }
}
#endif
