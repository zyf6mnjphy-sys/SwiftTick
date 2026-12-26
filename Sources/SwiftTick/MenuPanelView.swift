import SwiftUI
import SwiftTickCore

private struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 380
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct MenuPanelView: View {
    @ObservedObject var model: AppModel
    var onHeight: (CGFloat) -> Void
    @State private var view: TaskView = .today
    @State private var expandedId: String?
    private let views: [TaskView] = [.today, .inbox, .upcoming, .all, .completed]
    private var tasks: [TaskItem] { TaskQuery(view: view).apply(to: model.snapshot, now: model.now) }
    private var scrollHeight: CGFloat {
        if tasks.isEmpty { return 158 }
        let rows = tasks.reduce(CGFloat(0)) { $0 + ($1.dueDate != nil || !$1.tags.isEmpty || !$1.subtasks.isEmpty || $1.listId != "inbox" ? 58 : 43) }
        return min(380, rows + (expandedId != nil ? 255 : 0) + 8)
    }
    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            VStack(spacing: 9) {
                ErrorBanner(model: model)
                QuickAddView(model: model, compact: true, context: .smart(view))
                tabs
            }.padding(.horizontal, 12).padding(.bottom, 7)
            Rectangle().fill(TickStyle.hairline).frame(height: 0.5)
            if tasks.isEmpty {
                EmptyStateView(title: view == .completed ? "完成的每一步，都算数" : "一切井然有序", subtitle: view == .today ? "今天没有待办，留点时间给自己。" : "在上方快速添加一件待办。", compact: true).frame(height: scrollHeight)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(tasks) { task in
                                VStack(spacing: 0) {
                                    TaskRow(model: model, task: task, compact: true, selected: expandedId == task.id) {
                                        withAnimation(.easeInOut(duration: 0.15)) { expandedId = expandedId == task.id ? nil : task.id }
                                    }
                                    if expandedId == task.id { InlineTaskEditor(model: model, task: task).padding(.horizontal, 9).padding(.bottom, 9) }
                                }.id(task.id)
                            }
                        }.padding(.horizontal, 6).padding(.vertical, 5)
                    }.frame(height: scrollHeight)
                        .onChange(of: expandedId) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
            Rectangle().fill(TickStyle.hairline).frame(height: 0.5)
            HStack(spacing: 4) {
                Circle().fill(model.snapshot.warnings.isEmpty ? Color.green : Color.orange).frame(width: 4, height: 4)
                Text("\(model.syncDescription) · \(model.snapshot.openCount) 项未完成").font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
                Spacer(minLength: 2)
                CompactButton { model.openMainWindow?() } label: {
                    HStack(spacing: 3) { Text("打开主窗口"); Image(systemName: "arrow.up.right") }.font(.system(size: 10, weight: .medium))
                }.foregroundStyle(TickStyle.accent)
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 348).fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geometry in Color.clear.preference(key: PanelHeightKey.self, value: geometry.size.height) })
        .onPreferenceChange(PanelHeightKey.self, perform: onHeight)
        .onChange(of: view) { _, _ in expandedId = nil }
        .onChange(of: model.snapshot.tasks) { _, tasks in if !tasks.contains(where: { $0.id == expandedId }) { expandedId = nil } }
        .tint(TickStyle.accent)
    }
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .medium)).foregroundStyle(TickStyle.accent)
            Text("SwiftTick").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 3) {
                Circle().fill(model.repository.location.isICloud ? .green : .orange).frame(width: 4, height: 4)
                Text(model.syncLabel).font(.system(size: 8, weight: .medium))
            }.foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 3).background(.primary.opacity(0.04), in: Capsule())
                .help(model.repository.rootURL.path + "\n文件已保存；跨设备传输由 iCloud Drive 管理。")
            Spacer(minLength: 0)
            IconButton(symbol: "macwindow", label: "主窗口") { model.openMainWindow?() }
            IconButton(symbol: "arrow.down.circle", label: "检查更新…") { MacUpdater.shared.check() }
            IconButton(symbol: "gearshape", label: "设置") { model.openSettings?() }
            IconButton(symbol: "power", label: "退出 SwiftTick") { NSApp.terminate(nil) }
        }
    }
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(views, id: \.self) { item in
                Button {
                    view = item
                } label: {
                    HStack(spacing: 3) {
                        Text(item == .upcoming ? "近7天" : item == .all ? "全部" : item.title)
                        if item == .today || item == .inbox {
                            Text(String(model.count(item))).font(.system(size: 9, weight: .medium, design: .rounded)).foregroundStyle(view == item ? TickStyle.accent : .secondary)
                        }
                    }.font(.system(size: 10, weight: view == item ? .semibold : .regular))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(view == item ? Color(nsColor: .controlBackgroundColor).opacity(0.9) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(view == item ? TickStyle.accent : .secondary)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityAddTraits(view == item ? .isSelected : [])
            }
        }.padding(3).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct InlineTaskEditor: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    @State private var newSubtask = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !task.subtasks.isEmpty {
                ForEach(task.subtasks.sorted { $0.sortOrder < $1.sortOrder }) { subtask in
                    Button {
                        model.modify(task) { value in if let index = value.subtasks.firstIndex(where: { $0.id == subtask.id }) { value.subtasks[index].isCompleted.toggle() } }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: subtask.isCompleted ? "checkmark.square.fill" : "square").foregroundStyle(subtask.isCompleted ? TickStyle.accent : .secondary)
                            Text(subtask.title).strikethrough(subtask.isCompleted).foregroundStyle(subtask.isCompleted ? .secondary : .primary).lineLimit(1)
                            Spacer()
                        }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "plus").foregroundStyle(.tertiary)
                TextField("添加子任务", text: $newSubtask).textFieldStyle(.plain).onSubmit {
                    model.addSubtask(task, title: newSubtask); newSubtask = ""
                }
            }.font(.system(size: 11))
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(.tertiary).frame(width: 14)
                quickButton("今天") { model.setDue(task, days: 0) }
                quickButton("明天") { model.setDue(task, days: 1) }
                quickButton("清除") { model.setDue(task, days: nil) }
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "flag").foregroundStyle(.tertiary).frame(width: 14)
                ForEach(TaskPriority.allCases, id: \.self) { priority in
                    Button { model.modify(task) { $0.priority = priority } } label: {
                        Text(priority.title).font(.system(size: 10, weight: task.priority == priority ? .semibold : .regular))
                            .foregroundStyle(TickStyle.priority(priority)).frame(width: 32, height: 22)
                            .background(TickStyle.priority(priority).opacity(task.priority == priority ? 0.12 : 0.035), in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                CompactButton { model.showTask(task) } label: { Label("在主窗口编辑", systemImage: "arrow.up.right.square").font(.system(size: 10)) }.foregroundStyle(TickStyle.accent)
                Spacer()
                IconButton(symbol: task.isPinned ? "pin.fill" : "pin", label: "置顶") { model.modify(task) { $0.isPinned.toggle() } }
                IconButton(symbol: "trash", label: "删除待办", color: .red.opacity(0.7)) { model.delete(task) }
            }
        }.padding(10).background(TickStyle.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
    }
    private func quickButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 5).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
