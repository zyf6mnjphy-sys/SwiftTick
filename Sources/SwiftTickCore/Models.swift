import Foundation

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case open, completed
}

public enum TaskPriority: Int, Codable, CaseIterable, Sendable {
    case none = 0, low, medium, high
    public var title: String { ["无", "低", "中", "高"][rawValue] }
}

public enum RecurrenceFrequency: String, Codable, CaseIterable, Sendable {
    case daily, weekdays, weekly, monthly, yearly
    public var title: String {
        switch self {
        case .daily: return "每天"
        case .weekdays: return "工作日"
        case .weekly: return "每周"
        case .monthly: return "每月"
        case .yearly: return "每年"
        }
    }
}

public struct RecurrenceRule: Codable, Equatable, Sendable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    // Retain month-end/leap-day intent when an occurrence has to be clamped to a shorter month.
    public var anchorDay: Int?
    public var anchorMonth: Int?
    public init(frequency: RecurrenceFrequency, interval: Int = 1, anchorDay: Int? = nil, anchorMonth: Int? = nil) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.anchorDay = anchorDay; self.anchorMonth = anchorMonth
    }
}

public struct SubtaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var isCompleted: Bool
    public var sortOrder: Int
    public init(id: String = UUID().uuidString, title: String, isCompleted: Bool = false, sortOrder: Int = 0) {
        self.id = id; self.title = title; self.isCompleted = isCompleted; self.sortOrder = sortOrder
    }
}

public struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var listId: String
    public var status: TaskStatus
    public var priority: TaskPriority
    public var dueDate: Date?
    public var isAllDay: Bool
    public var recurrence: RecurrenceRule?
    public var tags: [String]
    public var subtasks: [SubtaskItem]
    public var isPinned: Bool
    public var sortOrder: Double
    public var createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?
    public var deletedAt: Date?

    public init(id: String = UUID().uuidString, title: String, notes: String = "", listId: String = "inbox",
                status: TaskStatus = .open, priority: TaskPriority = .none, dueDate: Date? = nil,
                isAllDay: Bool = true, recurrence: RecurrenceRule? = nil, tags: [String] = [],
                subtasks: [SubtaskItem] = [], isPinned: Bool = false, sortOrder: Double = 0,
                createdAt: Date = Date(), updatedAt: Date? = nil, completedAt: Date? = nil, deletedAt: Date? = nil) {
        self.id = id; self.title = title; self.notes = notes; self.listId = listId
        self.status = status; self.priority = priority; self.dueDate = dueDate; self.isAllDay = isAllDay
        self.recurrence = recurrence; self.tags = tags; self.subtasks = subtasks; self.isPinned = isPinned
        self.sortOrder = sortOrder; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
        self.completedAt = completedAt; self.deletedAt = deletedAt
    }

    public func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard status == .open, let dueDate else { return false }
        return isAllDay ? calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: now) : dueDate < now
    }
    public var subtaskProgress: String? {
        subtasks.isEmpty ? nil : "\(subtasks.filter(\.isCompleted).count)/\(subtasks.count)"
    }
}

public struct TaskList: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var color: String
    public var icon: String
    public var sortOrder: Double
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(id: String = UUID().uuidString, name: String, color: String = "#5B72F2", icon: String = "list.bullet",
                sortOrder: Double = 0, createdAt: Date = Date(), updatedAt: Date? = nil, deletedAt: Date? = nil) {
        self.id = id; self.name = name; self.color = color; self.icon = icon; self.sortOrder = sortOrder
        self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt; self.deletedAt = deletedAt
    }
    public static let inbox = TaskList(id: "inbox", name: "收集箱", color: "#5B72F2", icon: "tray", createdAt: Date(timeIntervalSince1970: 0))
}

public struct StoreSnapshot: Sendable {
    public var tasks: [TaskItem]
    public var lists: [TaskList]
    public var warnings: [String]
    public init(tasks: [TaskItem] = [], lists: [TaskList] = [.inbox], warnings: [String] = []) {
        self.tasks = tasks; self.lists = lists; self.warnings = warnings
    }
    public var openCount: Int { tasks.filter { $0.status == .open && $0.deletedAt == nil }.count }
    public var tags: [String] { Array(Set(tasks.filter { $0.deletedAt == nil }.flatMap(\.tags))).sorted() }
    public func effectiveListId(for task: TaskItem) -> String {
        lists.contains { $0.id == task.listId && $0.deletedAt == nil } ? task.listId : "inbox"
    }
    public func todayBadgeCount(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        return tasks.filter { $0.deletedAt == nil && $0.status == .open && ($0.dueDate.map { $0 < end } ?? false) }.count
    }
}

public enum StoreError: LocalizedError {
    case notFound(String), invalid(String), io(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let id): return "找不到项目：\(id)"
        case .invalid(let message), .io(let message): return message
        }
    }
}

public enum StoreJSON {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(isoString(date))
        }
        return encoder
    }
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = isoDate(value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(value)")
            }
            return date
        }
        return decoder
    }
    public static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
    public static func isoDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
