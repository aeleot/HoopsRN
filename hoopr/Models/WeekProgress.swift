import Foundation

/// Your week so far, against your goal — Home's "This week" card.
///
/// **Your local week, by the day a run was scheduled** (the Home redesign's
/// decision 4, the user's call on 2026-11-11). A run at 11:30 PM on Sunday is
/// Sunday's, on the phone you're holding — the day the strip draws it on. That
/// is deliberately *not* the streak's calendar (`Game.calculateStreak`, UTC ISO
/// weeks by `completedAt`), which has to agree across devices. The two can
/// differ about a run late on a Sunday; the card says "this week", the streak
/// says "weeks in a row", and neither is restated in the other's terms.
///
/// **Monday first, whatever the locale.** The strip is drawn M–S, and a
/// Sunday-first week would put Sunday's run in a different week from the one
/// the strip shows.
///
/// Pure and `nonisolated`, so the rules are tested without a service.
nonisolated struct WeekProgress: Equatable {
    enum DayState: Equatable {
        /// Nothing done or booked that day.
        case open
        /// A run you were on was completed that day. Outranks booked.
        case done
        /// A run you're on that day hasn't happened or been completed yet.
        case booked
    }

    struct Day: Equatable, Identifiable {
        let date: Date
        /// The day of the month, "11".
        let dayNumber: Int
        /// "M", "T", "W"… — the strip's column heading.
        let initial: String
        /// "Wednesday" — what VoiceOver says instead of the initial.
        let weekdayName: String
        let state: DayState
        let isToday: Bool

        var id: Date { date }
    }

    /// One step of the progress bar.
    enum Segment: Equatable {
        case done
        case booked
        case open
    }

    /// Monday to Sunday.
    let days: [Day]
    /// Runs completed this week.
    let done: Int
    /// Runs you're on this week that aren't completed and haven't aged out.
    let booked: Int

    static let empty = WeekProgress(days: [], done: 0, booked: 0)

    /// - Parameters:
    ///   - completed: `GameService.completedGames` — runs you were on that a
    ///     host has marked complete.
    ///   - upcoming: `GameService.queuedGames` — runs you're on the roster of
    ///     (not waitlisted), windowed to recent and future.
    static func make(
        completed: [Game],
        upcoming: [Game],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeekProgress {
        let calendar = mondayFirst(calendar)
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return .empty }
        let inWeek = { (date: Date) in date >= week.start && date < week.end }

        let doneRuns = completed.filter { $0.status == .completed && inWeek($0.scheduledTime) }
        let doneIds = Set(doneRuns.map(\.id))
        // `isVisible(at:)` is the rule every list uses to retire a run: not
        // completed, and not more than the grace window past its start. A run
        // nobody marked complete stops counting as booked once it ages out —
        // it never becomes "done" on its own.
        let bookedRuns = upcoming.filter { game in
            inWeek(game.scheduledTime) && game.isVisible(at: now) && !doneIds.contains(game.id)
        }

        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let names = calendar.standaloneWeekdaySymbols

        let days: [Day] = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: week.start) else { return nil }
            let weekday = calendar.component(.weekday, from: date) - 1
            let state: DayState
            if doneRuns.contains(where: { calendar.isDate($0.scheduledTime, inSameDayAs: date) }) {
                state = .done
            } else if bookedRuns.contains(where: { calendar.isDate($0.scheduledTime, inSameDayAs: date) }) {
                state = .booked
            } else {
                state = .open
            }
            return Day(
                date: date,
                dayNumber: calendar.component(.day, from: date),
                initial: symbols[weekday],
                weekdayName: names[weekday],
                state: state,
                isToday: calendar.isDate(date, inSameDayAs: now)
            )
        }

        return WeekProgress(days: days, done: doneRuns.count, booked: bookedRuns.count)
    }

    /// The caller's calendar and time zone, with the week starting Monday.
    static func mondayFirst(_ calendar: Calendar) -> Calendar {
        var calendar = calendar
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    // MARK: - The card's words

    /// The progress bar: one segment per run of the goal, done ones first,
    /// then booked ones, then what's left. Past the goal, every segment is
    /// done — the bar doesn't grow.
    static func segments(done: Int, booked: Int, goal: Int) -> [Segment] {
        guard goal > 0 else { return [] }
        let filled = min(max(done, 0), goal)
        let ringed = min(max(booked, 0), goal - filled)
        return Array(repeating: .done, count: filled)
            + Array(repeating: .booked, count: ringed)
            + Array(repeating: .open, count: goal - filled - ringed)
    }

    /// "runs done" beside "1 of 2"; "run done" beside "0 of 1".
    static func headlineUnit(goal: Int) -> String {
        goal == 1 ? "run done" : "runs done"
    }

    /// "1 done · 1 booked", or "1 done · nothing booked".
    static func caption(done: Int, booked: Int) -> String {
        "\(done) done · \(booked == 0 ? "nothing" : "\(booked)") booked"
    }

    /// "4-week streak". `nil` with no streak — the card says nothing rather
    /// than "0-week streak".
    static func streakText(_ streak: Int) -> String? {
        streak > 0 ? "\(streak)-week streak" : nil
    }

    /// The strip as one sentence: "Monday, done. Wednesday, today, booked." —
    /// only the days with something on them, and today. "Nothing on this week
    /// yet." when that's just today with nothing on.
    static func spokenStrip(_ days: [Day]) -> String {
        let parts = days.compactMap { day -> String? in
            var words = [day.weekdayName]
            if day.isToday { words.append("today") }
            switch day.state {
            case .done: words.append("done")
            case .booked: words.append("booked")
            case .open:
                guard day.isToday else { return nil }
            }
            return words.joined(separator: ", ")
        }
        let onlyTodayEmpty = days.allSatisfy { $0.state == .open }
        if onlyTodayEmpty { return "Nothing on this week yet" }
        return parts.joined(separator: ". ")
    }
}
