import Foundation

/// The Timeline of the planner folder: a tunnel of the pictures in the daily notes, from the first day to the last, that the person scrolls through
/// (`TimelineScene`, `TimelinePage`). What is here is what it is made of, with no drawing: the settings, the life's markers, the days' bands of
/// pictures and where each picture goes in its band, and how the pictures are found. It ports the Obsidian plugin's timeline.

/// What the Timeline needs of the person: when they were born and how old they mean to get, for the dots that show how much of their life is behind them.
/// Kept in the vault's state, so that the Mac and the phone have the same.
nonisolated struct TimelineSettings: Codable, Equatable, Sendable {
    static let defaultEndingAge = 80
    /// The ages the person can say they mean to get to.
    static let endingAges = 1...120

    /// The day they were born (`2026-12-16`); none until they say, and then there are no dots.
    var birthday: String?
    var endingAge = TimelineSettings.defaultEndingAge

    init() {}

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads; an age that is no use is the default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        birthday = try c.decodeIfPresent(String.self, forKey: .birthday)
        let age = try c.decodeIfPresent(Int.self, forKey: .endingAge) ?? Self.defaultEndingAge
        endingAge = age > 0 ? age : Self.defaultEndingAge
    }

    /// The birthday as a day, nil where there is none or it is not a day.
    var birthDay: CalendarDay? { birthday.flatMap(CalendarDay.init(key:)) }
}

nonisolated extension CalendarDay {
    /// The day a key (`2026-12-16`) names; nil for anything else, or for a day that is not on the calendar (`2026-02-30`).
    init?(key: String) {
        let parts = key.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let candidate = CalendarDay(year: year, month: month, day: day)
        guard Self.utcCalendar.dateComponents([.year, .month, .day], from: candidate.utcDate) == DateComponents(year: year, month: month, day: day) else { return nil }
        self = candidate
    }

    fileprivate static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The start of the day in UTC, which is where the life's arithmetic is done, so that a time zone never moves a day.
    fileprivate var utcDate: Date { Self.utcCalendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0) }
}

/// One dot of the life: a stretch of about five years, and how much of it is behind the day being looked at.
nonisolated struct TimelineLifeMarker: Equatable, Sendable {
    let startYear: Int
    let endYear: Int
    /// 0 for a stretch that has not begun, to 1 for one that is over.
    let progress: Double

    var isComplete: Bool { progress >= 1 }
    var isCurrent: Bool { progress > 0 && progress < 1 }
    /// `2026` or `2026-2031`, which a dot is read out as.
    var label: String { startYear == endYear ? String(startYear) : "\(startYear)-\(endYear)" }
}

nonisolated enum TimelineLife {
    /// About how many years each dot stands for.
    static let preferredYearsPerMarker = 5.0

    /// The life from `birthday` to `endingAge`, in stretches of about five years that all have the same length, with how far `day` is through each.
    /// None where there is no birthday or the age is no use.
    static func markers(birthday: CalendarDay?, endingAge: Int, on day: CalendarDay) -> [TimelineLifeMarker] {
        guard let birthday, endingAge > 0 else { return [] }
        let count = max(1, Int((Double(endingAge) / preferredYearsPerMarker).rounded()))
        let years = Double(endingAge) / Double(count)
        let born = birthday.utcDate, today = day.utcDate
        let calendar = CalendarDay.utcCalendar
        return (0..<count).map { index in
            let start = adding(years: Double(index) * years, to: born)
            let end = adding(years: min(Double(endingAge), Double(index + 1) * years), to: born)
            let progress = progress(of: today, from: start, to: end)
            return TimelineLifeMarker(startYear: calendar.component(.year, from: start), endYear: calendar.component(.year, from: end), progress: progress)
        }
    }

    /// `date` and so many years on, which may be part of one (between this year's day and the next year's, in proportion). A 29 February is the 28th in a year without.
    private static func adding(years: Double, to date: Date) -> Date {
        guard years > 0 else { return date }
        let whole = Int(years.rounded(.down)), part = years - Double(whole)
        let start = adding(wholeYears: whole, to: date)
        guard part > Double.ulpOfOne else { return start }
        let next = adding(wholeYears: whole + 1, to: date)
        return Date(timeIntervalSince1970: start.timeIntervalSince1970 + (next.timeIntervalSince1970 - start.timeIntervalSince1970) * part)
    }

    private static func adding(wholeYears years: Int, to date: Date) -> Date {
        let calendar = CalendarDay.utcCalendar
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let year = c.year! + years
        let lastDay = calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: year, month: c.month!, day: 1))!)!.count
        return calendar.date(from: DateComponents(year: year, month: c.month!, day: min(c.day!, lastDay)))!
    }

    private static func progress(of today: Date, from start: Date, to end: Date) -> Double {
        let total = end.timeIntervalSince(start), elapsed = today.timeIntervalSince(start)
        if total <= 0 { return today >= end ? 1 : 0 }
        return min(1, max(0, elapsed / total))
    }
}

/// A picture of a daily note: the file it is (a path in the vault), the note that has it and the day of that note.
nonisolated struct TimelinePicture: Hashable, Sendable {
    let path: String
    let notePath: String
    let day: CalendarDay
}

/// One stop of the tunnel: the pictures of one day, at most as many as a stretch of the tunnel has places for (a day with more has more stops).
nonisolated struct TimelineBand: Equatable, Sendable {
    let index: Int
    let day: CalendarDay
    let pictures: [TimelinePicture]
    var year: Int { day.year }
}

nonisolated enum TimelineBands {
    /// The places for pictures in a stretch of the tunnel: six on the floor and the ceiling, four on each wall.
    static let capacity = TimelineSlots.all.count

    /// The stops of the tunnel, the earliest day first, a day's pictures in the order the notes have them.
    static func make(from pictures: [TimelinePicture]) -> [TimelineBand] {
        let byDay = Dictionary(grouping: pictures, by: \.day)
        var bands: [TimelineBand] = []
        for day in byDay.keys.sorted() {
            let dayPictures = byDay[day] ?? []
            for start in stride(from: 0, to: dayPictures.count, by: capacity) {
                bands.append(TimelineBand(index: bands.count, day: day, pictures: Array(dayPictures[start..<min(start + capacity, dayPictures.count)])))
            }
        }
        return bands
    }

    /// The years that have pictures, the latest first, as the strip that goes to them has them.
    static func years(of bands: [TimelineBand]) -> [Int] { Array(Set(bands.map(\.year))).sorted(by: >) }

    /// The first stop of the year, nil for a year without pictures.
    static func firstIndex(ofYear year: Int, in bands: [TimelineBand]) -> Int? { bands.first { $0.year == year }?.index }

    /// The stop of the day nearest to `day` (the earlier one where two are as near); nil where there are none.
    static func nearestIndex(to day: CalendarDay, in bands: [TimelineBand]) -> Int? {
        bands.min { abs($0.day.utcDayNumber - day.utcDayNumber) < abs($1.day.utcDayNumber - day.utcDayNumber) }?.index
    }
}

private extension CalendarDay {
    /// Days since 1970, counted in UTC so that a time zone never moves a day: for comparing how far apart days are.
    var utcDayNumber: Int { Int((utcDate.timeIntervalSince1970 / 86_400).rounded()) }
}

/// A place for a picture in a stretch of the tunnel: where its centre is (the stretch runs from 0 back to `-depth` along z), how it is turned, and the
/// most it may take up.
nonisolated struct TimelineSlot: Equatable, Sendable {
    let id: String
    let x: Double, y: Double, z: Double
    /// Turned about x, and about y (the floor and ceiling about x, the walls about y).
    let rotationX: Double, rotationY: Double
    let maxWidth: Double, maxHeight: Double
}

nonisolated enum TimelineSlots {
    static let width = 24.0, height = 16.0, depth = 6.0
    static let floorColumns = 6, wallRows = 4
    static let padding = 0.4

    /// The twenty places of a stretch: floor and ceiling in each column, then left and right in each row.
    static let all: [TimelineSlot] = {
        let halfWidth = width / 2, halfHeight = height / 2
        let cellWidth = width / Double(floorColumns), cellHeight = height / Double(wallRows)
        let floorWidth = max(1, cellWidth - padding), floorHeight = max(1, depth - padding)
        let wallWidth = max(1, depth - padding), wallHeight = max(1, cellHeight - padding)
        var slots: [TimelineSlot] = []
        for column in 0..<floorColumns {
            let x = -halfWidth + Double(column) * cellWidth + cellWidth / 2
            slots.append(TimelineSlot(id: "floor-\(column)", x: x, y: -halfHeight, z: -depth / 2, rotationX: -.pi / 2, rotationY: 0, maxWidth: floorWidth, maxHeight: floorHeight))
            slots.append(TimelineSlot(id: "ceiling-\(column)", x: x, y: halfHeight, z: -depth / 2, rotationX: .pi / 2, rotationY: 0, maxWidth: floorWidth, maxHeight: floorHeight))
        }
        for row in 0..<wallRows {
            let y = -halfHeight + Double(row) * cellHeight + cellHeight / 2
            slots.append(TimelineSlot(id: "left-\(row)", x: -halfWidth, y: y, z: -depth / 2, rotationX: 0, rotationY: .pi / 2, maxWidth: wallWidth, maxHeight: wallHeight))
            slots.append(TimelineSlot(id: "right-\(row)", x: halfWidth, y: y, z: -depth / 2, rotationX: 0, rotationY: -.pi / 2, maxWidth: wallWidth, maxHeight: wallHeight))
        }
        return slots
    }()

    /// The places in the order a band's pictures take them: the same for the same band, and different from one band to the next, so that the pictures
    /// do not fall in the same places in every stretch.
    static func shuffled(for band: TimelineBand) -> [TimelineSlot] {
        var random = SeededRandom(seed: "\(band.day.key):\(band.year):\(band.index)")
        var slots = all
        for index in stride(from: slots.count - 1, to: 0, by: -1) {
            slots.swapAt(index, Int((random.next() * Double(index + 1)).rounded(.down)))
        }
        return slots
    }
}

/// A small generator that gives the same numbers for the same seed, as the plugin's does.
nonisolated struct SeededRandom {
    private var state: UInt32 = 0

    init(seed: String) {
        for unit in seed.utf16 { state = state &* 31 &+ UInt32(unit) }
    }

    /// The next number, from 0 up to (not including) 1.
    mutating func next() -> Double {
        state = state &+ 0x6d2b_79f5
        var mixed = (state ^ (state >> 15)) &* (1 | state)
        mixed ^= mixed &+ (mixed ^ (mixed >> 7)) &* (61 | mixed)
        return Double(mixed ^ (mixed >> 14)) / 4_294_967_296
    }
}

nonisolated enum TimelinePictures {
    /// The pictures embedded in the daily notes of the planner folder (a note named for its day, `2026-12-16`, in the folder or one of its years), each
    /// once for its note. Reads the notes' files, so it is not for the main thread; a note that is still in iCloud (see `ICloudFile`) is left as it is,
    /// since reading it would download it, and so is a picture that is no file of the vault.
    static func collect(in index: VaultIndex, root: URL, planner: String) -> [TimelinePicture] {
        var pictures: [TimelinePicture] = []
        for note in index.notes where FolderPath.isWithin(note.folder, folder: planner) {
            guard let day = CalendarDay(key: note.title) else { continue }
            let file = root.appendingPathComponent(note.id)
            guard !ICloudFile.isDataless(file), let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var seen = Set<String>()
            for ref in EmbedFinder.find(in: text) where EmbedFinder.isImage(ref.raw) {
                guard case .found(let path) = EmbedResolver.resolve(ref, noteFolder: note.folder, index: index), seen.insert(path).inserted else { continue }
                pictures.append(TimelinePicture(path: path, notePath: note.id, day: day))
            }
        }
        return pictures
    }
}
