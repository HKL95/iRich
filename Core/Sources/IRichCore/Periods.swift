import Foundation

public extension Decimal {
    func rounded(_ places: Int = 2, _ mode: NSDecimalNumber.RoundingMode = .plain) -> Decimal {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, places, mode)
        return result
    }
    var double: Double { NSDecimalNumber(decimal: self).doubleValue }
}

/// Turns dates into weeks, months and years using the user's own start days.
public struct Periods: Sendable {
    public var calendar: Calendar
    public var monthStartDay: Int

    public init(settings: Settings, calendar: Calendar = .current) {
        var c = calendar
        c.firstWeekday = settings.weekStart
        self.calendar = c
        monthStartDay = min(max(settings.monthStartDay, 1), 28)
    }

    public func interval(_ unit: PeriodUnit, containing date: Date) -> DateInterval {
        let start: Date
        switch unit {
        case .day: start = calendar.startOfDay(for: date)
        case .week: start = calendar.dateInterval(of: .weekOfYear, for: date)!.start
        case .month: start = shifted(.month, from: date)
        case .year: start = shifted(.year, from: date)
        }
        return DateInterval(start: start, end: add(unit, 1, to: start))
    }

    /// The period `offset` steps before or after the one that starts `interval`.
    public func neighbour(_ unit: PeriodUnit, of interval: DateInterval, offset: Int) -> DateInterval {
        let start = add(unit, offset, to: interval.start)
        return DateInterval(start: start, end: add(unit, 1, to: start))
    }

    public func add(_ unit: PeriodUnit, _ count: Int, to date: Date) -> Date {
        let component: Calendar.Component = switch unit {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        return calendar.date(byAdding: component, value: count, to: date)!
    }

    private func shifted(_ component: Calendar.Component, from date: Date) -> Date {
        let back = calendar.date(byAdding: .day, value: -(monthStartDay - 1), to: calendar.startOfDay(for: date))!
        let first = calendar.dateInterval(of: component, for: back)!.start
        return calendar.date(byAdding: .day, value: monthStartDay - 1, to: first)!
    }

    /// The given day of the month that holds `date`, moved back to the last day in short months.
    public func day(_ day: Int, inMonthOf date: Date) -> Date {
        let month = calendar.dateInterval(of: .month, for: date)!.start
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        return calendar.date(byAdding: .day, value: min(day, count) - 1, to: month)!
    }
}
