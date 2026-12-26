import XCTest
@testable import SwiftTickCore

final class QueryTests: RepositoryTestCase {
    func testViewsCountsFiltersAndSorting() {
        let now = date("2026-12-09 10:00")
        let overdue = TaskItem(title: "逾期", dueDate: date("2026-12-08"), tags: ["工作"])
        let today = TaskItem(title: "今天", listId: "work", priority: .high, dueDate: date("2026-12-09 18:00"), isAllDay: false)
        let future = TaskItem(title: "下周", dueDate: date("2026-12-16"))
        let soon = TaskItem(title: "soon", notes: "search me", dueDate: date("2026-12-15"))
        let undated = TaskItem(title: "无日期", subtasks: [SubtaskItem(title: "needle")], isPinned: true)
        let done = TaskItem(title: "已完成", status: .completed, completedAt: now)
        let snapshot = StoreSnapshot(tasks: [overdue, today, future, soon, undated, done], lists: [.inbox, TaskList(id: "work", name: "工作")])
        func apply(_ query: TaskQuery) -> [TaskItem] { query.apply(to: snapshot, now: now, calendar: calendar) }
        XCTAssertEqual(snapshot.todayBadgeCount(now: now, calendar: calendar), 2)
        XCTAssertEqual(apply(TaskQuery(view: .today)).count, 2)
        XCTAssertEqual(apply(TaskQuery(view: .overdue)).map(\.id), [overdue.id])
        XCTAssertEqual(apply(TaskQuery(view: .upcoming)).count, 3)
        XCTAssertEqual(apply(TaskQuery(view: .completed)).map(\.id), [done.id])
        XCTAssertEqual(apply(TaskQuery()).count, 5); XCTAssertEqual(apply(TaskQuery(includeCompleted: true)).count, 6)
        XCTAssertEqual(apply(TaskQuery(listId: "work")).map(\.id), [today.id])
        XCTAssertEqual(apply(TaskQuery(tag: "工作")).map(\.id), [overdue.id])
        XCTAssertEqual(apply(TaskQuery(priority: .high)).map(\.id), [today.id])
        XCTAssertEqual(apply(TaskQuery(search: "SEARCH ME")).map(\.id), [soon.id])
        XCTAssertEqual(apply(TaskQuery(search: "needle")).map(\.id), [undated.id])
        XCTAssertEqual(apply(TaskQuery()).first?.id, undated.id)
        XCTAssertEqual(apply(TaskQuery(limit: 2)).count, 2)
        XCTAssertEqual(apply(TaskQuery(sort: .dueDate))[1].id, overdue.id)
        XCTAssertEqual(apply(TaskQuery(sort: .priority))[1].id, today.id)
        XCTAssertEqual(TaskSection.section(for: today, now: now, calendar: calendar), .today)
        XCTAssertEqual(TaskSection.section(for: overdue, now: now, calendar: calendar), .overdue)
    }
    func testTimedOverdueAndAllDayBoundary() {
        let now = date("2026-12-09 10:00")
        XCTAssertTrue(TaskItem(title: "timed", dueDate: date("2026-12-09 09:00"), isAllDay: false).isOverdue(now: now, calendar: calendar))
        XCTAssertFalse(TaskItem(title: "all day", dueDate: date("2026-12-09")).isOverdue(now: now, calendar: calendar))
        XCTAssertFalse(TaskItem(title: "done", status: .completed, dueDate: date("2026-12-01")).isOverdue(now: now, calendar: calendar))
    }
}
