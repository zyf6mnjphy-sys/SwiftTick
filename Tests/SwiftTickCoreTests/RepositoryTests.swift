import Foundation
import XCTest
@testable import SwiftTickCore

final class RepositoryTests: RepositoryTestCase {
    func testCRUDPersistsAtomicPerItemFilesAndFractionalDates() throws {
        let list = try repository.createList(name: "工作", color: "#123456", icon: "briefcase")
        let task = try repository.createTask(TaskItem(title: "设计评审", listId: list.id, tags: ["工作", "工作", "#设计"]))
        XCTAssertEqual(task.tags, ["工作", "设计"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: repository.tasksURL.appendingPathComponent(task.id + ".json").path))
        let contents = try String(contentsOf: repository.tasksURL.appendingPathComponent(task.id + ".json"))
        XCTAssertNotNil(contents.range(of: "\\.\\d{3}Z", options: .regularExpression))
        let other = try TaskRepository(directory: directory)
        XCTAssertEqual(try other.getTask(id: task.id), task)
        let updated = try other.updateTask(id: task.id) { $0.title = "更新设计"; $0.priority = .high }
        XCTAssertGreaterThan(updated.updatedAt, task.updatedAt)
        XCTAssertEqual(try repository.getTask(id: task.id).title, "更新设计")
        let completed = try repository.completeTask(id: task.id)
        XCTAssertEqual(completed.status, .completed); XCTAssertNotNil(completed.completedAt)
        XCTAssertEqual(try repository.completeTask(id: task.id, reopen: true).status, .open)
        let deleted = try repository.deleteTask(id: task.id)
        XCTAssertNotNil(deleted.deletedAt)
        XCTAssertThrowsError(try repository.getTask(id: task.id))
        XCTAssertTrue(try repository.snapshot().tasks.isEmpty)
        XCTAssertEqual(try repository.snapshot(includeDeleted: true).tasks.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: repository.tasksURL.path), [task.id + ".json"])
    }

    func testPermanentTombstonesWinEvenOverFutureLiveVersions() throws {
        var task = try repository.createTask(TaskItem(title: "不会复活"))
        let tombstone = try repository.deleteTask(id: task.id)
        task.title = "stale resurrect"; task.updatedAt = Date().addingTimeInterval(10_000)
        try repository.merge(tasks: [task])
        XCTAssertEqual(try repository.snapshot(includeDeleted: true).tasks.first, tombstone)
        let restarted = try TaskRepository(directory: directory)
        try restarted.merge(tasks: [task])
        XCTAssertTrue(try restarted.snapshot().tasks.isEmpty)
    }

    func testLWWAndDeterministicEqualTimestampMerge() throws {
        let original = try repository.createTask(TaskItem(title: "original"))
        var newer = original; newer.updatedAt = original.updatedAt.addingTimeInterval(5); newer.notes = "new"
        try repository.merge(tasks: [newer, original])
        XCTAssertEqual(try repository.getTask(id: original.id).notes, "new")
        var tie = newer; tie.title = "equal clock"
        XCTAssertEqual(ConflictMerge.winner(newer, tie), ConflictMerge.winner(tie, newer))
        XCTAssertEqual(ConflictMerge.winner(newer, newer), newer)
    }

    func testRefreshRepairsStaleICloudReplacementUsingKnownTombstone() throws {
        let original = try repository.createTask(TaskItem(title: "deleted remotely"))
        _ = try repository.deleteTask(id: original.id)
        let url = repository.tasksURL.appendingPathComponent(original.id + ".json")
        try CoordinatedIO.write(at: url) { try StoreJSON.encoder().encode(original).write(to: $0, options: .atomic) }
        XCTAssertTrue(try repository.snapshot().tasks.isEmpty)
        let restarted = try TaskRepository(directory: directory)
        XCTAssertTrue(try restarted.snapshot().tasks.isEmpty)
    }

    func testCustomListRenameDeletionMovesTasksToVirtualInbox() throws {
        let list = try repository.createList(name: "旅行")
        let task = try repository.createTask(TaskItem(title: "机票", listId: list.id))
        XCTAssertEqual(try repository.updateList(id: list.id, name: "出游").name, "出游")
        XCTAssertThrowsError(try repository.createList(name: "收集箱"))
        try repository.deleteList(id: list.id)
        XCTAssertEqual(try repository.getTask(id: task.id).listId, "inbox")
        XCTAssertEqual(try repository.snapshot().lists, [.inbox])
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.listsURL.appendingPathComponent("inbox.json").path))
        XCTAssertThrowsError(try repository.deleteList(id: "inbox"))
        let snapshot = StoreSnapshot(tasks: [TaskItem(title: "stale list", listId: list.id)])
        XCTAssertEqual(TaskQuery(view: .inbox).apply(to: snapshot).count, 1)
        let late = TaskItem(title: "Late iCloud arrival", listId: list.id)
        try repository.merge(tasks: [late])
        XCTAssertEqual(try repository.updateTask(id: late.id) { $0.notes = "Still editable in Inbox" }.listId, "inbox")
    }

    func testInvalidWritesAndMalformedFilesDoNotLoseValidItems() throws {
        let valid = try repository.createTask(TaskItem(title: "keep me"))
        XCTAssertThrowsError(try repository.createTask(TaskItem(id: "../../escape", title: "bad")))
        XCTAssertThrowsError(try repository.createTask(TaskItem(title: "  ")))
        XCTAssertThrowsError(try repository.updateTask(id: valid.id) { $0.title = "" })
        XCTAssertThrowsError(try repository.createList(name: "", color: "red"))
        XCTAssertThrowsError(try repository.createTask(TaskItem(title: "bad list", listId: "missing")))
        let corrupt = repository.tasksURL.appendingPathComponent("broken.json")
        try CoordinatedIO.write(at: corrupt) { try Data("{broken".utf8).write(to: $0, options: .atomic) }
        let snapshot = try repository.snapshot()
        XCTAssertEqual(snapshot.tasks.map(\.id), [valid.id]); XCTAssertEqual(snapshot.warnings.count, 1)
        XCTAssertEqual(try Data(contentsOf: corrupt), Data("{broken".utf8))
    }

    func testSeparateRepositoriesSerializeConcurrentReadModifyWrite() throws {
        let task = try repository.createTask(TaskItem(title: "concurrent", notes: ""))
        let repos = try (0..<4).map { _ in try TaskRepository(directory: directory) }
        let lock = NSLock(); var failures: [Error] = []
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            do { _ = try repos[index % repos.count].updateTask(id: task.id) { $0.subtasks.append(SubtaskItem(title: "s\(index)")) } }
            catch { lock.lock(); failures.append(error); lock.unlock() }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        XCTAssertEqual(try repository.getTask(id: task.id).subtasks.count, 24)
    }

    func testDataLocationResolutionOrder() throws {
        let fakeHome = directory.appendingPathComponent("home")
        let cloud = fakeHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        let fallback = DataLocation.resolve(environment: [:], home: fakeHome)
        XCTAssertFalse(fallback.isICloud); XCTAssertTrue(fallback.url.path.hasSuffix("Library/Application Support/SwiftTick/Data"))
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        XCTAssertEqual(DataLocation.resolve(environment: [:], home: fakeHome).url, cloud.appendingPathComponent("SwiftTick", isDirectory: true))
        XCTAssertTrue(DataLocation.resolve(environment: [:], home: fakeHome).isICloud)
        let override = DataLocation.resolve(environment: ["SWIFTTICK_DATA_DIR": directory.path], home: fakeHome)
        XCTAssertEqual(override.url, directory.standardizedFileURL); XCTAssertTrue(override.isOverride); XCTAssertFalse(override.isICloud)
    }

    func testMutationPostsDistributedRefreshNotification() throws {
        let changed = expectation(description: "Distributed store change")
        let storePath = repository.rootURL.path
        let center = DistributedNotificationCenter.default()
        let token = center.addObserver(forName: TaskRepository.changeNotification, object: nil, queue: .main) { note in
            if note.object as? String == storePath { changed.fulfill() }
        }
        defer { center.removeObserver(token) }
        _ = try repository.createTask(TaskItem(title: "Notify the app"))
        wait(for: [changed], timeout: 3)
    }
}
