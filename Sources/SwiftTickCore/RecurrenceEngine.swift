import Foundation

public enum RecurrenceEngine {
    /// Advance along the original schedule, skipping missed occurrences. Calendar arithmetic preserves local wall time across DST.
    public static func nextDate(after dueDate: Date, rule: RecurrenceRule, now: Date = Date(),
                                isAllDay: Bool = true, calendar: Calendar = .current) -> Date {
        let interval = min(1000, max(1, rule.interval))
        let threshold = isAllDay ? max(calendar.startOfDay(for: now), calendar.startOfDay(for: dueDate)) : max(now, dueDate)
        var next = dueDate
        let anchorDay = min(31, max(1, rule.anchorDay ?? calendar.component(.day, from: dueDate)))
        let anchorMonth = min(12, max(1, rule.anchorMonth ?? calendar.component(.month, from: dueDate)))
        // For very old schedules jump close to today before walking the remaining occurrences.
        let unit: Calendar.Component
        switch rule.frequency {
        case .daily, .weekdays: unit = .day
        case .weekly: unit = .weekOfYear
        case .monthly: unit = .month
        case .yearly: unit = .year
        }
        if rule.frequency != .weekdays {
            let elapsed = max(0, calendar.dateComponents([unit], from: dueDate, to: threshold).value(for: unit) ?? 0)
            let jump = max(0, elapsed / interval - 1) * interval
            if jump > 0 { next = calendar.date(byAdding: unit, value: jump, to: dueDate) ?? dueDate }
        } else {
            let days = max(0, calendar.dateComponents([.day], from: dueDate, to: threshold).day ?? 0)
            let wholeCycles = max(0, days / 7 - 1) / interval
            if wholeCycles > 0 { next = calendar.date(byAdding: .day, value: wholeCycles * interval * 7, to: next) ?? next }
        }
        repeat {
            switch rule.frequency {
            case .daily: next = calendar.date(byAdding: .day, value: interval, to: next)!
            case .weekly: next = calendar.date(byAdding: .day, value: 7 * interval, to: next)!
            case .weekdays:
                for _ in 0..<interval {
                    repeat { next = calendar.date(byAdding: .day, value: 1, to: next)! } while [1, 7].contains(calendar.component(.weekday, from: next))
                }
            case .monthly, .yearly:
                // Clamp Jan 31 / Feb 29 to the last day, without drifting subsequent months.
                var components = calendar.dateComponents([.year, .month, .hour, .minute, .second, .nanosecond], from: next)
                components.day = 1
                let first = calendar.date(from: components)!
                let advanced = calendar.date(byAdding: rule.frequency == .monthly ? .month : .year, value: interval, to: first)!
                components = calendar.dateComponents([.year, .month, .hour, .minute, .second, .nanosecond], from: advanced)
                if rule.frequency == .yearly { components.month = anchorMonth }
                components.day = 1
                let month = calendar.date(from: components)!
                components.day = min(anchorDay, calendar.range(of: .day, in: .month, for: month)!.count)
                next = calendar.date(from: components)!
            }
        } while next <= threshold
        return next
    }
}
