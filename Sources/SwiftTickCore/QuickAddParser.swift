import Foundation

public struct ParsedTaskDate: Equatable, Sendable {
    public var date: Date
    public var isAllDay: Bool
}

public enum TaskDateParser {
    public static func parse(_ value: String, now: Date = Date(), calendar: Calendar = .current) -> ParsedTaskDate? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = StoreJSON.isoDate(value) { return ParsedTaskDate(date: date, isAllDay: false) }
        let components = value.split(whereSeparator: \.isWhitespace).map(String.init)
        guard (1...2).contains(components.count), let first = components.first else { return nil }
        var day: Date?
        switch first.lowercased() {
        case "today", "今天", "今日": day = calendar.startOfDay(for: now)
        case "tomorrow", "明天", "明日": day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        case "后天": day = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now))
        default:
            let parts = first.split(separator: "-", omittingEmptySubsequences: false)
            if parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
               let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]) {
                day = exactDate(year: year, month: month, day: date, calendar: calendar)
            } else if parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let month = Int(parts[0]), let date = Int(parts[1]) {
                var year = calendar.component(.year, from: now)
                day = exactDate(year: year, month: month, day: date, calendar: calendar)
                if let candidate = day, candidate < calendar.startOfDay(for: now) {
                    year += 1; day = exactDate(year: year, month: month, day: date, calendar: calendar)
                }
            } else if first.range(of: "^(下)?(?:周|星期)[一二三四五六日天]$", options: .regularExpression) != nil {
                let targets: [Character: Int] = ["一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1]
                let target = targets[first.last!]!
                let weekday = calendar.component(.weekday, from: now)
                let offset = first.hasPrefix("下") ? 7 - (weekday + 5) % 7 + (target + 5) % 7 : (target - weekday + 7) % 7
                day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))
            }
        }
        guard let day else { return nil }
        if components.count == 1 { return ParsedTaskDate(date: day, isAllDay: true) }
        guard let time = parseTime(components[1]),
              let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day) else { return nil }
        return ParsedTaskDate(date: date, isAllDay: false)
    }

    public static func parseTime(_ value: String) -> (hour: Int, minute: Int)? {
        guard value.range(of: "^\\d{1,2}:\\d{2}$", options: .regularExpression) != nil else { return nil }
        let parts = value.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    private static func exactDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        return check.year == year && check.month == month && check.day == day ? date : nil
    }
}

public struct QuickAddToken: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case date, priority, tag, list, recurrence }
    public var kind: Kind
    public var label: String
    public var id: String { kind.rawValue + label }
}

public struct QuickAddResult: Equatable, Sendable {
    public var title: String
    public var dueDate: Date?
    public var isAllDay: Bool = true
    public var priority: TaskPriority = .none
    public var tags: [String] = []
    public var listName: String?
    public var recurrence: RecurrenceRule?
    public var tokens: [QuickAddToken] = []
    public func task(listId: String = "inbox", now: Date = Date()) -> TaskItem {
        TaskItem(title: title, listId: listId, priority: priority, dueDate: dueDate, isAllDay: isAllDay,
                 recurrence: recurrence, tags: tags, createdAt: now)
    }
}

public struct QuickAddParser {
    public init() {}
    public func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> QuickAddResult {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = QuickAddResult(title: text)
        func consume(_ pattern: String, accept: (String, [String]) -> Bool) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: text) else { continue }
                let groups = (0..<match.numberOfRanges).map { index -> String in
                    Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
                }
                if accept(String(text[range]), groups) { text.replaceSubrange(range, with: " ") }
            }
        }
        // Consume recurring weekday forms before the ordinary weekday parser.
        consume("每周([一二三四五六日天])") { token, groups in
            guard result.recurrence == nil else { return false }
            result.recurrence = RecurrenceRule(frequency: .weekly)
            result.dueDate = TaskDateParser.parse("周" + groups[1], now: now, calendar: calendar)?.date
            result.tokens.append(QuickAddToken(kind: .recurrence, label: token))
            return true
        }
        consume("每个工作日|每工作日|工作日|每天|每日|每周|每月|每年|\\b(?:every weekday|every day|daily|weekly|monthly|yearly)\\b") { token, _ in
            guard result.recurrence == nil else { return false }
            let frequency: RecurrenceFrequency
            switch token.lowercased() {
            case "每个工作日", "每工作日", "工作日", "every weekday": frequency = .weekdays
            case "每周", "weekly": frequency = .weekly
            case "每月", "monthly": frequency = .monthly
            case "每年", "yearly": frequency = .yearly
            default: frequency = .daily
            }
            result.recurrence = RecurrenceRule(frequency: frequency)
            result.tokens.append(QuickAddToken(kind: .recurrence, label: frequency.title))
            return true
        }
        consume("(?:!高|!3|!!!|!中|!2|!!|!低|!1|!)(?=$|[\\s#@，,。;；])") { token, _ in
            guard result.priority == .none else { return false }
            switch token {
            case "!高", "!3", "!!!": result.priority = .high
            case "!中", "!2", "!!": result.priority = .medium
            default: result.priority = .low
            }
            result.tokens.append(QuickAddToken(kind: .priority, label: result.priority.title + "优先级"))
            return true
        }
        consume("[#＃]([\\p{L}\\p{N}_-]+)") { _, groups in
            if !result.tags.contains(groups[1]) { result.tags.insert(groups[1], at: 0) }
            return true
        }
        consume("[@＠]([^\\s#@!，,。;；]+)") { _, groups in
            guard result.listName == nil else { return false }
            result.listName = groups[1]
            return true
        }
        var dateLabel: String?
        consume("(?<![\\d-])\\d{4}-\\d{2}-\\d{2}(?![\\d-])|(?<![\\d-])\\d{2}-\\d{2}(?![\\d-])|(?:下)?(?:周|星期)[一二三四五六日天]|今天|今日|明天|明日|后天|\\b(?:today|tomorrow)\\b") { token, _ in
            guard dateLabel == nil, let parsed = TaskDateParser.parse(token, now: now, calendar: calendar) else { return false }
            result.dueDate = parsed.date; dateLabel = token
            return true
        }
        consume("(?<![\\d:])\\d{1,2}:\\d{2}(?![\\d:])") { token, _ in
            guard result.isAllDay, let time = TaskDateParser.parseTime(token),
                  let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: result.dueDate ?? now) else { return false }
            result.dueDate = date; result.isAllDay = false
            dateLabel = (dateLabel.map { $0 + " " } ?? "今天 ") + token
            return true
        }
        if result.dueDate == nil, let rule = result.recurrence {
            var due = calendar.startOfDay(for: now)
            if rule.frequency == .weekdays {
                while calendar.isDateInWeekend(due) { due = calendar.date(byAdding: .day, value: 1, to: due)! }
            }
            result.dueDate = due
        }
        if let dateLabel { result.tokens.insert(QuickAddToken(kind: .date, label: dateLabel), at: 0) }
        result.tokens += result.tags.map { QuickAddToken(kind: .tag, label: "#" + $0) }
        if let list = result.listName { result.tokens.append(QuickAddToken(kind: .list, label: "@" + list)) }
        let cleaned = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        // Metadata-only input remains a usable title instead of creating an empty task.
        result.title = cleaned.isEmpty ? input.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        return result
    }
}
