import Foundation
import CryptoKit
import Darwin

public struct DataLocation: Equatable, Sendable {
    public var url: URL
    public var isICloud: Bool
    public var isOverride: Bool
    public static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DataLocation {
        let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if let path = environment["SWIFTTICK_DATA_DIR"], !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true).standardizedFileURL
            return DataLocation(url: url, isICloud: url.path.hasPrefix(cloud.path + "/"), isOverride: true)
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: cloud.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return DataLocation(url: cloud.appendingPathComponent("SwiftTick", isDirectory: true), isICloud: true, isOverride: false)
        }
        return DataLocation(url: home.appendingPathComponent("Library/Application Support/SwiftTick/Data", isDirectory: true), isICloud: false, isOverride: false)
    }
    public init(url: URL, isICloud: Bool = false, isOverride: Bool = true) {
        self.url = url.standardizedFileURL; self.isICloud = isICloud; self.isOverride = isOverride
    }
}

public protocol SyncRecord: Codable, Equatable, Sendable {
    var id: String { get }
    var updatedAt: Date { get }
    var deletedAt: Date? { get }
}
extension TaskItem: SyncRecord {}
extension TaskList: SyncRecord {}

public enum ConflictMerge {
    /// Deletes are permanent for an ID. A deterministic payload comparison breaks equal-clock ties on every device.
    public static func winner<T: SyncRecord>(_ a: T, _ b: T) -> T {
        if (a.deletedAt != nil) != (b.deletedAt != nil) { return a.deletedAt != nil ? a : b }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
        let left = (try? StoreJSON.encoder().encode(a)) ?? Data()
        let right = (try? StoreJSON.encoder().encode(b)) ?? Data()
        return left.lexicographicallyPrecedes(right) ? b : a
    }
}

/// One file per record, coordinated atomic access, and an advisory lock for local multi-process read/modify/write transactions.
/// The advisory lock is local serialization only; iCloud convergence uses LWW records and permanent tombstones.
public final class TaskRepository: @unchecked Sendable {
    public static let changeNotification = Notification.Name("com.personal.swifttick.storeDidChange")
    public let location: DataLocation
    public var rootURL: URL { location.url }
    public var tasksURL: URL { rootURL.appendingPathComponent("tasks", isDirectory: true) }
    public var listsURL: URL { rootURL.appendingPathComponent("lists", isDirectory: true) }
    private var tasks: [String: TaskItem] = [:]
    private var lists: [String: TaskList] = [:]
    private var warnings: [String] = []
    private let mutex = NSRecursiveLock()

    public init(location: DataLocation = .resolve()) throws {
        self.location = location
        try CoordinatedIO.write(at: rootURL, options: .forMerging) { root in
            try FileManager.default.createDirectory(at: root.appendingPathComponent("tasks"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("lists"), withIntermediateDirectories: true)
        }
    }
    public convenience init(directory: URL) throws { try self.init(location: DataLocation(url: directory)) }

    public func snapshot(includeDeleted: Bool = false) throws -> StoreSnapshot {
        try transaction {
            try refreshUnlocked()
            return snapshotUnlocked(includeDeleted: includeDeleted)
        }
    }
    public func getTask(id: String) throws -> TaskItem {
        try transaction { try refreshUnlocked(); return try taskUnlocked(id) }
    }

    @discardableResult public func createTask(_ task: TaskItem) throws -> TaskItem {
        try mutate {
            try refreshUnlocked()
            guard tasks[task.id] == nil else { throw StoreError.invalid("任务 ID 已存在") }
            var task = task
            try validateTask(&task)
            task.status = .open; task.deletedAt = nil; task.completedAt = nil
            task.updatedAt = timestamp(after: task.updatedAt)
            return try persist(task, in: tasksURL, cache: &tasks)
        }
    }

    @discardableResult public func updateTask(id: String, _ change: (inout TaskItem) throws -> Void) throws -> TaskItem {
        try mutate {
            try refreshUnlocked()
            let original = try taskUnlocked(id)
            var task = original
            try change(&task)
            task.id = original.id; task.createdAt = original.createdAt; task.deletedAt = nil
            if task.listId == original.listId && task.listId != "inbox" && (lists[task.listId] == nil || lists[task.listId]?.deletedAt != nil) {
                task.listId = "inbox"
            }
            if task.dueDate != original.dueDate {
                task.recurrence?.anchorDay = nil; task.recurrence?.anchorMonth = nil
            }
            try validateTask(&task)
            task.updatedAt = timestamp(after: original.updatedAt)
            if original.status == .open && task.status == .completed {
                task.status = .open
                return try completeUnlocked(task, reopen: false)
            }
            if original.status == .completed && task.status == .open { task.completedAt = nil }
            return try persist(task, in: tasksURL, cache: &tasks)
        }
    }

    @discardableResult public func completeTask(id: String, reopen: Bool = false) throws -> TaskItem {
        try mutate {
            try refreshUnlocked()
            return try completeUnlocked(taskUnlocked(id), reopen: reopen)
        }
    }

    @discardableResult public func deleteTask(id: String) throws -> TaskItem {
        try mutate {
            try refreshUnlocked()
            var task = try taskUnlocked(id)
            task.updatedAt = timestamp(after: task.updatedAt); task.deletedAt = task.updatedAt
            return try persist(task, in: tasksURL, cache: &tasks)
        }
    }

    @discardableResult public func createList(name: String, color: String = "#5B72F2", icon: String = "list.bullet") throws -> TaskList {
        try mutate {
            try refreshUnlocked()
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 120 else { throw StoreError.invalid("清单名称需要 1–120 个字符") }
            guard !snapshotUnlocked().lists.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                throw StoreError.invalid("清单名称已存在：\(name)")
            }
            guard Self.validColor(color) else { throw StoreError.invalid("颜色需要 #RRGGBB 格式") }
            let list = TaskList(name: name, color: color, icon: icon, sortOrder: Double(lists.count))
            return try persist(list, in: listsURL, cache: &lists)
        }
    }

    @discardableResult public func updateList(id: String, name: String, color: String? = nil) throws -> TaskList {
        try mutate {
            try refreshUnlocked()
            guard id != "inbox", var list = lists[id], list.deletedAt == nil else { throw StoreError.notFound(id) }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 120 else { throw StoreError.invalid("清单名称需要 1–120 个字符") }
            guard !snapshotUnlocked().lists.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) else {
                throw StoreError.invalid("清单名称已存在：\(trimmed)")
            }
            if let color { guard Self.validColor(color) else { throw StoreError.invalid("颜色需要 #RRGGBB 格式") }; list.color = color }
            list.name = trimmed; list.updatedAt = timestamp(after: list.updatedAt)
            return try persist(list, in: listsURL, cache: &lists)
        }
    }

    public func deleteList(id: String) throws {
        try mutate {
            try refreshUnlocked()
            guard id != "inbox", var list = lists[id], list.deletedAt == nil else { throw StoreError.notFound(id) }
            for var task in tasks.values.filter({ $0.listId == id && $0.deletedAt == nil }) {
                task.listId = "inbox"; task.updatedAt = timestamp(after: task.updatedAt)
                _ = try persist(task, in: tasksURL, cache: &tasks)
            }
            list.updatedAt = timestamp(after: list.updatedAt); list.deletedAt = list.updatedAt
            _ = try persist(list, in: listsURL, cache: &lists)
        }
    }

    /// Used by importers and conflict tests. Tombstones remain in the store indefinitely.
    public func merge(tasks incomingTasks: [TaskItem], lists incomingLists: [TaskList] = []) throws {
        try mutate {
            try refreshUnlocked()
            for task in incomingTasks {
                guard Self.safeId(task.id) else { throw StoreError.invalid("无效任务 ID") }
                let winner = tasks[task.id].map { ConflictMerge.winner($0, task) } ?? task
                _ = try persist(winner, in: tasksURL, cache: &tasks)
            }
            for list in incomingLists where list.id != "inbox" {
                guard Self.safeId(list.id) else { throw StoreError.invalid("无效清单 ID") }
                let winner = lists[list.id].map { ConflictMerge.winner($0, list) } ?? list
                _ = try persist(winner, in: listsURL, cache: &lists)
            }
        }
    }

    public static func validColor(_ value: String) -> Bool { value.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil }

    private func validateTask(_ task: inout TaskItem) throws {
        guard Self.safeId(task.id) else { throw StoreError.invalid("无效任务 ID") }
        task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.title.isEmpty, task.title.count <= 10_000 else { throw StoreError.invalid("待办标题需要 1–10000 个字符") }
        guard task.listId == "inbox" || lists[task.listId]?.deletedAt == nil && lists[task.listId] != nil else {
            throw StoreError.invalid("清单不存在：\(task.listId)")
        }
        if let recurrence = task.recurrence, !(1...1000).contains(recurrence.interval) { throw StoreError.invalid("重复间隔需要 1–1000") }
        var seen = Set<String>()
        task.tags = task.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        guard Set(task.subtasks.map(\.id)).count == task.subtasks.count,
              task.subtasks.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw StoreError.invalid("子任务 ID 必须唯一，标题不能为空")
        }
    }

    private func completeUnlocked(_ value: TaskItem, reopen: Bool) throws -> TaskItem {
        var task = value
        if reopen {
            guard task.status == .completed else { return task }
            task.status = .open; task.completedAt = nil
        } else {
            guard task.status == .open else { return task }
            let now = timestamp(after: task.updatedAt)
            if var rule = task.recurrence {
                if rule.frequency == .monthly || rule.frequency == .yearly {
                    rule.anchorDay = rule.anchorDay ?? Calendar.current.component(.day, from: task.dueDate ?? now)
                    rule.anchorMonth = rule.anchorMonth ?? Calendar.current.component(.month, from: task.dueDate ?? now)
                    task.recurrence = rule
                }
                var history = task
                // Concurrent completion of the same occurrence converges on one history ID.
                let key = task.id + ":" + (task.dueDate.map(StoreJSON.isoString) ?? "undated")
                let bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
                history.id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])).uuidString
                history.status = .completed; history.completedAt = now; history.updatedAt = now
                history.recurrence = nil; history.isPinned = false
                if let existing = tasks[history.id] { history = ConflictMerge.winner(existing, history) }
                _ = try persist(history, in: tasksURL, cache: &tasks)
                task.dueDate = RecurrenceEngine.nextDate(after: task.dueDate ?? now, rule: rule, now: now, isAllDay: task.isAllDay)
                task.subtasks = task.subtasks.map { var subtask = $0; subtask.isCompleted = false; return subtask }
            } else { task.status = .completed }
            task.completedAt = now
        }
        task.updatedAt = timestamp(after: task.updatedAt)
        return try persist(task, in: tasksURL, cache: &tasks)
    }

    private func taskUnlocked(_ id: String) throws -> TaskItem {
        guard let task = tasks[id], task.deletedAt == nil else { throw StoreError.notFound(id) }
        return task
    }
    private func snapshotUnlocked(includeDeleted: Bool = false) -> StoreSnapshot {
        StoreSnapshot(tasks: tasks.values.filter { includeDeleted || $0.deletedAt == nil },
                      lists: [.inbox] + lists.values.filter { includeDeleted || $0.deletedAt == nil }.sorted {
                          $0.sortOrder == $1.sortOrder ? $0.id < $1.id : $0.sortOrder < $1.sortOrder
                      }, warnings: warnings)
    }
    private func refreshUnlocked() throws {
        warnings = []
        tasks = try load(TaskItem.self, directory: tasksURL, cached: tasks)
        lists = try load(TaskList.self, directory: listsURL, cached: lists)
        lists.removeValue(forKey: "inbox")
    }
    private func load<T: SyncRecord>(_ type: T.Type, directory: URL, cached: [String: T]) throws -> [String: T] {
        var result = cached
        let urls: [URL] = try CoordinatedIO.read(at: directory) {
            try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isUbiquitousItemKey], options: [])
        }
        for url in urls {
            if url.pathExtension == "icloud" {
                let original = url.deletingLastPathComponent().appendingPathComponent(String(url.lastPathComponent.dropFirst().dropLast(7)))
                try? FileManager.default.startDownloadingUbiquitousItem(at: original)
                warnings.append("正在下载 iCloud 项目：\(original.lastPathComponent)")
                continue
            }
            guard url.pathExtension == "json" else { continue }
            do {
                let disk: T = try CoordinatedIO.read(at: url) { try StoreJSON.decoder().decode(T.self, from: Data(contentsOf: $0)) }
                guard Self.safeId(disk.id), disk.id == url.deletingPathExtension().lastPathComponent else {
                    throw StoreError.invalid("文件名与项目 ID 不一致")
                }
                var winner = result[disk.id].map { ConflictMerge.winner($0, disk) } ?? disk
                let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
                var resolved: [NSFileVersion] = []
                for version in versions {
                    do {
                        let incoming: T = try CoordinatedIO.read(at: version.url) { try StoreJSON.decoder().decode(T.self, from: Data(contentsOf: $0)) }
                        guard incoming.id == disk.id else { throw StoreError.invalid("冲突版本 ID 不一致") }
                        winner = ConflictMerge.winner(winner, incoming); resolved.append(version)
                    } catch { warnings.append("无法合并冲突 \(url.lastPathComponent)：\(error.localizedDescription)") }
                }
                if !samePayload(winner, disk) || !resolved.isEmpty {
                    winner = try persist(winner, in: directory, cache: &result)
                    resolved.forEach { $0.isResolved = true }
                }
                result[winner.id] = winner
            } catch { warnings.append("无法读取 \(url.lastPathComponent)：\(error.localizedDescription)") }
        }
        return result
    }
    private func samePayload<T: Encodable>(_ a: T, _ b: T) -> Bool {
        (try? StoreJSON.encoder().encode(a)) == (try? StoreJSON.encoder().encode(b))
    }
    private func persist<T: SyncRecord>(_ value: T, in directory: URL, cache: inout [String: T]) throws -> T {
        let data = try StoreJSON.encoder(pretty: true).encode(value)
        let url = directory.appendingPathComponent(value.id + ".json")
        try CoordinatedIO.write(at: url) { try data.write(to: $0, options: .atomic) }
        let canonical = try StoreJSON.decoder().decode(T.self, from: data)
        cache[value.id] = canonical
        return canonical
    }
    private static func safeId(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil }
    private func timestamp(after date: Date) -> Date {
        Date(timeIntervalSince1970: max(floor(Date().timeIntervalSince1970 * 1000) / 1000, date.timeIntervalSince1970 + 0.002))
    }
    private func transaction<T>(_ action: () throws -> T) throws -> T {
        mutex.lock(); defer { mutex.unlock() }
        let fd = Darwin.open(rootURL.appendingPathComponent(".store.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw StoreError.io("无法打开数据锁：\(String(cString: strerror(errno)))") }
        defer { Darwin.close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw StoreError.io("无法锁定数据目录") }
        }
        defer { flock(fd, LOCK_UN) }
        return try action()
    }
    private func mutate<T>(_ action: () throws -> T) throws -> T {
        defer {
            DistributedNotificationCenter.default().postNotificationName(Self.changeNotification, object: rootURL.path, userInfo: nil, deliverImmediately: true)
        }
        return try transaction(action)
    }
}

enum CoordinatedIO {
    static func read<T>(at url: URL, _ action: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { actual in
            result = Result { try action(actual) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw StoreError.io("文件协调读取失败：\(url.path)") }
        return try result.get()
    }
    static func write<T>(at url: URL, options: NSFileCoordinator.WritingOptions = [], _ action: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: url, options: options, error: &coordinationError) { actual in
            result = Result { try action(actual) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw StoreError.io("文件协调写入失败：\(url.path)") }
        return try result.get()
    }
}
