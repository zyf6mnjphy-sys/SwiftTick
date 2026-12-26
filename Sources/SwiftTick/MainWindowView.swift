import SwiftUI
import SwiftTickCore

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HSplitView {
            SidebarView(model: model).frame(width: 190)
            TaskListPane(model: model).frame(minWidth: 300, idealWidth: 350, maxWidth: .infinity)
            Group {
                if let task = model.selectedTask { TaskInspector(model: model, task: task).id(task.id) }
                else { EmptyStateView(title: "留一点专注，给眼前的事", subtitle: "选择一项待办，查看详情与子任务。") }
            }.frame(width: 360).background(Color(nsColor: .controlBackgroundColor))
        }.frame(minWidth: 900, minHeight: 600).tint(TickStyle.accent)
    }
}

private struct ListEditorRequest: Identifiable {
    let id = UUID()
    var list: TaskList?
}

private struct SidebarView: View {
    @ObservedObject var model: AppModel
    @State private var listEditor: ListEditorRequest?
    private let views: [TaskView] = [.today, .upcoming, .inbox, .all, .completed]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 21, weight: .medium)).foregroundStyle(TickStyle.accent)
                Text("SwiftTick").font(.system(size: 17, weight: .semibold, design: .rounded))
                Spacer()
            }.padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 21)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(views, id: \.self) { view in
                        navigationRow(view.title, icon: view.icon, count: model.count(view), item: .smart(view), color: view == .today ? .orange : TickStyle.accent)
                    }
                    sectionHeader("清单") { listEditor = ListEditorRequest() }.padding(.top, 24)
                    ForEach(model.snapshot.lists.filter { $0.id != "inbox" }) { list in
                        navigationRow(list.name, icon: list.icon, count: model.snapshot.tasks.filter { $0.status == .open && $0.listId == list.id }.count, item: .list(list.id), color: Color(hex: list.color))
                            .contextMenu {
                                Button("编辑清单", systemImage: "pencil") { listEditor = ListEditorRequest(list: list) }
                                Button("删除清单并移入收集箱", systemImage: "trash", role: .destructive) { model.perform { try $0.deleteList(id: list.id) } }
                            }
                    }
                    if model.snapshot.lists.count == 1 {
                        Button { listEditor = ListEditorRequest() } label: {
                            Label("新建清单", systemImage: "plus").font(.system(size: 11)).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11).padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    sectionHeader("标签").padding(.top, 23)
                    ForEach(model.snapshot.tags, id: \.self) { tag in
                        navigationRow(tag, icon: "number", count: model.snapshot.tasks.filter { $0.status == .open && $0.tags.contains(tag) }.count, item: .tag(tag), color: .secondary)
                    }
                    if model.snapshot.tags.isEmpty { Text("用 #标签 整理待办").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 7) }
                }.padding(.horizontal, 9)
            }
            HStack(spacing: 6) {
                Image(systemName: model.repository.location.isICloud ? "icloud" : "internaldrive").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(model.syncLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                Circle().fill(model.snapshot.warnings.isEmpty ? .green : .orange).frame(width: 4, height: 4)
                Spacer()
                IconButton(symbol: "gearshape", label: "设置") { model.openSettings?() }
            }.padding(.horizontal, 16).padding(.vertical, 12).help(model.repository.rootURL.path)
        }.background(Color(nsColor: .windowBackgroundColor))
            .sheet(item: $listEditor) { request in ListEditorView(model: model, list: request.list) }
    }
    private func navigationRow(_ title: String, icon: String, count: Int, item: NavigationItem, color: Color) -> some View {
        Button { model.navigation = item; model.search = "" } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).foregroundStyle(color).frame(width: 17)
                Text(title).font(.system(size: 12, weight: model.navigation == item ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 3)
                if count > 0 { Text(String(count)).font(.system(size: 10, design: .rounded)).monospacedDigit().foregroundStyle(.tertiary) }
            }.foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 9)
                .background(model.navigation == item ? TickStyle.accent.opacity(0.105) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(model.navigation == item ? .isSelected : [])
    }
    private func sectionHeader(_ title: String, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
            Spacer()
            if let action { CompactButton(action: action) { Image(systemName: "plus").font(.system(size: 10, weight: .medium)) }.foregroundStyle(.secondary).help("新建清单") }
        }.padding(.horizontal, 11).padding(.bottom, 5)
    }
}

private struct ListEditorView: View {
    @ObservedObject var model: AppModel
    var list: TaskList?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = "#5B72F2"
    private let colors = ["#5B72F2", "#3795DF", "#3BA78A", "#E7AA3E", "#EE7B54", "#E16683", "#A175D2", "#7D8793"]
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(list == nil ? "新建清单" : "编辑清单").font(.system(size: 17, weight: .semibold))
            TextField("清单名称", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack(spacing: 12) {
                ForEach(colors, id: \.self) { value in
                    Button { color = value } label: {
                        Circle().fill(Color(hex: value)).frame(width: 23, height: 23)
                            .overlay { if color == value { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) } }
                            .contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(value)
                }
            }
            HStack { Spacer(); Button("取消") { dismiss() }.keyboardShortcut(.cancelAction); Button("保存", action: save).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 330).onAppear { name = list?.name ?? ""; color = list?.color ?? "#5B72F2" }
    }
    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let name = name, color = color, list = list
        model.perform({ repository in
            if let list { _ = try repository.updateList(id: list.id, name: name, color: color) }
            else { _ = try repository.createList(name: name, color: color) }
        }, completion: { dismiss() })
    }
}

private struct TaskListPane: View {
    @ObservedObject var model: AppModel
    private var tasks: [TaskItem] { model.filteredTasks }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.title).font(.system(size: 23, weight: .semibold))
                    Text(String(tasks.count)).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    Menu {
                        Picker("排序", selection: $model.sort) { ForEach(TaskSort.allCases, id: \.self) { Text($0.title).tag($0) } }
                    } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 11)).frame(minWidth: 20, minHeight: 20).contentShape(Rectangle()) }.menuStyle(.borderlessButton).fixedSize().help(model.sort.title)
                }
                if case .smart(.today) = model.navigation {
                    Text(model.now.formatted(.dateTime.month(.wide).day().weekday(.wide))).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, -8)
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                    TextField("搜索待办", text: $model.search).textFieldStyle(.plain)
                    if !model.search.isEmpty { CompactButton { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) } }
                }.font(.system(size: 11)).padding(8).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                ErrorBanner(model: model)
                QuickAddView(model: model)
            }.padding(.horizontal, 20).padding(.top, 19).padding(.bottom, 15)
            Rectangle().fill(TickStyle.hairline).frame(height: 0.5)
            if tasks.isEmpty {
                EmptyStateView(title: model.search.isEmpty ? "一切井然有序" : "没有找到相关待办", subtitle: model.search.isEmpty ? "把脑海里的想法，轻轻放在这里。" : "试试其他关键词。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(TaskSection.allCases) { section in
                            let group = tasks.filter { TaskSection.section(for: $0, now: model.now) == section }
                            if !group.isEmpty {
                                HStack(spacing: 5) {
                                    Text(section.rawValue).font(.system(size: 10, weight: .medium)).foregroundStyle(section == .overdue ? .red.opacity(0.8) : .secondary)
                                    Text(String(group.count)).font(.system(size: 9, design: .rounded)).foregroundStyle(.tertiary)
                                }.padding(.horizontal, 13).padding(.top, 17).padding(.bottom, 5)
                                ForEach(group) { task in
                                    TaskRow(model: model, task: task, selected: model.selectedTaskId == task.id) { model.selectedTaskId = task.id }
                                }
                            }
                        }
                    }.padding(.horizontal, 7).padding(.bottom, 20)
                }
            }
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle").font(.system(size: 9))
                Text("\(model.snapshot.openCount) 项待办，按自己的节奏来。").font(.system(size: 10))
                Spacer()
            }.foregroundStyle(.tertiary).padding(.horizontal, 20).padding(.vertical, 12)
        }.background(Color(nsColor: .controlBackgroundColor))
    }
}
