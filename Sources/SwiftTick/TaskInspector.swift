import SwiftUI
import SwiftTickCore

struct TaskInspector: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    @State private var title = ""
    @State private var notes = ""
    @State private var tag = ""
    @State private var subtask = ""
    @State private var titleDirty = false
    @State private var notesDirty = false
    @State private var notesSave: DispatchWorkItem?
    @FocusState private var titleFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TaskCheckbox(task: task) { commitText(); model.complete(task) }
                Picker("优先级", selection: Binding(get: { task.priority }, set: { priority in model.modify(task) { $0.priority = priority } })) {
                    ForEach(TaskPriority.allCases, id: \.self) { priority in Text(priority == .none ? "无优先级" : priority.title + "优先级").tag(priority) }
                }.labelsHidden().pickerStyle(.menu).frame(width: 104).tint(TickStyle.priority(task.priority)).controlSize(.small)
                Spacer()
                IconButton(symbol: task.isPinned ? "pin.fill" : "pin", label: task.isPinned ? "取消置顶" : "置顶", color: task.isPinned ? TickStyle.accent : .secondary) { model.modify(task) { $0.isPinned.toggle() } }
                IconButton(symbol: "trash", label: "删除待办") { model.delete(task) }
            }.padding(.horizontal, 18).padding(.vertical, 13)
            Rectangle().fill(TickStyle.hairline).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    TextField("待办标题", text: $title, axis: .vertical).font(.system(size: 20, weight: .semibold)).textFieldStyle(.plain)
                        .focused($titleFocused).onSubmit(saveTitle).onChange(of: title) { _, value in titleDirty = value != task.title }
                        .onChange(of: titleFocused) { _, focused in if !focused { saveTitle() } }
                    dateSection
                    recurrenceSection
                    listSection
                    tagsSection
                    subtasksSection
                    VStack(alignment: .leading, spacing: 9) {
                        sectionLabel("备注", symbol: "text.alignleft")
                        ZStack(alignment: .topLeading) {
                            if notes.isEmpty { Text("添加备注，支持纯文本与 Markdown…").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 5).padding(.leading, 5) }
                            TextEditor(text: $notes).font(.system(size: 12)).scrollContentBackground(.hidden).frame(minHeight: 115)
                                .onChange(of: notes) { _, value in
                                    notesDirty = value != task.notes
                                    notesSave?.cancel()
                                    let work = DispatchWorkItem { saveNotes() }; notesSave = work
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
                                }
                        }.padding(5).background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 6))
                    }
                }.padding(.horizontal, 22).padding(.vertical, 23)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("创建于 " + task.createdAt.formatted(.dateTime.year().month().day().hour().minute()))
                Text("更新于 " + task.updatedAt.formatted(.dateTime.month().day().hour().minute()))
            }.font(.system(size: 9)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.vertical, 12)
        }.background(Color(nsColor: .controlBackgroundColor))
            .onAppear {
                title = task.title; notes = task.notes
                model.editorCommits[task.id] = { commitText() }
            }
            .onChange(of: task.title) { _, value in if !titleDirty { title = value } }
            .onChange(of: task.notes) { _, value in if !notesDirty { notes = value } }
            .onDisappear { notesSave?.cancel(); commitText(); model.editorCommits.removeValue(forKey: task.id) }
    }
    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("截止时间", symbol: "calendar")
                Spacer()
                Toggle("全天", isOn: Binding(get: { task.isAllDay }, set: { value in model.modify(task) { $0.isAllDay = value } }))
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 10))
            }
            if task.dueDate != nil {
                DatePicker("截止时间", selection: Binding(get: { task.dueDate ?? Date() }, set: { value in model.modify(task) { $0.dueDate = value } }), displayedComponents: task.isAllDay ? [.date] : [.date, .hourAndMinute])
                    .labelsHidden().datePickerStyle(.field).controlSize(.small)
            }
            HStack(spacing: 5) {
                chip("今天", selected: task.dueDate.map { Calendar.current.isDateInToday($0) } ?? false) { model.setDue(task, days: 0) }
                chip("明天", selected: task.dueDate.map { Calendar.current.isDateInTomorrow($0) } ?? false) { model.setDue(task, days: 1) }
                chip("下周一") {
                    let due = TaskDateParser.parse("下周一")!.date
                    model.modify(task) { $0.dueDate = due; $0.isAllDay = true }
                }
                chip("无日期", selected: task.dueDate == nil) { model.setDue(task, days: nil) }
            }
        }
    }
    private var recurrenceSection: some View {
        HStack {
            sectionLabel("重复", symbol: "repeat")
            Spacer()
            Picker("重复", selection: Binding(get: { task.recurrence?.frequency.rawValue ?? "none" }, set: { value in
                model.modify(task) { $0.recurrence = RecurrenceFrequency(rawValue: value).map { RecurrenceRule(frequency: $0) } }
            })) {
                Text("不重复").tag("none")
                ForEach(RecurrenceFrequency.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }.labelsHidden().frame(width: 115).controlSize(.small)
        }
    }
    private var listSection: some View {
        HStack {
            sectionLabel("清单", symbol: "tray")
            Spacer()
            Picker("清单", selection: Binding(get: { model.snapshot.effectiveListId(for: task) }, set: { value in model.modify(task) { $0.listId = value } })) {
                ForEach(model.snapshot.lists) { list in Text(list.name).tag(list.id) }
            }.labelsHidden().frame(maxWidth: 170).controlSize(.small)
        }
    }
    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionLabel("标签", symbol: "number")
            if !task.tags.isEmpty {
                // A vertical flow keeps long tags readable in the narrow inspector.
                ForEach(task.tags, id: \.self) { value in
                    HStack(spacing: 5) {
                        Text("#" + value).lineLimit(1)
                        CompactButton { model.modify(task) { $0.tags.removeAll { $0 == value } } } label: { Image(systemName: "xmark").font(.system(size: 8)) }
                    }.font(.system(size: 10)).foregroundStyle(TickStyle.accent).padding(.horizontal, 7).padding(.vertical, 5).background(TickStyle.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            TextField("添加标签，按回车确认", text: $tag).textFieldStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary).onSubmit {
                let value = tag.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                if !value.isEmpty { model.modify(task) { $0.tags.append(value) } }; tag = ""
            }
        }
    }
    private var subtasksSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { sectionLabel("子任务", symbol: "checklist"); Spacer(); if let progress = task.subtaskProgress { Text(progress).font(.system(size: 10)).foregroundStyle(.tertiary) } }
            ForEach(task.subtasks.sorted { $0.sortOrder < $1.sortOrder }) { item in
                SubtaskEditorRow(item: item, onToggle: {
                    model.modify(task) { value in if let index = value.subtasks.firstIndex(where: { $0.id == item.id }) { value.subtasks[index].isCompleted.toggle() } }
                }, onRename: { title in
                    model.modify(task) { value in if let index = value.subtasks.firstIndex(where: { $0.id == item.id }) { value.subtasks[index].title = title } }
                }, onDelete: { model.modify(task) { $0.subtasks.removeAll { $0.id == item.id } } })
            }
            HStack(spacing: 7) {
                Image(systemName: "plus").font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField("添加子任务", text: $subtask).textFieldStyle(.plain).font(.system(size: 11)).onSubmit { model.addSubtask(task, title: subtask); subtask = "" }
            }.padding(.vertical, 4)
        }
    }
    private func sectionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
    }
    private func chip(_ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10)).foregroundStyle(selected ? TickStyle.accent : .secondary)
                .padding(.horizontal, 7).padding(.vertical, 5).background(selected ? TickStyle.accent.opacity(0.08) : .primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func saveTitle() {
        guard titleDirty else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { self.title = task.title; titleDirty = false; return }
        model.modify(task) { $0.title = title }; titleDirty = false
    }
    private func saveNotes() {
        guard notesDirty else { return }
        let notes = notes
        model.modify(task) { $0.notes = notes }; notesDirty = false
    }
    private func commitText() { saveTitle(); saveNotes() }
}

private struct SubtaskEditorRow: View {
    let item: SubtaskItem
    var onToggle: () -> Void
    var onRename: (String) -> Void
    var onDelete: () -> Void
    @State private var title = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            CompactButton(action: onToggle) { Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square").foregroundStyle(item.isCompleted ? TickStyle.accent : .secondary) }
            TextField("子任务", text: $title).textFieldStyle(.plain).strikethrough(item.isCompleted).foregroundStyle(item.isCompleted ? .secondary : .primary)
                .focused($focused).onSubmit(commit).onChange(of: focused) { _, value in if !value { commit() } }
            CompactButton(action: onDelete) { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(.tertiary) }.help("删除子任务")
        }.font(.system(size: 12)).padding(.vertical, 2).onAppear { title = item.title }
            .onChange(of: item.title) { _, value in if !focused { title = value } }
    }
    private func commit() { if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title != item.title { onRename(title) } }
}
