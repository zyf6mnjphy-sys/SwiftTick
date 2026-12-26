import AppKit
import SwiftTickCore

if CommandLine.arguments.contains("--status") {
    do {
        let repository = try TaskRepository()
        let snapshot = try repository.snapshot()
        let status: [String: Any] = ["name": "SwiftTick", "version": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0", "storage_path": repository.rootURL.path,
            "is_icloud": repository.location.isICloud, "open_count": snapshot.openCount, "today_badge_count": snapshot.todayBadgeCount(),
            "completed_count": snapshot.tasks.filter { $0.status == .completed }.count, "list_count": snapshot.lists.count,
            "warnings": snapshot.warnings]
        let data = try JSONSerialization.data(withJSONObject: status, options: [.sortedKeys, .withoutEscapingSlashes])
        FileHandle.standardOutput.write(data + Data([10]))
    } catch {
        FileHandle.standardError.write(Data("SwiftTick: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
