#if DEBUG
import AppKit

extension TasksModel {
    /// Debug builds only. `-devTasks` runs the Tasks model against in-memory reminders (the same seed `-devReminders` shows)
    /// through what the view does to it: syncing, the move of late reminders to today, completing, renaming, moving, deleting,
    /// adding, the goals check's suggestions (shown unless like a reminder, added to a day, dropped, dismissed), a change the store refuses, a change made behind its back, and the three states of access. It prints PASS/FAIL
    /// lines to stderr and exits.
    static func makeScenarioModel() -> TasksModel {
        let fake = FakeReminders()
        let model = TasksModel(backend: fake)
        Task { @MainActor in await model.runScenario(fake) }
        return model
    }

    /// Debug builds only. `-devTaskClicks` (with `-devWorkspace` on a disposable workspace, `-rightSidebarVisible YES -rightSidebarTab tasks`
    /// and the app activated) opens a new reminder in the real window and clicks with made events: inside its text (it stays open),
    /// then on the sidebar's empty room (it is kept, with what was typed), and, for one with nothing typed, on the sidebar's
    /// background (it is dropped). It prints PASS/FAIL lines to stderr and exits.
    static func makeClickScenarioModel() -> TasksModel {
        let model = TasksModel(backend: FakeReminders())
        Task { @MainActor in await model.runClickAwayScenario() }
        return model
    }

    private func runClickAwayScenario() async {
        let s = Scenario()
        let check = s.check
        await start()
        NSApp.activate()
        guard await s.wait(20, { !sections.isEmpty && NSApp.windows.contains { $0.isVisible && $0.canBecomeKey } }), let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else {
            check("the window is up", false); s.finish()
        }
        window.makeKeyAndOrderFront(nil)
        check("the window is key", await s.wait(5) { window.isKeyWindow })
        let today = sections.first { $0.kind == .today }!
        var field: NSTextView? { window.firstResponder as? NSTextView }
        func frame(of view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
        /// A click as the window receives it: the release is queued first, since a click on a text field waits for it.
        func click(at point: NSPoint) {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            NSApp.sendEvent(event(.leftMouseDown))
        }
        func openDraft() async -> Bool {
            beginDraft(in: today)
            return await s.wait(5) { field?.isFieldEditor == true }
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

        check("a new reminder takes the keyboard", await openDraft())
        guard let typed = field else { s.finish() }
        typed.insertText("Pay rent", replacementRange: typed.selectedRange())
        let box = frame(of: typed)
        click(at: NSPoint(x: box.midX, y: box.midY))
        await settle()
        check("a click in its text leaves it open", draft != nil && field === typed)

        click(at: NSPoint(x: box.minX - 2, y: box.midY))   // beside the checkbox's room: the sidebar's own space, under no control
        await settle()
        check("a click on the sidebar's empty space ends it", draft == nil && field == nil)
        check("…keeping what was typed", sections.flatMap(\.reminders).contains { $0.title == "Pay rent" })

        check("another one opens", await openDraft())
        guard let second = field else { s.finish() }
        let secondBox = frame(of: second)
        click(at: NSPoint(x: secondBox.midX, y: secondBox.maxY + 1))
        await settle()
        check("with nothing typed, a click outside drops it", draft == nil && field == nil)
        check("…and makes no reminder", !sections.flatMap(\.reminders).contains { $0.title.isEmpty })
        s.finish()
    }

    private func runScenario(_ fake: FakeReminders) async {
        let s = Scenario()
        let check = s.check
        func titles(_ id: String) -> [String] { sections.first { $0.id == id }?.reminders.map(\.title) ?? ["<no section>"] }
        func shown(_ id: String) -> Reminder? { sections.flatMap(\.reminders).first { $0.id == id } }
        var shownTitles: [String] { sections.flatMap(\.reminders).map(\.title) }
        func stored(_ id: String) -> Reminder? { fake.items.first { $0.id == id } }
        let today = CalendarDay(Date()), todayID = "today-\(today.key)"

        await start()
        check("syncs the seeded reminders", await s.wait(5) { !sections.isEmpty && !isSyncing && !savingIDs.contains("1") })
        check("a late reminder that does not repeat moved to today in the store", stored("1")?.day == today)
        check("…and shows under Today", titles(todayID).contains("Renew passport"))
        check("a late repeating reminder stays in Past Due", titles("past-due") == ["Water the plants"] && stored("2")?.day == today.adding(days: -3))
        check("the badge counts what is open under Today", remainingToday == 4)
        check("Today is ordered by time, then priority, then title, done last", titles(todayID) == ["Review Q1 roadmap", "Call Mom", "Renew passport", "Send invoice to Acme", "Buy groceries"])
        check("a year of months is laid out, empty or not", sections.filter { $0.kind == .month }.count == ReminderSchedule.monthCount)
        check("what is due past the last month shows under Later", titles("later") == ["Passport expires"])

        toggle("4")
        check("completing shows at once", shown("4")?.isCompleted == true)
        check("…and the badge counts one fewer", remainingToday == 3)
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
        draft?.title = "  Pay rent "
        commitDraft(draft!.id)
        check("committing shows it at once and clears the draft", draft == nil && sections.flatMap(\.reminders).contains { $0.title == "Pay rent" })
        check("it is created due that day in the default list", await s.wait(3) { fake.items.contains { $0.title == "Pay rent" && $0.day == today && $0.list?.name == "Personal" } && !savingIDs.contains { $0.hasPrefix("new-") } })
        check("only one was created", fake.items.filter { $0.title == "Pay rent" }.count == 1 && sections.flatMap(\.reminders).filter { $0.title == "Pay rent" }.count == 1)
        beginDraft(in: sections.first { $0.id == todayID }!)
        draft?.title = "   "
        commitDraft(draft!.id)
        check("an empty draft is dropped", draft == nil && fake.items.filter { $0.title.isEmpty }.isEmpty)
        beginDraft(in: sections.first { $0.id == todayID }!)
        let first = draft!
        setDraftTitle("Walk the dog", of: first.id)
        beginDraft(in: sections.first { $0.id == todayID }!)
        check("opening another keeps what was typed in the one before", draft != nil && draft?.id != first.id && shownTitles.contains("Walk the dog"))
        commitDraft(first.id)
        check("a line that lets go late leaves the new draft alone", draft != nil && shownTitles.filter { $0 == "Walk the dog" }.count == 1)
        setDraftTitle("Late", of: first.id)
        check("…and cannot change it", draft?.title == "")
        setDraftTitle("Fetch the post", of: draft!.id)
        finishDraft()
        check("leaving the view keeps what was typed", draft == nil && shownTitles.contains("Fetch the post"))
        beginDraft(in: sections.first { $0.id == todayID }!)
        finishDraft()
        check("…and an empty line is dropped", draft == nil)
        check("the ones kept are created once", await s.wait(3) { fake.items.filter { $0.title == "Walk the dog" || $0.title == "Fetch the post" }.count == 2 && !savingIDs.contains { $0.hasPrefix("new-") } })

        var used: [String] = []
        suggestionUsed = { used.append($0) }
        suggestions = [TaskSuggestion(title: "Send Brit the mockup", notes: "Promised on Monday."), TaskSuggestion(title: "Book a table"),
                       TaskSuggestion(title: "Walk the dog"), TaskSuggestion(title: "Water the garden")]
        check("a suggestion like a reminder is not shown", shownSuggestions.map(\.title) == ["Send Brit the mockup", "Book a table", "Water the garden"])
        add(shownSuggestions[0], on: today)
        check("a suggestion added is a reminder that day, with its notes", await s.wait(3) { fake.items.contains { $0.title == "Send Brit the mockup" && $0.notes == "Promised on Monday." && $0.day == today } })
        check("…and is used", used == [TaskSuggestion(title: "Send Brit the mockup").id])
        let tomorrow = sections.first { $0.kind == .tomorrow }!
        drop(TaskSuggestion(title: "Book a table").dragID, in: tomorrow.id)
        check("a suggestion dropped on a day is added to it", await s.wait(3) { fake.items.contains { $0.title == "Book a table" && $0.day == tomorrow.defaultDay } } && used.count == 2)
        drop(TaskSuggestion(title: "Water the garden").dragID, in: "past-due")
        check("nothing is added to Past Due", !fake.items.contains { $0.title == "Water the garden" } && used.count == 2)
        dismiss(shownSuggestions.last!)
        check("a suggestion dismissed is used and nothing is made", used.count == 3 && !fake.items.contains { $0.title == "Water the garden" })
        suggestions = []
        suggestionUsed = { _ in }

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
