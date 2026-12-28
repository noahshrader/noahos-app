import SwiftUI

/// The planner's days, at the top of the list of the planner folder and every folder in it (`NoteListView`), staying where it is as the notes scroll under it: the month of the day
/// in the middle, at the left, and at the right, while today is out of view, Today, which brings it back; under them the days in a row that scrolls sideways, a day at a time, five in view. The open day's note's day (today, until one
/// is open) is in the accent's tint, and is brought to the middle when its note is opened. A day that has a note (`DailyNote.days(withNotesIn:)`) is outlined and in the text's colour;
/// one that has none is neither, and grey. Choosing a day opens its note, or, where it has none, asks whether to make it (`VaultStore.openDailyNote`: from the day template, in the
/// year's folder, made too where it is not there yet).
struct PlannerDays: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    /// The day the row counts from, its days being so many days before or after it: today, when the row was first shown.
    @State private var origin = DailyNote.day(for: Date())
    /// The day of the last day's note opened, which is in the tint (`selected`).
    @State private var opened: CalendarDay?
    /// The first day in view, as a count of days from `origin`; whole days, since the row stops on one.
    @State private var leading: Int?
    /// The day without a note that was chosen: the question whether to make it is up.
    @State private var dayToMake: CalendarDay?

    /// How many days are in view, the middle one being the one the row is brought to.
    private static let shown = 5
    /// How far the row runs either side of `origin`, in days: ten years.
    private static let span = 3653
    private static let spacing: CGFloat = 6
    /// The room at the sides of the days: the header's own edge (`ListHeader`), which its other insets are measured from.
    private static let inset = ListHeader.leadingEdgeInset
    /// The calendar the days are counted and shown in, the one their notes are named in.
    private static var calendar: Calendar { DailyNote.calendar() }

    private var planner: String { store.state.goals.plannerFolder }
    private var middle: CalendarDay { day(at: (leading ?? 0) + Self.shown / 2) }
    private var today: CalendarDay { DailyNote.day(for: Date()) }
    /// The day in the tint: that of the last day's note opened, and today until one is.
    private var selected: CalendarDay { opened ?? today }
    /// Whether today is among the days in view.
    private var isTodayInView: Bool {
        let first = leading ?? 0
        return (first..<first + Self.shown).contains(offset(of: today))
    }

    var body: some View {
        let noted = DailyNote.days(withNotesIn: store.index, planner: planner)
        VStack(spacing: 8) {
            HStack {      // the month where the folder's name starts, Today where the header's last icon ends
                Text(date(of: middle).formatted(.dateTime.month(.wide).year()))
                Spacer(minLength: 0)
                if !isTodayInView {
                    Button("Today") { center(on: today, animated: true) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .transition(.opacity)
                }
            }
            .font(typography.font(.listDetail))
            .padding(.leading, ListHeader.nameLeading - Self.inset).padding(.trailing, ListHeader.glyphTrailing - Self.inset)
            .animation(.default, value: isTodayInView)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Self.spacing) {
                    ForEach(-Self.span...Self.span, id: \.self) { offset in
                        let day = self.day(at: offset)
                        DayButton(day: day, date: date(of: day), isSelected: day == selected, isToday: day == today, hasNote: noted.contains(day)) { choose(day) }
                            .containerRelativeFrame(.horizontal, count: Self.shown, spacing: Self.spacing)
                    }
                }
                .scrollTargetLayout()
            }
            .fixedSize(horizontal: false, vertical: true)      // as tall as the days: a scroll view would take all the height it is offered
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $leading, anchor: .leading)
            SectionCard.Rule()
        }
        .padding(.horizontal, Self.inset)
        .onAppear { center(on: selected, animated: false) }
        .onChange(of: store.noteSelection, initial: true) { _, id in
            guard let id, let day = DailyNote.day(ofNote: id, planner: planner) else { return }
            opened = day
            center(on: day, animated: leading != nil)
        }
        .alert(dayToMake.map { "Create a Note for \(date(of: $0).formatted(.dateTime.weekday(.wide).month(.wide).day().year()))?" } ?? "",
               isPresented: .isPresent($dayToMake), presenting: dayToMake) { day in
            Button("Create") { store.openDailyNote(on: date(of: day)) }
            Button("Cancel", role: .cancel) {}
        } message: { day in
            Text(store.state.dailyNote.template == nil
                 ? "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)), empty: no day template is chosen in Settings."
                 : "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)) from the day template.")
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

    private func choose(_ day: CalendarDay) {
        NoteKeyboard.leave()
        if let note = DailyNote.note(on: day, planner: planner, in: store.index) { store.open(noteID: note.id) } else { dayToMake = day }
    }
}

/// A day: its weekday over its date. The selected one has the accent's tint behind it and its words in the accent; one with a note, an outline and the text's colour; otherwise grey.
/// Today has a darker outline (`SectionCard.strongOutline`), whether it has a note or not, which is the accent's when it is the selected one.
private struct DayButton: View {
    let day: CalendarDay
    /// The day's start, as a date, to show it by.
    let date: Date
    let isSelected: Bool
    let isToday: Bool
    let hasNote: Bool
    let action: () -> Void
    @Environment(\.typography) private var typography

    private var color: Color { isSelected ? .accentColor : hasNote ? .primary : .secondary }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(typography.font(.dayLabel))
                Text(day.day.formatted()).font(typography.font(.heading(4)))
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background {
                let shape = RoundedRectangle(radius: Radius.row)
                if isSelected { shape.fill(SectionCard.tint) }
                if isToday { shape.strokeBorder(isSelected ? Color.accentColor : SectionCard.strongOutline) }
                else if hasNote && !isSelected { shape.strokeBorder(SectionCard.outline) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(hasNote ? "Has a note" : "No note")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
