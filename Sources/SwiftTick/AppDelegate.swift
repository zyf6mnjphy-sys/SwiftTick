import AppKit
import SwiftUI
import Combine
import SwiftTickCore
import Darwin

final class InstanceGuard {
    private let fd: Int32
    let acquired: Bool
    init() throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SwiftTick")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fd = Darwin.open(directory.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw StoreError.io("无法创建应用锁") }
        acquired = flock(fd, LOCK_EX | LOCK_NB) == 0
    }
    deinit { if acquired { flock(fd, LOCK_UN) }; Darwin.close(fd) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var instance: InstanceGuard?
    private var model: AppModel!
    private var statusItem: NSStatusItem!
    private var panel: MenuBarPanel?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var appearanceObservation: NSKeyValueObservation?
    private var subscriptions = Set<AnyCancellable>()
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var statusDrawingKey = ""
    private var statusTooltipKey = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            instance = try InstanceGuard()
            guard instance?.acquired == true else {
                if !CommandLine.arguments.contains("--background") {
                    DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.personal.swifttick.activate"), object: nil, userInfo: nil, deliverImmediately: true)
                }
                NSApp.terminate(nil); return
            }
            model = AppModel(repository: try TaskRepository())
        } catch {
            let alert = NSAlert(); alert.messageText = "SwiftTick 无法打开数据目录"; alert.informativeText = error.localizedDescription
            alert.runModal(); NSApp.terminate(nil); return
        }
        installMainMenu()
        MacUpdater.shared.start()
        model.openMainWindow = { [weak self] in self?.showMainWindow() }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.focusQuickAdd = { [weak self] in self?.showPanel() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self; button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityIdentifier("swifttick.status")
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue?.bestMatch(from: [.aqua, .darkAqua]) != change.newValue?.bestMatch(from: [.aqua, .darkAqua]) else { return }
                Task { @MainActor in self?.updateStatus() }
            }
        }
        model.$snapshot.combineLatest(model.$now).sink { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateStatus() }
        }.store(in: &subscriptions)
        activationObserver = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.personal.swifttick.activate"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.showMainWindow() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.refresh() }
        }
        updateStatus()
        if CommandLine.arguments.contains("--show-main") { showMainWindow() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        model.flushEditors { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showMainWindow(); return true }
    func applicationWillTerminate(_ notification: Notification) {
        removeMonitors()
        if let activationObserver { DistributedNotificationCenter.default().removeObserver(activationObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }

    private func installMainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 SwiftTick", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(MacUpdater.shared.menuItem())
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "设置…", action: #selector(settingsAction), keyEquivalent: ","); settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 SwiftTick", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; menu.addItem(appItem)
        let editItem = NSMenuItem(); let edit = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", Selector(("undo:")), "z"), ("重做", Selector(("redo:")), "Z"),
                                     ("剪切", #selector(NSText.cut(_:)), "x"), ("拷贝", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        editItem.submenu = edit; menu.addItem(editItem)
        let windowItem = NSMenuItem(); let windowMenu = NSMenu(title: "窗口")
        let main = windowMenu.addItem(withTitle: "打开主窗口", action: #selector(mainAction), keyEquivalent: "1"); main.target = self
        let quick = windowMenu.addItem(withTitle: "快速新建待办", action: #selector(quickAddAction), keyEquivalent: "n"); quick.target = self
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu; menu.addItem(windowItem)
        NSApp.mainMenu = menu
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            hidePanel()
            let menu = NSMenu(); menu.delegate = self
            func item(_ title: String, _ action: Selector, _ image: String) -> NSMenuItem {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self
                item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil); menu.addItem(item); return item
            }
            _ = item("打开主窗口", #selector(mainAction), "macwindow")
            _ = item("快速新建待办", #selector(quickAddAction), "plus")
            menu.addItem(.separator())
            _ = item("在 Finder 打开 \(model.syncLabel) 目录", #selector(revealAction), "folder")
            let login = item("开机自启", #selector(loginAction), "sunrise"); login.state = model.launchAtLogin.isEnabled ? .on : .off
            _ = item("设置…", #selector(settingsAction), "gearshape")
            menu.addItem(MacUpdater.shared.menuItem())
            menu.addItem(.separator()); _ = item("退出 SwiftTick", #selector(quitAction), "power")
            statusItem.menu = menu; statusItem.button?.performClick(nil)
        } else if panel?.isVisible == true { hidePanel() } else { showPanel() }
    }
    func menuDidClose(_ menu: NSMenu) { statusItem.menu = nil }
    @objc private func mainAction() { showMainWindow() }
    @objc private func quickAddAction() { showPanel() }
    @objc private func revealAction() { model.revealData() }
    @objc private func settingsAction() { showSettings() }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func loginAction() {
        do { try model.launchAtLogin.setEnabled(!model.launchAtLogin.isEnabled); model.objectWillChange.send() }
        catch { model.errorMessage = error.localizedDescription }
    }

    private func updateStatus() {
        guard let button = statusItem?.button else { return }
        let count = model.todayCount
        let appearance = button.effectiveAppearance
        let tooltipKey = "\(count):\(model.snapshot.openCount)"
        if statusTooltipKey != tooltipKey {
            statusTooltipKey = tooltipKey
            button.toolTip = "SwiftTick · 今天及逾期 \(count) 项 · 共 \(model.snapshot.openCount) 项未完成"
            button.setAccessibilityLabel("SwiftTick，今天 \(count) 项待办")
            button.setAccessibilityValue(String(count))
        }
        // macOS redraws status-item replicants with temporary appearances. Reassigning the same
        // image during every appearance callback starts a redraw loop; templates need no redraw.
        let drawingKey = count == 0 ? "empty" : "\(count):\(model.hasOverdue):\(appearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? "")"
        guard statusDrawingKey != drawingKey else { return }
        statusDrawingKey = drawingKey
        if count == 0 {
            statusItem.length = NSStatusItem.squareLength
            let image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "SwiftTick")?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            image?.isTemplate = true; button.image = image
        } else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            let text = count > 999 ? "999+" : String(count)
            let textSize = (text as NSString).size(withAttributes: [.font: font])
            let width = 14 + 3 + ceil(textSize.width) + (model.hasOverdue ? 7 : 0)
            statusItem.length = width + 12
            let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
                appearance.performAsCurrentDrawingAppearance {
                    let symbol = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
                    symbol?.isTemplate = false
                    let symbolRect = NSRect(x: 0, y: 2, width: 14, height: 14)
                    symbol?.draw(in: symbolRect)
                    NSColor.labelColor.setFill(); symbolRect.fill(using: .sourceAtop)
                    (text as NSString).draw(at: NSPoint(x: 17, y: (18 - textSize.height) / 2), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
                    if self.model.hasOverdue {
                        NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: NSRect(x: width - 4, y: 7, width: 4, height: 4)).fill()
                    }
                }
                return true
            }
            button.image = image
        }
        button.title = ""
    }

    private func showPanel() {
        if panel == nil {
            let panel = MenuBarPanel()
            let root = MenuPanelView(model: model, onHeight: { [weak self] height in self?.resizePanel(height: height) })
            let host = NSHostingView(rootView: root)
            host.translatesAutoresizingMaskIntoConstraints = false
            let effect = NSVisualEffectView(); effect.material = .popover; effect.blendingMode = .behindWindow; effect.state = .active
            effect.wantsLayer = true; effect.layer?.cornerRadius = 12; effect.layer?.masksToBounds = true
            effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor; effect.layer?.borderWidth = 0.5
            effect.addSubview(host)
            NSLayoutConstraint.activate([host.topAnchor.constraint(equalTo: effect.topAnchor), host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
                                         host.leadingAnchor.constraint(equalTo: effect.leadingAnchor), host.trailingAnchor.constraint(equalTo: effect.trailingAnchor)])
            panel.contentView = effect; panel.setContentSize(NSSize(width: 348, height: 380)); panel.onEscape = { [weak self] in self?.hidePanel() }
            self.panel = panel
        }
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        installMonitors()
        // SwiftUI can mount before the nonactivating panel becomes key. Focus on the next
        // run-loop turn, after it has a field editor, including on subsequent presentations.
        DispatchQueue.main.async { NotificationCenter.default.post(name: .swiftTickFocusQuickAdd, object: nil) }
        model.refresh()
    }
    private func resizePanel(height: CGFloat) {
        guard let panel, height.isFinite, height > 0 else { return }
        let available = (statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        panel.setContentSize(NSSize(width: 348, height: min(ceil(height), available - 12)))
        positionPanel()
    }
    private func positionPanel() {
        guard let panel, let buttonWindow = statusItem.button?.window, let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let anchor = buttonWindow.frame
        let visible = screen.visibleFrame
        let x = min(max(anchor.midX - 174, visible.minX + 5), visible.maxX - 348 - 5)
        let y = max(visible.minY + 5, min(anchor.minY - 5 - panel.frame.height, visible.maxY - panel.frame.height))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
    private func hidePanel() { panel?.orderOut(nil); removeMonitors() }
    private func installMonitors() {
        removeMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53 { self.hidePanel(); return nil }
            if event.type != .keyDown && event.window !== self.panel && event.window !== self.statusItem.button?.window { self.hidePanel() }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hidePanel() }
        }
    }
    private func removeMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
    }
    private func showMainWindow() {
        hidePanel()
        if mainWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "SwiftTick"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
            window.toolbar = NSToolbar(identifier: "SwiftTick.Main"); window.toolbarStyle = .unified
            window.contentMinSize = NSSize(width: 900, height: 600)
            window.isReleasedWhenClosed = false; window.setFrameAutosaveName("SwiftTick.Main"); window.delegate = self
            window.contentView = NSHostingView(rootView: MainWindowView(model: model))
            window.center(); mainWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true); mainWindow?.makeKeyAndOrderFront(nil)
    }
    private func showSettings() {
        hidePanel()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 530, height: 460), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "SwiftTick 设置"; window.isReleasedWhenClosed = false; window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(model: model)); window.center(); settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === mainWindow {
            mainWindow?.contentView = nil
            mainWindow = nil
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        } else if notification.object as? NSWindow === settingsWindow {
            settingsWindow?.contentView = nil
            settingsWindow = nil
        }
    }
}

final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 348, height: 380), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true; level = .statusBar; isOpaque = false; backgroundColor = .clear
        hasShadow = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .utilityWindow
        setAccessibilityLabel("SwiftTick 菜单面板")
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

extension Notification.Name {
    static let swiftTickFocusQuickAdd = Notification.Name("SwiftTick.focusQuickAdd")
}
