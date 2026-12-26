#!/usr/bin/env python3
"""Verify the installed release over real stdio pipes. Never creates default-store tasks."""
import concurrent.futures
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile


APP = Path("/Applications/SwiftTick.app/Contents/MacOS/SwiftTick")
SERVER = APP.with_name("swifttick-mcp")
transcript = []


class Client:
    def __init__(self, directory):
        env = dict(os.environ, SWIFTTICK_DATA_DIR=str(directory))
        self.process = subprocess.Popen([str(SERVER)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.PIPE, text=True, bufsize=1, env=env)
        self.next_id = 0

    def write(self, text):
        self.process.stdin.write(text)
        self.process.stdin.flush()

    def request(self, method, params=None):
        self.next_id += 1
        request = {"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params or {}}
        self.write(json.dumps(request, ensure_ascii=False) + "\n")
        if not select.select([self.process.stdout], [], [], 10)[0]:
            raise AssertionError(f"Server timed out: {method}")
        line = self.process.stdout.readline()
        response = json.loads(line)
        assert response["jsonrpc"] == "2.0" and response["id"] == self.next_id, response
        transcript.append({"request": request, "response": response})
        return response

    def tool(self, name, arguments=None, error=False):
        response = self.request("tools/call", {"name": name, "arguments": arguments or {}})
        result = response["result"]
        assert result.get("isError", False) is error, result
        assert result["content"][0]["type"] == "text", result
        return result["content"][0]["text"] if error else json.loads(result["content"][0]["text"])

    def close(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            self.process.wait(timeout=10)
        stderr = self.process.stderr.read()
        assert self.process.returncode == 0, stderr
        assert stderr == "", stderr
        assert self.process.stdout.read() == "", "Unexpected stdout after responses"


def default_status():
    env = dict(os.environ)
    env.pop("SWIFTTICK_DATA_DIR", None)
    return json.loads(subprocess.check_output([str(APP), "--status"], env=env, text=True, timeout=10))


def main():
    before = default_status()
    cloud = Path.home() / "Library/Mobile Documents/com~apple~CloudDocs"
    expected = cloud / "SwiftTick" if cloud.is_dir() else Path.home() / "Library/Application Support/SwiftTick/Data"
    assert before["storage_path"] == str(expected), before
    assert before["is_icloud"] is cloud.is_dir(), before
    with tempfile.TemporaryDirectory(prefix="SwiftTick-Release-E2E-") as directory:
        client = Client(directory)
        try:
            result = client.request("initialize", {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "e2e", "version": "1"}})["result"]
            assert result["protocolVersion"] == "2025-03-26"
            assert result["capabilities"] == {"tools": {"listChanged": False}}
            client.write('\n  \n{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
            assert client.request("ping")["result"] == {}
            assert len(client.request("tools/list")["result"]["tools"]) == 8
            task_list = client.tool("create_list", {"name": "Release 验证", "color": "#4466DD", "icon": "briefcase"})
            task = client.tool("create_task", {"title": "今天 18:00 Release 验证 !高 #E2E", "list_id": task_list["id"],
                                               "subtasks": ["校对", "发布"], "notes": "真实 stdio，隔离存储"})
            assert task["title"] == "Release 验证" and task["priority"] == 3
            assert task["isAllDay"] is False
            task_id = task["id"]
            listed = client.tool("list_tasks", {"view": "today", "list_name": "Release 验证", "tag": "E2E", "query": "验证"})
            assert listed["count"] == 1 and listed["sync"]["directory"] == directory
            updated = client.tool("update_task", {"id": task_id, "title": "Release 已更新", "priority": 2,
                                                   "due_date": "tomorrow", "toggle_subtask_title": "校对", "is_pinned": True})
            assert updated["title"] == "Release 已更新" and updated["subtasks"][0]["isCompleted"] is True
            assert client.tool("get_task", {"id": task_id})["isPinned"] is True
            assert client.tool("complete_task", {"id": task_id})["status"] == "completed"
            assert client.tool("list_tasks", {"view": "completed"})["count"] == 1
            assert client.tool("complete_task", {"id": task_id, "reopen": True})["status"] == "open"
            lists = client.tool("list_lists")
            assert len(lists["lists"]) == 2 and lists["tags"] == ["E2E"]
            # Independent processes must preserve concurrent changes to the same task.
            def add_subtask(index):
                other = Client(directory)
                try:
                    other.tool("update_task", {"id": task_id, "add_subtasks": [f"parallel-{index}"]})
                finally:
                    other.close()
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
                list(executor.map(add_subtask, range(12)))
            assert len(client.tool("get_task", {"id": task_id})["subtasks"]) == 14
            recurring = client.tool("create_task", {"title": "每日回顾", "due_date": "today", "recurrence": {"frequency": "daily", "interval": 1}, "subtasks": [{"title": "检查", "is_completed": True}]})
            next_task = client.tool("complete_task", {"id": recurring["id"]})
            assert next_task["status"] == "open" and next_task["dueDate"] > recurring["dueDate"]
            assert next_task["subtasks"][0]["isCompleted"] is False
            history = client.tool("list_tasks", {"view": "completed"})["tasks"]
            assert len(history) == 1 and "recurrence" not in history[0]
            client.tool("get_task", {"id": "missing"}, error=True)
            client.tool("create_task", {"title": "Invalid", "priority": True}, error=True)
            assert client.request("unknown")["error"]["code"] == -32601
            for item in client.tool("list_tasks", {"include_completed": True})["tasks"]:
                assert client.tool("delete_task", {"id": item["id"]})["deleted"] is True
            assert client.tool("list_tasks", {"include_completed": True})["count"] == 0
            assert len(list((Path(directory) / "tasks").glob("*.json"))) == 3
        finally:
            client.close()
    after = default_status()
    assert before == after, (before, after)
    output = Path(__file__).resolve().parent.parent / "dist/verification"
    output.mkdir(parents=True, exist_ok=True)
    (output / "release-mcp-transcript.json").write_text(json.dumps(transcript, ensure_ascii=False, indent=2) + "\n")
    summary = {"result": "PASS", "rpc_calls": len(transcript), "concurrent_process_updates": 12,
               "default_status": after, "default_store_unchanged": True, "isolated_store_removed": True}
    (output / "release-e2e.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
