import Foundation
import XCTest
@testable import SwiftTickCore

final class RecurrenceTests: RepositoryTestCase {
    func testCompletionCreatesHistoryAndAdvancesWithSubtasksReset() throws {
        let due = Calendar.current.startOfDay(for: Date())
        let original = try repository.createTask(TaskItem(title: "每日阅读", priority: .medium, dueDate: due,
            recurrence: RecurrenceRule(frequency: .daily), subtasks: [SubtaskItem(title: "20 页", isCompleted: true)], isPinned: true))
        let next = try repository.completeTask(id: original.id)
        XCTAssertEqual(next.id, original.id); XCTAssertEqual(next.status, .open); XCTAssertNotNil(next.recurrence)
        XCTAssertEqual(next.dueDate, Calendar.current.date(byAdding: .day, value: 1, to: due))
        XCTAssertNotNil(next.completedAt); XCTAssertFalse(next.subtasks[0].isCompleted)
        let snapshot = try repository.snapshot()
        let history = try XCTUnwrap(snapshot.tasks.first { $0.id != original.id })
        XCTAssertEqual(history.status, .completed); XCTAssertNil(history.recurrence); XCTAssertNotNil(history.completedAt)
        XCTAssertTrue(history.subtasks[0].isCompleted); XCTAssertFalse(history.isPinned)
        XCTAssertEqual(snapshot.openCount, 1)
    }
    func testWeekdaysSkipWeekendAndIntervals() {
        let friday = date("2026-12-11 09:30")
        XCTAssertEqual(RecurrenceEngine.nextDate(after: friday, rule: RecurrenceRule(frequency: .weekdays), now: friday, isAllDay: false, calendar: calendar), date("2026-12-14 09:30"))
        XCTAssertEqual(RecurrenceEngine.nextDate(after: friday, rule: RecurrenceRule(frequency: .weekdays, interval: 2), now: friday, isAllDay: false, calendar: calendar), date("2026-12-15 09:30"))
    }
    func testMissedOccurrencesAdvanceBeyondNowAlongSchedule() {
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2026-12-01"), rule: RecurrenceRule(frequency: .daily, interval: 3), now: date("2026-12-09"), calendar: calendar), date("2026-12-10"))
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2026-12-01"), rule: RecurrenceRule(frequency: .weekly), now: date("2026-12-09"), calendar: calendar), date("2026-12-15"))
    }
    func testMonthEndAndLeapYearClamping() {
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2026-01-31"), rule: RecurrenceRule(frequency: .monthly), now: date("2026-02-28"), calendar: calendar), date("2026-03-31"))
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2024-02-29"), rule: RecurrenceRule(frequency: .yearly), now: date("2024-02-29"), calendar: calendar), date("2025-02-28"))
    }
    func testDailyKeepsWallTimeAcrossDST() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let before = TaskDateParser.parse("2026-03-07 09:30", calendar: cal)!.date
        let after = RecurrenceEngine.nextDate(after: before, rule: RecurrenceRule(frequency: .daily), now: before, isAllDay: false, calendar: cal)
        XCTAssertEqual(cal.component(.hour, from: after), 9)
        XCTAssertEqual(after.timeIntervalSince(before), 23 * 3600)
    }
    func testClampedMonthAndLeapSchedulesRetainOriginalAnchor() {
        let monthly = RecurrenceRule(frequency: .monthly, anchorDay: 31)
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2026-02-28"), rule: monthly, now: date("2026-02-28"), calendar: calendar), date("2026-03-31"))
        let yearly = RecurrenceRule(frequency: .yearly, anchorDay: 29, anchorMonth: 2)
        XCTAssertEqual(RecurrenceEngine.nextDate(after: date("2027-02-28"), rule: yearly, now: date("2027-02-28"), calendar: calendar), date("2028-02-29"))
    }
    func testMonthlyAnchorSurvivesCompletionAndRepositoryRestart() throws {
        let task = try repository.createTask(TaskItem(title: "月末结算", dueDate: date("2027-01-31"), recurrence: RecurrenceRule(frequency: .monthly)))
        let february = try repository.completeTask(id: task.id)
        XCTAssertEqual(february.dueDate, date("2027-02-28")); XCTAssertEqual(february.recurrence?.anchorDay, 31)
        let restarted = try TaskRepository(directory: directory)
        let march = try restarted.completeTask(id: task.id)
        XCTAssertEqual(march.dueDate, date("2027-03-31"))
    }
    func testStatusUpdateUsesRecurringCompletionAndReopenIsIdempotent() throws {
        let task = try repository.createTask(TaskItem(title: "repeat", recurrence: RecurrenceRule(frequency: .daily)))
        let next = try repository.updateTask(id: task.id) { $0.status = .completed }
        XCTAssertEqual(next.status, .open); XCTAssertNotNil(next.dueDate)
        XCTAssertEqual(try repository.completeTask(id: task.id, reopen: true), next)
        XCTAssertEqual(try repository.snapshot().tasks.count, 2)
    }
}
