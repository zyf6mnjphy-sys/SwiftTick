# SwiftTick

**Windows 10/11 x64** · [下载 Windows 版](https://github.com/zyf6mnjphy-sys/SwiftTick/releases?q=windows-) · [构建记录](https://github.com/zyf6mnjphy-sys/SwiftTick/actions/workflows/windows-release.yml)

解压 SwiftTick-windows-x64.zip 后双击 Install.cmd，安装到当前用户。需要 .NET Framework 4.8。主窗口或托盘面板按 Ctrl+Shift+U 手动检查更新。运行中每日匿名检查，确认后核对 GitHub 资产大小与 SHA-256，退出、安装并重启。请先保存工作并等待任务结束。安装包未做 Authenticode 签名。

**SwiftTick · macOS**　[下载 Apple Silicon 版](https://github.com/zyf6mnjphy-sys/SwiftTick/releases/latest) · [检查更新与发布说明](MacUpdates.md) · [自动构建](https://github.com/zyf6mnjphy-sys/SwiftTick/actions/workflows/mac-release.yml)

A small native macOS task manager: an independent menu bar item, a dense 348 pt quick panel, and a three-pane task window. macOS 14+, Apple Silicon or Intel. No ToolHub integration, account service, web view, package dependencies, or cloud API keys.

```sh
swift test
./build.sh
```

The build generates a crisp icon, compiles both release executables, signs with the pinned identity (`MAC_TOOLS_SIGN_IDENTITY` or ToolHub’s `SigningIdentitySHA1`), the installed Apple signer or a unique Apple identity, verifies the bundle, installs `/Applications/SwiftTick.app`, and launches it. A previous installation is retained in ignored `dist/SwiftTick.previous.app` until the next build.

Click the menu bar checkmark to add or edit tasks. Its compact count includes open tasks due today and overdue; an orange dot flags overdue tasks. Right-click for the main window, quick add, data folder, login launch, or quit. Escape and outside clicks dismiss the borderless panel. The main window supports smart views, colored lists, tag filters, search, sorting, dates, priorities, recurrence, subtasks, pins, and Markdown/plain-text notes. Settings has sync details and a copyable MCP configuration. Login launch uses `~/Library/LaunchAgents/com.personal.swifttick.plist`.

Quick add understands Chinese and English dates, time, priorities, tags, lists, and recurrence:

```text
明天 18:00 提交周报 !高 #工作 @公司
Buy milk tomorrow 9:30 !2 #home
每个工作日 阅读 20 分钟 #学习
下周一 设计评审
```

`@清单名` selects a list, creating it when necessary. In Today, a task without an explicit date defaults to today. Explicit MCP fields override parsed metadata. Set `parse_natural_language: false` for literal titles.

## iCloud Drive

Data directory resolution:

1. `SWIFTTICK_DATA_DIR`, if set.
2. `~/Library/Mobile Documents/com~apple~CloudDocs/SwiftTick/`, if iCloud Drive exists.
3. `~/Library/Application Support/SwiftTick/Data/` otherwise.

Records live in `tasks/<id>.json` and `lists/<id>.json`, with coordinated atomic access and fractional ISO-8601 dates. Inbox (`inbox` / 收集箱) is virtual. A local advisory lock serializes app/MCP read-modify-write operations. Distributed notifications, directory events, and a file presenter trigger a debounced GUI refresh. A low-frequency refresh also handles wake and date boundaries.

Concurrent edits to the **same task** use last-writer-wins (`updatedAt`) with a deterministic tie break. A deleted ID is permanently tombstoned and cannot be revived by an older live record, even with a skewed clock. Tombstones must be retained. Unresolved iCloud conflict versions are merged before being marked resolved. Corrupt files remain untouched and appear as sync warnings. Tasks pointing to a deleted list display in Inbox.

iCloud Drive, not the app, transfers the files between Macs. “已同步” means local files have been refreshed and saved; it is not a receipt from another device. Enable iCloud Drive under the same Apple account on each Mac. This app uses folder sync and needs no CloudKit entitlement. Real multi-device delivery depends on iCloud availability.

Completing a recurring task creates a completed, non-recurring history copy, advances the original along its calendar schedule beyond today/current time, and resets its subtasks. Local wall time survives daylight-saving transitions. Completion history IDs are deterministic per occurrence to merge concurrent completions.

## MCP

The bundled server uses [standard MCP stdio framing](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/main/docs/specification/2025-03-26/basic/transports.mdx): one JSON-RPC 2.0 message per line, stdout for responses only, stderr for diagnostics. It supports protocol versions `2025-03-26` and `2024-11-05` and exits cleanly at EOF.

For clients accepting `mcpServers` JSON (including Claude and Antigravity):

```json
{
  "mcpServers": {
    "swifttick": {
      "command": "/Applications/SwiftTick.app/Contents/MacOS/swifttick-mcp",
      "args": []
    }
  }
}
```

For a Codex TOML configuration, the equivalent server block is:

```toml
[mcp_servers.swifttick]
command = "/Applications/SwiftTick.app/Contents/MacOS/swifttick-mcp"
```

The build does not change any agent configuration files. Restart the MCP client after adding a server. In tests, give the server `SWIFTTICK_DATA_DIR=/path/to/isolated-folder`; omit it for the app's default iCloud store.

| Tool | Purpose |
| --- | --- |
| `list_tasks` | Smart view, list, tag, priority, text and completion filters; limit |
| `get_task` | Full task including subtasks and metadata |
| `create_task` | Natural-language or literal title plus explicit fields |
| `update_task` | Edit fields, dates, recurrence, status, tags and subtasks |
| `complete_task` | Complete or reopen; advance recurring schedules |
| `delete_task` | Permanent soft-delete tombstone |
| `list_lists` | Inbox/custom lists, counts, tags and sync information |
| `create_list` | Create a list with a hex color and SF Symbol |

Call `tools/list` for the full schemas. Dates accept `today`, `tomorrow`, `YYYY-MM-DD`, `YYYY-MM-DD HH:mm` (local), or ISO-8601 with a timezone. Priority is an integer from 0 to 3. Recurrence is a frequency string or `{ "frequency": "weekly", "interval": 2 }`. Subtasks are strings or `{ "title": "...", "is_completed": false }` objects. Tool failures return `isError: true`; protocol failures return JSON-RPC errors.

```sh
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"example","version":"1"}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_tasks","arguments":{"view":"today"}}}' \
  | /Applications/SwiftTick.app/Contents/MacOS/swifttick-mcp

/Applications/SwiftTick.app/Contents/MacOS/SwiftTick --status
python3 Scripts/verify_mcp.py
```

`--status` prints JSON without opening UI or taking the single-instance lock. `--show-main` opens the main window on launch. The app stays in the menu bar when windows close.

## Source layout

`SwiftTickCore` holds models, storage/merge, quick add, recurrence, queries, and JSON-RPC handling. `SwiftTick` is AppKit + SwiftUI. `SwiftTickMCP` is a Foundation-only executable; it links no AppKit UI. Unit and subprocess tests use isolated temporary stores. `Scripts/verify_mcp.py` exercises the installed release server in an isolated directory and checks default storage without creating default-store tasks.

## Windows x64

Windows 10/11 with .NET Framework 4.8. No third-party packages or administrator access are needed.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\install.ps1 -Launch
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\test-mcp.ps1
```

The installer builds and runs isolated core and window tests. Use `windows\build.ps1 -Test` to test without installation. Run the separate MCP test above to check real stdio pipes, UTF-8 input and concurrent writes by five processes. The installer creates a Start menu shortcut. Uninstall through Windows Settings or `windows\uninstall.ps1`. Task data is retained.

- The dark three-pane window shows smart views and lists on the left, searchable tasks and quick add in the center, and an overview or the selected task on the right. Use Ctrl+N to add, Ctrl+F to search, Space to complete or reopen, and F5 to refresh. Tags, sorting and live quick-add parsing work together with the active view. Closing the window keeps the app in the system tray. Use its menu to quit.
- Select a task to pin it, change its deadline or check subtasks. Double-click a task to edit its notes, tags, priority, calendar date, time or recurrence. Double-click a subtask title in the editor to rename it. **设置与 MCP** shows the data location, loading warnings and a button to copy your client configuration.
- Hover over the tray icon for a breakdown of open tasks, today's completions and the next timed deadline. The preview omits titles, notes, list names and data paths. Click either mouse button to open the task panel. Choose **今天**, **收集箱**, **近 7 天**, **全部** or **已完成**. Click the circle to complete or reopen a task, or expand the row to check subtasks, pin it, change its deadline or open the editor. **快速添加** accepts the same quick-add syntax as the main window. On **今天**, new tasks without a date default to today.
- Running the executable without arguments or with `--panel` opens the panel. ToolHub's app name does the same. The Start menu shortcut, ToolHub's arrow and `--show` open the full window. In the panel, Tab or arrow keys move between actions, Enter selects and Escape closes.
- The default store is `%LOCALAPPDATA%\SwiftTick\Data`. To share Mac records, set `SWIFTTICK_DATA_DIR` to the **locally available** SwiftTick directory in your sync client for both the app and MCP, then restart them. The app uses the Mac task/list JSON schema, UTC millisecond timestamps, recurrence history IDs and permanent tombstones. A Windows mutex serializes local app/MCP changes. Cloud delivery and conflict copies are managed by your sync client. Windows cannot coordinate native Apple file versions. Avoid simultaneous edits to the same item on different machines. Back up the folder before first sharing.
- Windows checks for local changes every five seconds. Corrupt records are skipped and reported. The Windows editor creates lists and edits tasks. List rename/removal is unavailable.
- The MCP command is `%LOCALAPPDATA%\Programs\SwiftTick\SwiftTick.exe` with `["--mcp"]` and supports the eight tools above. Use the full expanded path in the client. `--status` outputs JSON when piped, `--add` focuses quick add, and `--tray` starts in the background. No client configuration is modified.
