import Testing
import Foundation
@testable import NoahOSCore

/// What a reminder's details form sends to the store: only what the person changed (invented reminders).
@Suite struct ReminderFormTests {
    private func reminder(_ rule: ReminderRepeat? = nil) -> Reminder {
        Reminder(id: "1", title: "Water the plants", notes: "Front room", list: ReminderList(id: "home", name: "Home"),
                 due: ReminderDue(day: CalendarDay(year: 2026, month: 12, day: 17), time: TimeOfDay(hour: 9, minute: 30)),
                 isCompleted: false, priority: 0, repeatRule: rule)
    }

    @Test func aFormLeftAloneChangesNothing() {
        #expect(ReminderForm(reminder: reminder()).change.isEmpty)
        let weekly = ReminderRepeat(frequency: .weekly, interval: 2, weekdays: [2, 4], end: .after(5))
        #expect(ReminderForm(reminder: reminder(weekly)).change.isEmpty)
    }

    @Test func aChangeIsOnlyWhatDiffers() {
        var form = ReminderForm(reminder: reminder())
        form.title = "  Water the garden  "
        form.notes = "  Back yard "
        form.listID = "work"
        let change = form.change
        #expect(change.title == "Water the garden" && change.notes == "Back yard" && change.listID == "work")
        #expect(change.due == nil && !change.changesRepeat)
    }

    @Test func aFormSavedAsItIsEditedSendsOnlyWhatIsNotInTheReminderYet() {
        var form = ReminderForm(reminder: reminder())
        form.title = "Water the garden"
        var saved = reminder()
        saved.title = "Water the garden"       // the store has taken the first change
        #expect(form.change(from: saved).isEmpty)
        form.notes = "Back yard "              // trailing room is not a change to notes that are saved without it
        var more = saved
        more.notes = "Back yard"
        #expect(form.change(from: saved).notes == "Back yard" && form.change(from: more).isEmpty)
    }

    @Test func anEmptyTitleIsNotSent() {
        var form = ReminderForm(reminder: reminder())
        form.title = "   "
        #expect(form.change.title == nil)
    }

    @Test func theDateAndTheTimeAreOneDueChange() {
        var form = ReminderForm(reminder: reminder())
        form.date = CalendarDay(year: 2026, month: 12, day: 20).date()
        #expect(form.change.due?.day == CalendarDay(year: 2026, month: 12, day: 20))
        #expect(form.change.due?.time == TimeOfDay(hour: 9, minute: 30))
        form.hasTime = false
        #expect(form.change.due?.time == nil)
    }

    @Test func repeatingIsSetChangedAndStopped() {
        var form = ReminderForm(reminder: reminder())
        form.repetition = .every(.weekly)
        form.interval = 2
        form.weekdays = [2]
        form.ending = .after
        form.count = 4
        #expect(form.change.changesRepeat)
        #expect(form.change.repeatRule == ReminderRepeat(frequency: .weekly, interval: 2, weekdays: [2], end: .after(4)))

        var stopping = ReminderForm(reminder: reminder(ReminderRepeat(frequency: .daily)))
        stopping.repetition = .never
        #expect(stopping.change.changesRepeat && stopping.change.repeatRule == nil)
    }

    @Test func aCustomRuleTheFormCannotEditStaysAsItWas() {
        var custom = ReminderRepeat(frequency: .monthly)
        custom.isCustom = true
        var form = ReminderForm(reminder: reminder(custom))
        form.notes = "Changed"
        #expect(form.repetition == .custom && form.change.changesRepeat == false)
    }
}
