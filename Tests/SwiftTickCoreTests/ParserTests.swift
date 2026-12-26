import XCTest
@testable import SwiftTickCore

final class ParserTests: RepositoryTestCase {
    let parser = QuickAddParser()
    func parse(_ text: String) -> QuickAddResult { parser.parse(text, now: date("2026-12-09 10:00"), calendar: calendar) }

    func testChineseCompleteQuickAdd() {
        let task = parse("明天 18:00 提交周报 !高 #工作 @公司")
        XCTAssertEqual(task.title, "提交周报"); XCTAssertEqual(task.dueDate, date("2026-12-10 18:00"))
        XCTAssertFalse(task.isAllDay); XCTAssertEqual(task.priority, .high); XCTAssertEqual(task.tags, ["工作"]); XCTAssertEqual(task.listName, "公司")
        XCTAssertEqual(Set(task.tokens.map(\.kind.rawValue)), Set(["date", "priority", "tag", "list"]))
    }
    func testEnglishAndAllPriorityVariants() {
        XCTAssertEqual(parse("Buy milk tomorrow 9:30 #home").title, "Buy milk")
        XCTAssertEqual(parse("Buy milk tomorrow 9:30").dueDate, date("2026-12-10 09:30"))
        for token in ["!高", "!3", "!!!"] { XCTAssertEqual(parse("Task \(token)").priority, .high) }
        for token in ["!中", "!2", "!!"] { XCTAssertEqual(parse("Task \(token)").priority, .medium) }
        for token in ["!低", "!1", "!"] { XCTAssertEqual(parse("Task \(token)").priority, .low) }
    }
    func testRelativeDatesWeekdaysAndExplicitDates() {
        for token in ["今天", "今日", "today"] { XCTAssertEqual(parse("\(token) 做事").dueDate, date("2026-12-09")) }
        for token in ["明天", "明日", "tomorrow"] { XCTAssertEqual(parse("\(token) 做事").dueDate, date("2026-12-10")) }
        XCTAssertEqual(parse("后天 做事").dueDate, date("2026-12-11"))
        XCTAssertEqual(parse("周一 做事").dueDate, date("2026-12-14"))
        XCTAssertEqual(parse("星期日 做事").dueDate, date("2026-12-13"))
        XCTAssertEqual(parse("下周三 做事").dueDate, date("2026-12-16"))
        XCTAssertEqual(parse("2027-01-03 做事").dueDate, date("2027-01-03"))
        XCTAssertEqual(parse("01-03 做事").dueDate, date("2027-01-03"))
        XCTAssertEqual(parse("9:30 做事").dueDate, date("2026-12-09 09:30"))
        for (day, offset) in [("一", 5), ("二", 6), ("三", 0), ("四", 1), ("五", 2), ("六", 3), ("日", 4)] {
            XCTAssertEqual(parse("周\(day) 做事").dueDate, calendar.date(byAdding: .day, value: offset, to: date("2026-12-09")))
        }
    }
    func testRecurrenceTagsAndNoEmptyTitle() {
        for (token, frequency) in [("每天", RecurrenceFrequency.daily), ("每日", .daily), ("每个工作日", .weekdays), ("工作日", .weekdays), ("每周", .weekly), ("每月", .monthly), ("每年", .yearly)] {
            let parsed = parse("\(token) 阅读 #学习 #成长")
            XCTAssertEqual(parsed.recurrence?.frequency, frequency); XCTAssertEqual(parsed.title, "阅读")
            XCTAssertEqual(parsed.tags, ["学习", "成长"])
        }
        XCTAssertEqual(parse("每周一 复盘").dueDate, date("2026-12-14"))
        XCTAssertEqual(parse("明天 !高 #工作").title, "明天 !高 #工作")
        XCTAssertEqual(parse("  ordinary tomorrowland  ").title, "ordinary tomorrowland")
        XCTAssertEqual(parse("todayland #tag").title, "todayland")
    }
    func testInvalidDatesAndTimesRemainInTitle() {
        let parsed = parse("2026-02-30 25:99 写报告")
        XCTAssertNil(parsed.dueDate); XCTAssertEqual(parsed.title, "2026-02-30 25:99 写报告")
        XCTAssertNil(TaskDateParser.parse("2026-13-09")); XCTAssertNil(TaskDateParser.parse("2026-12-09 nonsense"))
        XCTAssertNil(TaskDateParser.parse("2026-12-09 24:00")); XCTAssertNil(TaskDateParser.parse("2026-12-09 09:99"))
    }
    func testMCPDateFormatsAndOffsets() {
        XCTAssertEqual(TaskDateParser.parse("2026-12-09T10:30:00+08:00")?.date, date("2026-12-09 10:30"))
        XCTAssertEqual(TaskDateParser.parse("2026-12-09T02:30:00Z")?.date, date("2026-12-09 10:30"))
        XCTAssertEqual(TaskDateParser.parse("2026-12-09T02:30:00.123Z")?.date.timeIntervalSince1970 ?? 0,
                       date("2026-12-09 10:30").timeIntervalSince1970 + 0.123, accuracy: 0.001)
    }
}
