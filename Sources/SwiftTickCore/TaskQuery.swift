import Foundation

public enum TaskView: String, CaseIterable, Codable, Sendable {
    case today, inbox, upcoming, all, completed, overdue
    public var title: String {
        switch self {
        case .today: return "今天"
        case .inbox: return "收集箱"
        case .upcoming: return "最近 7 天"
        case .all: return "所有待办"
        case .completed: return "已完成"
        case .overdue: return "已过期"
        }
    }
    public var icon: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "tray"
        case .upcoming: return "calendar"
        case .all: return "square.stack.3d.up"
        case .completed: return "checkmark.circle"
        case .overdue: return "exclamationmark.circle"
        }
    }
}

public enum TaskSort: String, CaseIterable, Sendable {
    case smart, dueDate, priority, createdAt
    public var title: String {
        switch self {
        case .smart: return "智能排序"
        case .dueDate: return "截止时间"
        case .priority: return "优先级"
        case .createdAt: return "创建时间"
        }
    }
}

public struct TaskQuery: Sendable {
    public var view: TaskView
    public var listId: String?
    public var tag: String?
    public var priority: TaskPriority?
    public var search: String
    public var includeCompleted: Bool
    public var sort: TaskSort
    public var limit: Int?
    public init(view: TaskView = .all, listId: String? = nil, tag: String? = nil, priority: TaskPriority? = nil,
                search: String = "", includeCompleted: Bool = false, sort: TaskSort = .smart, limit: Int? = nil) {
        self.view = view; self.listId = listId; self.tag = tag; self.priority = priority; self.search = search
        self.includeCompleted = includeCompleted; self.sort = sort; self.limit = limit
    }
    public func apply(to snapshot: StoreSnapshot, now: Date = Date(), calendar: Calendar = .current) -> [TaskItem] {
        let start = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start)!
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: start)!
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = snapshot.tasks.filter { task in
            guard task.deletedAt == nil else { return false }
            if view == .completed {
                guard task.status == .completed else { return false }
            } else if !includeCompleted && task.status != .open { return false }
            if let listId, snapshot.effectiveListId(for: task) != listId { return false }
            if let tag, !task.tags.contains(where: { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame }) { return false }
            if let priority, task.priority != priority { return false }
            if !needle.isEmpty && !([task.title, task.notes] + task.tags + task.subtasks.map(\.title))
                .contains(where: { $0.localizedStandardContains(needle) }) { return false }
            switch view {
            case .today: return task.dueDate.map { $0 < tomorrow } ?? false
            case .upcoming: return task.dueDate.map { $0 < weekEnd } ?? false
            case .inbox: return snapshot.effectiveListId(for: task) == "inbox"
            case .overdue: return task.isOverdue(now: now, calendar: calendar)
            case .all, .completed: return true
            }
        }.sorted { a, b in
            if view == .completed, a.completedAt != b.completedAt { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
            if a.isPinned != b.isPinned { return a.isPinned }
            switch sort {
            case .smart:
                let aOverdue = a.isOverdue(now: now, calendar: calendar), bOverdue = b.isOverdue(now: now, calendar: calendar)
                if aOverdue != bOverdue { return aOverdue }
                if a.priority != b.priority { return a.priority.rawValue > b.priority.rawValue }
                if a.dueDate != b.dueDate { return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture) }
            case .dueDate:
                if a.dueDate != b.dueDate { return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture) }
            case .priority:
                if a.priority != b.priority { return a.priority.rawValue > b.priority.rawValue }
            case .createdAt:
                if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            }
            if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        return limit.map { Array(filtered.prefix(max(0, $0))) } ?? filtered
    }
}

public enum TaskSection: String, CaseIterable, Identifiable {
    case overdue = "已过期", today = "今天", upcoming = "即将到来", undated = "无日期", completed = "已完成"
    public var id: String { rawValue }
    public static func section(for task: TaskItem, now: Date = Date(), calendar: Calendar = .current) -> TaskSection {
        if task.status == .completed { return .completed }
        guard let due = task.dueDate else { return .undated }
        if task.isOverdue(now: now, calendar: calendar) { return .overdue }
        return calendar.isDate(due, inSameDayAs: now) ? .today : .upcoming
    }
}
