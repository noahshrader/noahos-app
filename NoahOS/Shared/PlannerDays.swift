import SwiftUI

/// The planner's days, at the top of the list of the planner folder and every folder in it (the Mac's `NoteListView`, the phone's `NoteListScreen`), staying where it is as the
/// notes scroll under it: the month of the day in the middle, at the left, and at the right, while today is out of view, Today, which brings it back (and, on the Mac, chooses it); under them the days in a row
/// that scrolls sideways, a day at a time, five in view. The open note's day, while the open note is a day's note, is in the accent's tint (no day is otherwise), and is brought to the
/// middle when its note is opened. A day that has a note (`DailyNote.days(withNotesIn:)`) is outlined and in the text's colour; one that has none is neither, and grey. Choosing a day opens its note, and a double click on one that has a note, on the Mac, opens it in a window of its own as on a note in the list;
/// a day that has none does what `chooseMissing` does (both apps ask whether to make it, `confirmingDailyNote`), and nothing where there is none.
struct PlannerDays: View {
    @Environment(\.typography) private var typography
    @Environment(\.accentTint) private var accentTint
    let index: WorkspaceIndex
    /// The planner folder as the settings name it (`GoalsSettings.plannerFolder`).
    let planner: String
    /// The note open, whose day (if it is a day's note) is the one in the tint.
    let openNoteID: String?
    /// Opens a day's note: where the days are, the folder open staying (`WorkspaceCore.open`'s `inPlace`).
    let open: (_ noteID: String) -> Void
    /// What choosing a day with no note does; nil where nothing is done.
    var chooseMissing: ((CalendarDay) -> Void)?
    /// Opens a day's note in a window of its own, as a double click does on the Mac (as on a note in the list: only a day with a note, the one chosen by the first click staying chosen); nil where there is none (the phone).
    var openInWindow: ((_ noteID: String) -> Void)?
    /// The room at the sides of the days, and further in, the month's at the left and Today's at the right: where the list's own rows line up.
    var insets = Insets(edge: 0)
    /// The colour the days that are not selected are filled with, nil for none: the column's background, where what scrolls under the days must not show through a box (the Mac).
    var boxFill: Color?
    /// Whether Today, besides bringing today back, chooses it as a tap on its square does (the Mac); otherwise it only brings it back to the middle (the phone).
    var todayChoosesIt = true
    /// The room above and below a day's words inside its box, which they are centred in: more makes the boxes taller.
    var boxPadding: CGFloat = 6

    struct Insets {
        var edge: CGFloat
        var month: CGFloat = 0
        var today: CGFloat = 0
    }

    /// The day the row counts from, its days being so many days before or after it: today, when the row was first shown.
    @State private var origin = DailyNote.day(for: Date())
    /// The first day in view, as a count of days from `origin`; whole days, since the row stops on one.
    @State private var leading: Int?

    /// How many days are in view, the middle one being the one the row is brought to.
    private static let shown = 5
    /// How far the row runs either side of `origin`, in days: ten years.
    private static let span = 3653
    private static let spacing: CGFloat = 6
    /// The room between the month and year over the days and the row of days.
    private static let monthGap: CGFloat = 14
    /// The calendar the days are counted and shown in, the one their notes are named in.
    private static var calendar: Calendar { DailyNote.calendar() }

    private var middle: CalendarDay { day(at: (leading ?? 0) + Self.shown / 2) }
    private var today: CalendarDay { DailyNote.day(for: Date()) }
    /// The day in the tint: the open note's, while it is a day's note; none while another note, or none, is open.
    private var selected: CalendarDay? { openNoteID.flatMap { DailyNote.day(ofNote: $0, planner: planner) } }
    /// Whether today is among the days in view.
    private var isTodayInView: Bool {
        let first = leading ?? 0
        return (first..<first + Self.shown).contains(offset(of: today))
    }

    var body: some View {
        let noted = DailyNote.days(withNotesIn: index, planner: planner)
        let selected = selected      // once for the row, not for each day
        VStack(spacing: Self.monthGap) {
            HStack {
                Text(date(of: middle).formatted(.dateTime.month(.wide).year()))
                Spacer(minLength: 0)
                if !isTodayInView {
                    Button("Today") {      // back to today, and, where it chooses it, chosen as its square is: its note opened (or, with none, what is done then)
                        center(on: today, animated: true)
                        if todayChoosesIt { action(for: today, hasNote: noted.contains(today))?() }
                    }
                        .buttonStyle(.plain)
                        .foregroundStyle(accentTint)
                        .transition(.opacity)
                }
            }
            .rowDetailStyle(typography)      // the month is set as the date under a note's title is; Today's own colour is the accent's
            .padding(.leading, insets.month).padding(.trailing, insets.today)
            .animation(.default, value: isTodayInView)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Self.spacing) {
                    ForEach(-Self.span...Self.span, id: \.self) { offset in
                        let day = self.day(at: offset)
                        DayButton(day: day, date: date(of: day), isSelected: day == selected, isToday: day == today, hasNote: noted.contains(day), fill: boxFill, padding: boxPadding, action: action(for: day, hasNote: noted.contains(day)),
                                  doubleAction: doubleAction(for: day, hasNote: noted.contains(day)))
                            .containerRelativeFrame(.horizontal, count: Self.shown, spacing: Self.spacing)
                    }
                }
                .scrollTargetLayout()
            }
            .fixedSize(horizontal: false, vertical: true)      // as tall as the days: a scroll view would take all the height it is offered
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $leading, anchor: .leading)
        }
        .padding(.horizontal, insets.edge)
        .onAppear { center(on: selected ?? today, animated: false) }
        .onChange(of: selected) { _, day in      // a day's note opened from elsewhere: its day is brought to the middle
            if let day { center(on: day, animated: true) }
        }
    }

    /// The day `offset` days from `origin`, and the other way round: the row's own count.
    private func day(at offset: Int) -> CalendarDay { origin.adding(days: offset, in: Self.calendar) }
    private func offset(of day: CalendarDay) -> Int {
        Self.calendar.dateComponents([.day], from: date(of: origin), to: date(of: day)).day ?? 0
    }

    private func date(of day: CalendarDay) -> Date { day.date(in: Self.calendar) }

    /// Brings `day` to the middle of the row.
    private func center(on day: CalendarDay, animated: Bool) {
        let first = min(max(offset(of: day) - Self.shown / 2, -Self.span), Self.span - Self.shown + 1)      // within the row
        if animated { withAnimation { leading = first } } else { leading = first }
    }

    /// What a double click on `day` does, where days open in windows: open its note in one; nothing for a day with none.
    private func doubleAction(for day: CalendarDay, hasNote: Bool) -> (() -> Void)? {
        guard hasNote, let openInWindow else { return nil }
        return {
            guard let note = DailyNote.note(on: day, planner: planner, in: index) else { return }
            openInWindow(note.id)
        }
    }

    /// What choosing `day` does: open its note, or what is done for a day with none; nil (the day not a button) where nothing is.
    /// A note opened rolls the row to its day first, animated, as Today does: left to the note's opening (`openNoteID`), the row would jump, the change coming with no animation.
    private func action(for day: CalendarDay, hasNote: Bool) -> (() -> Void)? {
        if hasNote {
            return {
                guard let note = DailyNote.note(on: day, planner: planner, in: index) else { return }
                center(on: day, animated: true)
                open(note.id)
            }
        }
        return chooseMissing.map { choose in { choose(day) } }
    }
}

/// A day: its weekday over its date. The selected one is filled with the accent and its words are white; any other may be filled (`PlannerDays.boxFill`): today has the accent's
/// tint over that, with no outline, and its words in the accent; another, with a note, has an outline and the text's colour, and without, is grey. A day with no action is not a button.
private struct DayButton: View {
    let day: CalendarDay
    /// The day's start, as a date, to show it by.
    let date: Date
    let isSelected: Bool
    let isToday: Bool
    let hasNote: Bool
    /// What a day that is not selected is filled with (`PlannerDays.boxFill`).
    let fill: Color?
    /// The room above and below the words (`PlannerDays.boxPadding`).
    let padding: CGFloat
    let action: (() -> Void)?
    /// What a double click does, nil for nothing: the click's own action has been done by its first click, as a note's row is chosen by it.
    var doubleAction: (() -> Void)?
    @Environment(\.typography) private var typography
    @Environment(\.accentTint) private var accentTint
    @Environment(\.accentSolid) private var accentSolid

    private var color: Color { isSelected ? .white : isToday ? accentTint : hasNote ? .primary : .secondary }

    var body: some View {
        Button { action?() } label: {
            VStack(spacing: 0) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(typography.font(.dayLabel))
                Text(day.day.formatted()).font(typography.font(.dayNumber))
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, padding)
            .background {
                let shape = RoundedRectangle(radius: Radius.row)
                if isSelected { shape.fill(accentSolid) }
                else {
                    if let fill { shape.fill(fill) }
                    if isToday { shape.fill(SectionCard.tint) }
                    else if hasNote { shape.strokeBorder(Color(Palette.Line.control)) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { doubleAction?() })      // alongside the button's own click, which is not held back for it
        .disabled(action == nil)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(hasNote ? "Has a note" : "No note")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
