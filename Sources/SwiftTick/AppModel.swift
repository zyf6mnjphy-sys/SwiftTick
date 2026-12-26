import AppKit
import SwiftUI
import SwiftTickCore
import Darwin

enum NavigationItem: Hashable {
    case smart(TaskView), list(String), tag(String)
}

@MainActor final class AppModel: ObservableObject {
    @Published var snapshot = StoreSnapshot()
    @Published var navigation: NavigationItem = .smart(.today)
    @Published var selectedTaskId: String?
    @Published var search = ""
    @Published var sort: TaskSort = .smart
    @Published var errorMessage: String?
    @Published var lastRefresh: Date?
    @Published var isRefreshing = false
    @Published var now = Date()
    let repository: TaskRepository
    let launchAtLogin = LaunchAtLogin()
    var openMainWindow: (() -> Void)?
    var openSettings: (() -> Void)?
    var focusQuickAdd: (() -> Void)?
    var editorCommits: [String: () -> Void] = [:]
    private let worker = DispatchQueue(label: "com.personal.swifttick.store", qos: .userInitiated)
    private var observation: StoreObservation?
    private var timer: Timer?
    private var refreshRequested = false

    init(repository: TaskRepository) {
        self.repository = repository
        observation = StoreObservation(repository: repository) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date(); self?.refresh() }
        }
        refresh()
    }

    var title: String {
        switch navigation {
        case .smart(let view): return view.title
        case .list(let id): return snapshot.lists.first { $0.id == id }?.name ?? "收集箱"
        case .tag(let tag): return "#" + tag
        }
    }
    var query: TaskQuery {
        switch navigation {
        case .smart(let view): return TaskQuery(view: view, search: search, sort: sort)
        case .list(let id): return TaskQuery(listId: id, search: search, sort: sort)
        case .tag(let tag): return TaskQuery(tag: tag, search: search, sort: sort)
        }
    }
    var filteredTasks: [TaskItem] { query.apply(to: snapshot, now: now) }
    var selectedTask: TaskItem? { snapshot.tasks.first { $0.id == selectedTaskId } }
    var todayCount: Int { snapshot.todayBadgeCount(now: now) }
    var hasOverdue: Bool { snapshot.tasks.contains { $0.isOverdue(now: now) } }
    var syncLabel: String { repository.location.isICloud ? "iCloud" : "本地" }
    var syncDescription: String {
        if !snapshot.warnings.isEmpty { return "同步需留意 · \(snapshot.warnings.count) 项提示" }
        return repository.location.isICloud ? "iCloud 已同步" : "本地已保存"
    }
    func count(_ view: TaskView) -> Int { TaskQuery(view: view).apply(to: snapshot, now: now).count }
    func list(for task: TaskItem) -> TaskList { snapshot.lists.first { $0.id == snapshot.effectiveListId(for: task) } ?? .inbox }

    func refresh() {
        guard !isRefreshing else { refreshRequested = true; return }
        isRefreshing = true
        worker.async { [weak self, repository] in
            let result = Result { try repository.snapshot() }
            DispatchQueue.main.async { self?.accept(result) }
        }
    }
    private func accept(_ result: Result<StoreSnapshot, Error>) {
        isRefreshing = false
        now = Date()
        switch result {
        case .success(let snapshot):
            self.snapshot = snapshot; lastRefresh = Date()
            if let id = selectedTaskId, !snapshot.tasks.contains(where: { $0.id == id }) { selectedTaskId = nil }
            if case .list(let id) = navigation, !snapshot.lists.contains(where: { $0.id == id }) { navigation = .smart(.inbox) }
        case .failure(let error): errorMessage = error.localizedDescription
        }
        if refreshRequested { refreshRequested = false; refresh() }
    }
    func perform(_ mutation: @escaping (TaskRepository) throws -> Void, completion: (() -> Void)? = nil) {
        worker.async { [weak self, repository] in
            let result = Result { try mutation(repository); return try repository.snapshot() }
            DispatchQueue.main.async { self?.accept(result); if case .success = result { completion?() } }
        }
    }
    func flushEditors(completion: @escaping () -> Void) {
        Array(editorCommits.values).forEach { $0() }
        worker.async { DispatchQueue.main.async(execute: completion) }
    }
    func modify(_ task: TaskItem, _ change: @escaping (inout TaskItem) -> Void) {
        perform { repository in _ = try repository.updateTask(id: task.id, change) }
    }
    func complete(_ task: TaskItem) {
        perform { repository in _ = try repository.completeTask(id: task.id, reopen: task.status == .completed) }
    }
    func delete(_ task: TaskItem) { perform { repository in _ = try repository.deleteTask(id: task.id) } }
    func quickAdd(_ input: String, context: NavigationItem? = nil, select: Bool = false) {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let parsed = QuickAddParser().parse(input)
        let context = context ?? navigation
        let newId = UUID().uuidString
        perform({ repository in
            let snapshot = try repository.snapshot()
            var task = parsed.task()
            task.id = newId
            if let name = parsed.listName {
                if let list = snapshot.lists.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || name.lowercased() == "inbox" && $0.id == "inbox" }) {
                    task.listId = list.id
                } else { task.listId = try repository.createList(name: name).id }
            } else if case .list(let id) = context { task.listId = id }
            if case .tag(let tag) = context, !task.tags.contains(tag) { task.tags.append(tag) }
            if case .smart(.today) = context, task.dueDate == nil { task.dueDate = Calendar.current.startOfDay(for: Date()) }
            _ = try repository.createTask(task)
        }, completion: { [weak self] in if select { self?.selectedTaskId = newId } })
    }
    func setDue(_ task: TaskItem, days: Int?) {
        let due = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: now)) }
        modify(task) { $0.dueDate = due; $0.isAllDay = true }
    }
    func addSubtask(_ task: TaskItem, title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        modify(task) { $0.subtasks.append(SubtaskItem(title: title, sortOrder: ($0.subtasks.map(\.sortOrder).max() ?? -1) + 1)) }
    }
    func revealData() { NSWorkspace.shared.open(repository.rootURL) }
    func showTask(_ task: TaskItem) { selectedTaskId = task.id; openMainWindow?() }
}

/// Directory sources catch atomic replacement. NSFilePresenter also catches coordinated in-place iCloud edits.
final class StoreObservation: NSObject, NSFilePresenter {
    var presentedItemURL: URL? { repository.rootURL }
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .utility; return queue
    }()
    private let repository: TaskRepository
    private let onChange: () -> Void
    private let queue = DispatchQueue(label: "com.personal.swifttick.watch", qos: .utility)
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounce: DispatchWorkItem?
    private var token: NSObjectProtocol?

    init(repository: TaskRepository, onChange: @escaping () -> Void) {
        self.repository = repository; self.onChange = onChange
        super.init()
        NSFileCoordinator.addFilePresenter(self)
        token = DistributedNotificationCenter.default().addObserver(forName: TaskRepository.changeNotification, object: nil, queue: nil) { [weak self] note in
            guard let self, note.object as? String == self.repository.rootURL.path else { return }
            self.schedule()
        }
        queue.async { [weak self] in self?.watch() }
    }
    deinit {
        if let token { DistributedNotificationCenter.default().removeObserver(token) }
        NSFileCoordinator.removeFilePresenter(self)
        debounce?.cancel(); sources.forEach { $0.cancel() }
    }
    func presentedItemDidChange() { schedule() }
    func presentedSubitemDidChange(at url: URL) { schedule() }
    func presentedSubitemDidAppear(at url: URL) { schedule() }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { schedule() }
    private func schedule() {
        queue.async { [weak self] in
            guard let self else { return }
            self.debounce?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.onChange() }
            self.debounce = work
            self.queue.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }
    private func watch() {
        sources.forEach { $0.cancel() }; sources = []
        for url in [repository.rootURL, repository.tasksURL, repository.listsURL] {
            let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib, .extend, .revoke], queue: queue)
            source.setEventHandler { [weak self, weak source] in
                self?.schedule()
                if let flags = source?.data, !flags.intersection([.rename, .delete, .revoke]).isEmpty {
                    self?.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.watch() }
                }
            }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume(); sources.append(source)
        }
    }
}

final class LaunchAtLogin {
    private let label = "com.personal.swifttick"
    var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    var isEnabled: Bool { FileManager.default.fileExists(atPath: url.path) }
    func setEnabled(_ enabled: Bool) throws {
        let domain = "gui/\(getuid())"
        if enabled {
            let executable = Bundle.main.executableURL?.path ?? "/Applications/SwiftTick.app/Contents/MacOS/SwiftTick"
            let plist: [String: Any] = ["Label": label, "ProgramArguments": [executable, "--background"], "RunAtLoad": true, "ProcessType": "Interactive"]
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url, options: .atomic)
            _ = run(["bootstrap", domain, url.path])
            // Bootstrap can launch a duplicate, which immediately exits through the single-instance lock.
        } else {
            if isEnabled { try FileManager.default.removeItem(at: url) }
            // bootout would terminate this app when it was launched by launchd. Disable the next login without interrupting work.
            _ = run(["disable", "\(domain)/\(label)"])
        }
        if enabled { _ = run(["enable", "\(domain)/\(label)"]) }
    }
    private func run(_ arguments: [String]) -> Int32 {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/launchctl"); process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus } catch { return -1 }
    }
}
