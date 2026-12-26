import Foundation
import XCTest
@testable import SwiftTickCore

final class MCPTests: RepositoryTestCase {
    var server: MCPServer { MCPServer(repository: repository) }
    func rpc(_ method: String, params: [String: Any] = [:], id: Any = 1) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let response = try XCTUnwrap(server.handle(line: String(decoding: data, as: UTF8.self)))
        return try JSONSerialization.jsonObject(with: Data(response.utf8)) as! [String: Any]
    }
    func call(_ name: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        let response = try rpc("tools/call", params: ["name": name, "arguments": arguments])
        return try XCTUnwrap(response["result"] as? [String: Any])
    }
    func payload(_ result: [String: Any]) throws -> [String: Any] {
        XCTAssertEqual(result["isError"] as? Bool, false, "\(result)")
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        return try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    }
    func testProtocolNegotiationNotificationsAndSchemas() throws {
        for version in ["2025-03-26", "2024-11-05", "unknown"] {
            let response = try rpc("initialize", params: ["protocolVersion": version])
            let result = try XCTUnwrap(response["result"] as? [String: Any])
            XCTAssertEqual(result["protocolVersion"] as? String, version == "unknown" ? "2024-11-05" : version)
            XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "swifttick")
        }
        XCTAssertNil(server.handle(line: "")); XCTAssertNil(server.handle(line: "  \r"))
        XCTAssertNil(server.handle(line: "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"))
        XCTAssertNotNil(try rpc("ping", id: "string-id")["result"])
        let result = try XCTUnwrap(try rpc("tools/list")["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 8); XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }).count, 8)
        for tool in tools {
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["type"] as? String, "object"); XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
            XCTAssertNotNil(schema["properties"] as? [String: Any])
        }
    }
    func testFullToolLifecycle() throws {
        let list = try payload(call("create_list", ["name": "工作", "color": "#123ABC", "icon": "briefcase"]))
        let listId = try XCTUnwrap(list["id"] as? String)
        let created = try payload(call("create_task", ["title": "明天 18:00 提交周报 !高 #工作", "list_name": "工作", "notes": "Markdown **notes**", "subtasks": ["写大纲", "校对"], "is_pinned": true]))
        let id = try XCTUnwrap(created["id"] as? String)
        XCTAssertEqual(created["title"] as? String, "提交周报"); XCTAssertEqual(created["priority"] as? Int, 3)
        XCTAssertEqual(created["listId"] as? String, listId); XCTAssertNotNil(created["dueDate"])
        let found = try payload(call("list_tasks", ["list_id": listId, "tag": "工作", "query": "周报", "priority": 3, "limit": 1]))
        XCTAssertEqual(found["count"] as? Int, 1)
        let updated = try payload(call("update_task", ["id": id, "title": "周报 v2", "due_date": "2027-01-01 09:30", "priority": 1, "toggle_subtask_title": "写大纲", "add_subtasks": [["title": "发布", "is_completed": false]]]))
        XCTAssertEqual(updated["title"] as? String, "周报 v2")
        let subtasks = try XCTUnwrap(updated["subtasks"] as? [[String: Any]])
        XCTAssertEqual(subtasks.count, 3); XCTAssertEqual(subtasks[0]["isCompleted"] as? Bool, true)
        _ = try payload(call("update_task", ["id": id, "clear_due_date": true, "tags": ["更新"], "remove_subtask_id": subtasks[2]["id"]!]))
        XCTAssertNil(try payload(call("get_task", ["id": id]))["dueDate"])
        XCTAssertEqual(try payload(call("complete_task", ["id": id]))["status"] as? String, "completed")
        XCTAssertEqual(try payload(call("list_tasks", ["view": "completed"]))["count"] as? Int, 1)
        XCTAssertEqual(try payload(call("complete_task", ["id": id, "reopen": true]))["status"] as? String, "open")
        let lists = try payload(call("list_lists"))
        XCTAssertEqual((lists["lists"] as? [Any])?.count, 2); XCTAssertEqual(lists["tags"] as? [String], ["更新"])
        XCTAssertEqual(try payload(call("delete_task", ["id": id]))["deleted"] as? Bool, true)
        XCTAssertEqual(try payload(call("list_tasks"))["count"] as? Int, 0)
    }
    func testRecurrenceAndNaturalLanguageOverrides() throws {
        let created = try payload(call("create_task", ["title": "每天 阅读 !高", "priority": 1, "due_date": "today", "recurrence": ["frequency": "weekdays", "interval": 2]]))
        let id = created["id"] as! String
        XCTAssertEqual(created["priority"] as? Int, 1)
        XCTAssertEqual((created["recurrence"] as? [String: Any])?["frequency"] as? String, "weekdays")
        let next = try payload(call("complete_task", ["id": id]))
        XCTAssertEqual(next["status"] as? String, "open")
        XCTAssertEqual(try payload(call("list_tasks", ["view": "completed"]))["count"] as? Int, 1)
        let cleared = try payload(call("update_task", ["id": id, "clear_recurrence": true]))
        XCTAssertNil(cleared["recurrence"])
        let literal = try payload(call("create_task", ["title": "tomorrow !high #literal", "parse_natural_language": false]))
        XCTAssertEqual(literal["title"] as? String, "tomorrow !high #literal"); XCTAssertNil(literal["dueDate"])
    }
    func testToolValidationAndJSONRPCErrors() throws {
        let invalid: [(String, [String: Any])] = [
            ("get_task", [:]), ("get_task", ["id": "missing"]), ("create_task", ["title": " "]),
            ("create_task", ["title": "test", "priority": true]), ("create_task", ["title": "test", "priority": 4]),
            ("create_task", ["title": "test", "is_all_day": 1]), ("create_task", ["title": "test", "due_date": "2026-02-30", "list_name": "Must not be created"]),
            ("create_task", ["title": "test", "recurrence": ["frequency": "daily", "interval": 0]]),
            ("create_task", ["title": "test", "tags": "bad"]), ("create_task", ["title": "test", "subtasks": [1]]),
            ("create_task", ["title": "test", "oops": true]), ("list_tasks", ["view": "bad"]),
            ("list_tasks", ["limit": -1]), ("list_tasks", ["limit": 1.5]), ("create_list", ["name": "test", "color": "red"])
        ]
        for (name, arguments) in invalid { XCTAssertEqual(try call(name, arguments)["isError"] as? Bool, true, "\(name) \(arguments)") }
        XCTAssertTrue(try repository.snapshot().tasks.isEmpty)
        XCTAssertEqual(try repository.snapshot().lists, [.inbox])
        XCTAssertEqual((try rpc("nonexistent")["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((try rpc("tools/call", params: ["name": "bad"])["error"] as? [String: Any])?["code"] as? Int, -32602)
        let badJSON = server.handle(line: "{nope")!
        XCTAssertEqual(((try JSONSerialization.jsonObject(with: Data(badJSON.utf8)) as? [String: Any])?["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertNotNil(server.handle(line: "[]")); XCTAssertNotNil(server.handle(line: "false"))
        XCTAssertNil(server.handle(line: "{\"jsonrpc\":\"2.0\",\"method\":\"unknown\"}"))
    }

    func testRealStdioExecutableProtocolAndEOF() throws {
        let client = try StdioClient(directory: directory)
        defer { client.stop() }
        let initialized = try client.request("initialize", ["protocolVersion": "2025-03-26"])
        XCTAssertEqual((initialized["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-03-26")
        try client.write("\n  \n{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n")
        let tools = try client.request("tools/list")
        XCTAssertEqual(((tools["result"] as? [String: Any])?["tools"] as? [Any])?.count, 8)
        let list = try payload(client.tool("create_list", ["name": "Stdio"]))
        let created = try payload(client.tool("create_task", ["title": "today stdio !3 #e2e", "list_id": list["id"]!]))
        let id = created["id"] as! String
        XCTAssertEqual(try payload(client.tool("list_tasks", ["view": "today"]))["count"] as? Int, 1)
        _ = try payload(client.tool("update_task", ["id": id, "notes": "updated through stdio"]))
        _ = try payload(client.tool("complete_task", ["id": id]))
        _ = try payload(client.tool("delete_task", ["id": id]))
        XCTAssertEqual(try client.tool("get_task", ["id": id])["isError"] as? Bool, true)
        try client.finish()
        XCTAssertEqual(client.process.terminationStatus, 0)
        XCTAssertEqual(client.stderr.fileHandleForReading.readDataToEndOfFile(), Data())
    }
}

private final class StdioClient {
    let process = Process()
    let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
    var nextId = 0
    init(directory: URL) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [root.appendingPathComponent(".build/debug/swifttick-mcp"), root.appendingPathComponent(".build/out/Products/Debug/swifttick-mcp")]
        process.executableURL = try XCTUnwrap(candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) })
        var environment = ProcessInfo.processInfo.environment; environment["SWIFTTICK_DATA_DIR"] = directory.path
        process.environment = environment; process.standardInput = stdin; process.standardOutput = stdout; process.standardError = stderr
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak process] in if process?.isRunning == true { process?.terminate() } }
    }
    func write(_ value: String) throws { try stdin.fileHandleForWriting.write(contentsOf: Data(value.utf8)) }
    func request(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        nextId += 1
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": nextId, "method": method, "params": params])
        try write(String(decoding: data, as: UTF8.self) + "\n")
        var line = Data()
        while let byte = try stdout.fileHandleForReading.read(upToCount: 1), !byte.isEmpty {
            if byte == Data([10]) { break }; line.append(byte)
        }
        let response = try JSONSerialization.jsonObject(with: line) as! [String: Any]
        XCTAssertEqual(response["id"] as? Int, nextId); return response
    }
    func tool(_ name: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        try XCTUnwrap(request("tools/call", ["name": name, "arguments": arguments])["result"] as? [String: Any])
    }
    func finish() throws { try stdin.fileHandleForWriting.close(); process.waitUntilExit() }
    func stop() { if process.isRunning { process.terminate(); process.waitUntilExit() } }
}
