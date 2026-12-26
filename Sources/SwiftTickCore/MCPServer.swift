import Foundation
import CoreFoundation

/// Transport-independent JSON-RPC handler. The executable owns stdin/stdout framing.
public final class MCPServer {
    public let repository: TaskRepository
    public init(repository: TaskRepository) { self.repository = repository }

    public func handle(line: String) -> String? {
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: Data(line.utf8), options: [.fragmentsAllowed]) }
        catch { return serialize(rpcError(id: NSNull(), code: -32700, message: "Parse error")) }
        if let batch = object as? [Any] {
            if batch.isEmpty { return serialize(rpcError(id: NSNull(), code: -32600, message: "Invalid Request")) }
            let responses = batch.compactMap { handleObject($0) }
            return responses.isEmpty ? nil : serialize(responses)
        }
        return handleObject(object).map(serialize)
    }

    private func handleObject(_ object: Any) -> [String: Any]? {
        guard let request = object as? [String: Any], request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String, !method.isEmpty else {
            return rpcError(id: NSNull(), code: -32600, message: "Invalid Request")
        }
        let id = request["id"] ?? NSNull()
        let notification = request["id"] == nil
        if !(id is NSNull) && !(id is String) && !isNumber(id) {
            return rpcError(id: NSNull(), code: -32600, message: "Invalid request ID")
        }
        func response(_ result: Any) -> [String: Any]? { notification ? nil : ["jsonrpc": "2.0", "id": id, "result": result] }
        func failure(_ code: Int, _ message: String) -> [String: Any]? { notification ? nil : rpcError(id: id, code: code, message: message) }
        if let params = request["params"], !(params is [String: Any]) {
            return failure(-32602, "params must be an object")
        }
        let params = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let supported = ["2025-03-26", "2024-11-05"]
            let requested = params["protocolVersion"] as? String ?? "2024-11-05"
            return response(["protocolVersion": supported.contains(requested) ? requested : "2024-11-05",
                             "capabilities": ["tools": ["listChanged": false]],
                             "serverInfo": ["name": "swifttick", "version": "1.0.0"],
                             "instructions": "SwiftTick tasks live in the user's shared iCloud Drive folder. Today includes overdue tasks; deletes are permanent tombstones. Completing a recurring task advances its schedule and adds a completed history record."])
        case "notifications/initialized", "notifications/cancelled": return nil
        case "ping": return response([String: Any]())
        case "tools/list": return response(["tools": Self.tools])
        case "tools/call":
            guard let name = params["name"] as? String, let tool = Self.tools.first(where: { $0["name"] as? String == name }) else {
                return failure(-32602, "Unknown or missing tool name")
            }
            if let arguments = params["arguments"], !(arguments is [String: Any]) { return failure(-32602, "arguments must be an object") }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                if let schema = tool["inputSchema"] as? [String: Any], let properties = schema["properties"] as? [String: Any],
                   let unknown = arguments.keys.first(where: { properties[$0] == nil }) {
                    throw StoreError.invalid("Unknown argument: \(unknown)")
                }
                let result = try call(name, Params(arguments))
                let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
                return response(["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]], "isError": false])
            } catch {
                return response(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default: return failure(-32601, "Method not found: \(method)")
        }
    }

    private func call(_ name: String, _ params: Params) throws -> Any {
        switch name {
        case "list_tasks":
            let snapshot = try repository.snapshot()
            let viewText = try params.string("view") ?? "all"
            guard let view = TaskView(rawValue: viewText) else { throw StoreError.invalid("Invalid view: \(viewText)") }
            let list = try resolveList(params, snapshot: snapshot, createIfMissing: false)
            let priority = try params.priority()
            let limit = try params.integer("limit")
            if let limit, !(1...10_000).contains(limit) { throw StoreError.invalid("limit must be 1–10000") }
            let query = TaskQuery(view: view, listId: list, tag: try params.string("tag"), priority: priority,
                                  search: try params.string("query") ?? "", includeCompleted: try params.bool("include_completed") ?? false)
            let tasks = query.apply(to: snapshot)
            return ["tasks": try tasks.prefix(limit ?? tasks.count).map(json), "count": min(limit ?? tasks.count, tasks.count), "total": tasks.count,
                    "sync": syncInfo(snapshot)]
        case "get_task": return try json(repository.getTask(id: params.requiredString("id")))
        case "create_task":
            let title = try params.requiredString("title")
            let parsed = (try params.bool("parse_natural_language") ?? true) ? QuickAddParser().parse(title) : QuickAddResult(title: title)
            var task = parsed.task()
            let snapshot = try repository.snapshot()
            task.notes = try params.string("notes") ?? ""
            if let priority = try params.priority() { task.priority = priority }
            if let due = try params.date("due_date") { task.dueDate = due.date; task.isAllDay = due.isAllDay }
            if let allDay = try params.bool("is_all_day") { task.isAllDay = allDay }
            if params.contains("recurrence") { task.recurrence = try params.recurrence() }
            if let tags = try params.strings("tags") { task.tags = tags }
            task.subtasks = try params.subtasks("subtasks") ?? []
            task.isPinned = try params.bool("is_pinned") ?? false
            if let list = try resolveList(params, snapshot: snapshot, createIfMissing: true) { task.listId = list }
            else if let name = parsed.listName { task.listId = try listId(named: name, snapshot: snapshot, create: true) }
            return try json(repository.createTask(task))
        case "update_task":
            let id = try params.requiredString("id")
            let snapshot = try repository.snapshot()
            let list = try resolveList(params, snapshot: snapshot, createIfMissing: false)
            let title = try params.string("title"), notes = try params.string("notes"), priority = try params.priority()
            let due = try params.date("due_date"), clearDue = try params.bool("clear_due_date") ?? false
            let allDay = try params.bool("is_all_day"), tags = try params.strings("tags"), pin = try params.bool("is_pinned")
            let recurrence = try params.recurrence(), clearRecurrence = try params.bool("clear_recurrence") ?? false
            let statusText = try params.string("status")
            if let statusText, TaskStatus(rawValue: statusText) == nil { throw StoreError.invalid("status must be open or completed") }
            let additions = try params.subtasks("add_subtasks") ?? []
            let toggleId = try params.string("toggle_subtask_id"), toggleTitle = try params.string("toggle_subtask_title")
            let removeId = try params.string("remove_subtask_id")
            if clearDue && due != nil { throw StoreError.invalid("due_date and clear_due_date cannot be used together") }
            if clearRecurrence && recurrence != nil { throw StoreError.invalid("recurrence and clear_recurrence cannot be used together") }
            if toggleId != nil && toggleTitle != nil { throw StoreError.invalid("Choose toggle_subtask_id or toggle_subtask_title") }
            return try json(repository.updateTask(id: id) { task in
                if let title { task.title = title }; if let notes { task.notes = notes }
                if let list { task.listId = list }; if let priority { task.priority = priority }
                if let due { task.dueDate = due.date; task.isAllDay = due.isAllDay }; if clearDue { task.dueDate = nil }
                if let allDay { task.isAllDay = allDay }; if let tags { task.tags = tags }; if let pin { task.isPinned = pin }
                if let recurrence { task.recurrence = recurrence }; if clearRecurrence { task.recurrence = nil }
                if let statusText { task.status = TaskStatus(rawValue: statusText)! }
                let maxOrder = task.subtasks.map(\.sortOrder).max() ?? -1
                task.subtasks += additions.enumerated().map { index, subtask in var subtask = subtask; subtask.sortOrder = maxOrder + index + 1; return subtask }
                if let toggleId {
                    guard let index = task.subtasks.firstIndex(where: { $0.id == toggleId }) else { throw StoreError.notFound(toggleId) }
                    task.subtasks[index].isCompleted.toggle()
                }
                if let toggleTitle {
                    let matches = task.subtasks.indices.filter { task.subtasks[$0].title.localizedCaseInsensitiveCompare(toggleTitle) == .orderedSame }
                    guard matches.count == 1, let index = matches.first else { throw StoreError.invalid("Subtask title must match exactly one subtask; use its ID instead") }
                    task.subtasks[index].isCompleted.toggle()
                }
                if let removeId {
                    guard task.subtasks.contains(where: { $0.id == removeId }) else { throw StoreError.notFound(removeId) }
                    task.subtasks.removeAll { $0.id == removeId }
                }
            })
        case "complete_task": return try json(repository.completeTask(id: params.requiredString("id"), reopen: params.bool("reopen") ?? false))
        case "delete_task":
            let task = try repository.deleteTask(id: params.requiredString("id"))
            return ["id": task.id, "deleted": true, "deleted_at": task.deletedAt.map(StoreJSON.isoString) ?? ""]
        case "list_lists":
            let snapshot = try repository.snapshot()
            let lists = try snapshot.lists.map { list -> [String: Any] in
                var object = try json(list)
                object["open_count"] = snapshot.tasks.filter { snapshot.effectiveListId(for: $0) == list.id && $0.status == .open }.count
                object["completed_count"] = snapshot.tasks.filter { snapshot.effectiveListId(for: $0) == list.id && $0.status == .completed }.count
                return object
            }
            return ["lists": lists, "tags": snapshot.tags, "sync": syncInfo(snapshot)]
        case "create_list":
            return try json(repository.createList(name: params.requiredString("name"), color: params.string("color") ?? "#5B72F2", icon: params.string("icon") ?? "list.bullet"))
        default: throw StoreError.invalid("Unknown tool: \(name)")
        }
    }

    private func resolveList(_ params: Params, snapshot: StoreSnapshot, createIfMissing: Bool) throws -> String? {
        let id = try params.string("list_id"), name = try params.string("list_name")
        if let id {
            guard let list = snapshot.lists.first(where: { $0.id == id }) else { throw StoreError.notFound(id) }
            if let name, list.name.localizedCaseInsensitiveCompare(name) != .orderedSame { throw StoreError.invalid("list_id and list_name refer to different lists") }
            return id
        }
        return try name.map { try listId(named: $0, snapshot: snapshot, create: createIfMissing) }
    }
    private func listId(named name: String, snapshot: StoreSnapshot, create: Bool) throws -> String {
        if name.lowercased() == "inbox" || name == "收集箱" { return "inbox" }
        if let list = snapshot.lists.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return list.id }
        if create { return try repository.createList(name: name).id }
        throw StoreError.notFound("清单 \(name)")
    }
    private func syncInfo(_ snapshot: StoreSnapshot) -> [String: Any] {
        ["directory": repository.rootURL.path, "is_icloud": repository.location.isICloud, "open_count": snapshot.openCount,
         "today_badge_count": snapshot.todayBadgeCount(), "warnings": snapshot.warnings,
         "status": snapshot.warnings.isEmpty ? "local_files_ready" : "needs_attention"]
    }
    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: StoreJSON.encoder().encode(value)) as! [String: Any]
    }
    private func serialize(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}"
        }
        return String(decoding: data, as: UTF8.self)
    }
    private func rpcError(id: Any, code: Int, message: String) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]] }
}

private func isNumber(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) != CFBooleanGetTypeID()
}

private struct Params {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }
    func contains(_ key: String) -> Bool { values[key] != nil }
    func string(_ key: String) throws -> String? {
        guard let value = values[key] else { return nil }
        guard let value = value as? String else { throw StoreError.invalid("\(key) must be a string") }
        return value
    }
    func requiredString(_ key: String) throws -> String {
        guard let value = try string(key), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StoreError.invalid("\(key) is required and cannot be empty") }
        return value
    }
    func bool(_ key: String) throws -> Bool? {
        guard let value = values[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw StoreError.invalid("\(key) must be a boolean") }
        return number.boolValue
    }
    func integer(_ key: String) throws -> Int? {
        guard let value = values[key] else { return nil }
        guard isNumber(value), let number = value as? NSNumber, number.doubleValue.isFinite,
              number.doubleValue.rounded() == number.doubleValue, abs(number.doubleValue) < Double(Int.max) else { throw StoreError.invalid("\(key) must be an integer") }
        return number.intValue
    }
    func priority() throws -> TaskPriority? {
        guard let value = try integer("priority") else { return nil }
        guard let priority = TaskPriority(rawValue: value) else { throw StoreError.invalid("priority must be 0, 1, 2, or 3") }
        return priority
    }
    func strings(_ key: String) throws -> [String]? {
        guard let value = values[key] else { return nil }
        guard let value = value as? [String] else { throw StoreError.invalid("\(key) must be an array of strings") }
        return value
    }
    func date(_ key: String) throws -> ParsedTaskDate? {
        guard let text = try string(key) else { return nil }
        guard let date = TaskDateParser.parse(text) else { throw StoreError.invalid("Invalid \(key). Use today, tomorrow, YYYY-MM-DD, YYYY-MM-DD HH:mm, or ISO-8601.") }
        return date
    }
    func recurrence() throws -> RecurrenceRule? {
        guard let value = values["recurrence"] else { return nil }
        if let frequency = value as? String, let frequency = RecurrenceFrequency(rawValue: frequency) { return RecurrenceRule(frequency: frequency) }
        guard let object = value as? [String: Any], let frequencyText = object["frequency"] as? String,
              let frequency = RecurrenceFrequency(rawValue: frequencyText), Set(object.keys).isSubset(of: ["frequency", "interval"]) else {
            throw StoreError.invalid("recurrence requires a valid frequency and optional integer interval")
        }
        let interval = try Params(object).integer("interval") ?? 1
        guard (1...1000).contains(interval) else { throw StoreError.invalid("recurrence.interval must be 1–1000") }
        return RecurrenceRule(frequency: frequency, interval: interval)
    }
    func subtasks(_ key: String) throws -> [SubtaskItem]? {
        guard let value = values[key] else { return nil }
        guard let values = value as? [Any] else { throw StoreError.invalid("\(key) must be an array") }
        return try values.enumerated().map { index, value in
            if let title = value as? String {
                guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StoreError.invalid("Subtask title cannot be empty") }
                return SubtaskItem(title: title, sortOrder: index)
            }
            guard let object = value as? [String: Any], Set(object.keys).isSubset(of: ["title", "is_completed"]) else { throw StoreError.invalid("Subtasks must be strings or {title, is_completed} objects") }
            let params = Params(object)
            return try SubtaskItem(title: params.requiredString("title"), isCompleted: params.bool("is_completed") ?? false, sortOrder: index)
        }
    }
}

extension MCPServer {
    public static var tools: [[String: Any]] {
        func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
        func bool(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
        let priority: [String: Any] = ["type": "integer", "enum": [0, 1, 2, 3], "description": "0 none, 1 low, 2 medium, 3 high"]
        let recurrence: [String: Any] = ["oneOf": [
            ["type": "string", "enum": RecurrenceFrequency.allCases.map(\.rawValue)],
            ["type": "object", "properties": ["frequency": ["type": "string", "enum": RecurrenceFrequency.allCases.map(\.rawValue)],
                "interval": ["type": "integer", "minimum": 1, "maximum": 1000]], "required": ["frequency"], "additionalProperties": false]
        ]]
        let subtasks: [String: Any] = ["type": "array", "items": ["oneOf": [
            ["type": "string", "minLength": 1],
            ["type": "object", "properties": ["title": ["type": "string", "minLength": 1], "is_completed": ["type": "boolean"]], "required": ["title"], "additionalProperties": false]
        ]]]
        let tags: [String: Any] = ["type": "array", "items": ["type": "string"]]
        let date = string("today, tomorrow, YYYY-MM-DD, YYYY-MM-DD HH:mm (local timezone), or ISO-8601 with timezone")
        let listFields = ["list_id": string("List ID; inbox is built in"), "list_name": string("List name, case insensitive; create_task creates it if missing")]
        var create: [String: Any] = ["title": string("Task title; Chinese/English quick-add syntax by default"), "notes": string("Plain text or Markdown notes"),
            "priority": priority, "due_date": date, "is_all_day": bool("All-day deadline"), "recurrence": recurrence, "tags": tags,
            "subtasks": subtasks, "is_pinned": bool("Pin task"), "parse_natural_language": bool("Parse title tokens; defaults to true. Explicit fields override parsed values.")]
        create.merge(listFields) { a, _ in a }
        var update: [String: Any] = ["id": string("Task ID"), "title": string("Replacement title, literal text"), "notes": string("Replacement notes"), "priority": priority,
            "due_date": date, "clear_due_date": bool("Remove deadline"), "is_all_day": bool("All-day deadline"), "recurrence": recurrence,
            "clear_recurrence": bool("Remove recurrence"), "tags": tags, "is_pinned": bool("Pin task"), "status": ["type": "string", "enum": ["open", "completed"]],
            "add_subtasks": subtasks, "toggle_subtask_id": string("Toggle one subtask by ID"), "toggle_subtask_title": string("Toggle a uniquely named subtask"), "remove_subtask_id": string("Remove one subtask")]
        update.merge(listFields) { a, _ in a }
        var filter: [String: Any] = ["view": ["type": "string", "enum": TaskView.allCases.map(\.rawValue), "default": "all"],
            "tag": string("Filter tag"), "priority": priority, "query": string("Search title, notes, tags and subtasks"),
            "include_completed": bool("Include completed tasks in other views"), "limit": ["type": "integer", "minimum": 1, "maximum": 10000]]
        filter.merge(listFields) { a, _ in a }
        func tool(_ name: String, _ description: String, _ properties: [String: Any], _ required: [String] = [], readOnly: Bool = false, destructive: Bool = false) -> [String: Any] {
            ["name": name, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false],
             "annotations": ["readOnlyHint": readOnly, "destructiveHint": destructive, "openWorldHint": false]]
        }
        return [
            tool("list_tasks", "List/search tasks. today includes overdue; upcoming includes overdue and the next seven calendar days.", filter, readOnly: true),
            tool("get_task", "Get all fields of a task.", ["id": string("Task ID")], ["id"], readOnly: true),
            tool("create_task", "Create a task, optionally parsing natural-language metadata from its title.", create, ["title"]),
            tool("update_task", "Update specific fields. Completing a recurring task creates history and advances its schedule.", update, ["id"]),
            tool("complete_task", "Complete a task or reopen a completed task. Recurring tasks advance and reset subtasks.", ["id": string("Task ID"), "reopen": bool("Reopen instead of complete")], ["id"]),
            tool("delete_task", "Permanently soft-delete a task. A tombstone prevents resurrection during sync.", ["id": string("Task ID")], ["id"], destructive: true),
            tool("list_lists", "List Inbox and custom lists, open/completed counts, all tags, and sync directory information.", [:], readOnly: true),
            tool("create_list", "Create a colored task list.", ["name": string("Unique list name"), "color": string("#RRGGBB; defaults to #5B72F2"), "icon": string("SF Symbols name; defaults to list.bullet")], ["name"])
        ]
    }
}
