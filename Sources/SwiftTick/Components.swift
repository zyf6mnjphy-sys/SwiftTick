import SwiftUI
import SwiftTickCore

enum TickStyle {
    static let accent = Color(red: 0.31, green: 0.41, blue: 0.91)
    static let secondary = Color(nsColor: .secondaryLabelColor)
    static let hairline = Color.primary.opacity(0.075)
    static func priority(_ priority: TaskPriority) -> Color {
        switch priority {
        case .none: return .secondary
        case .low: return .blue
        case .medium: return .orange
        case .high: return .red
        }
    }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x5B72F2
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct IconButton: View {
    var symbol: String
    var label: String
    var color: Color = .secondary
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color).frame(width: 25, height: 25).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Expand compact controls without changing their existing layout footprint.
struct CompactButton<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        label().hidden().overlay {
            Button(action: action) {
                label().frame(minWidth: 20, minHeight: 20).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

struct TaskCheckbox: View {
    let task: TaskItem
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(TickStyle.priority(task.priority).opacity(task.priority == .none ? 0.38 : 0.8), lineWidth: 1.35)
                Circle().fill(task.status == .completed ? TickStyle.accent : TickStyle.priority(task.priority).opacity(task.priority == .none ? 0 : 0.06))
                if task.status == .completed { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
            }.frame(width: 17, height: 17).padding(3).contentShape(Rectangle())
        }.buttonStyle(.plain).help(task.status == .completed ? "重新打开" : "完成待办")
            .accessibilityLabel(task.status == .completed ? "重新打开 \(task.title)" : "完成 \(task.title)")
    }
}

struct QuickAddView: View {
    @ObservedObject var model: AppModel
    var compact = false
    var context: NavigationItem?
    @State private var text = ""
    @FocusState private var focused: Bool
    private var parsed: QuickAddResult { QuickAddParser().parse(text) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(TickStyle.accent)
                TextField(compact ? "快速添加待办…" : "添加待办，试试「明天 18:00 提交周报 !高 #工作」", text: $text)
                    .font(.system(size: compact ? 12 : 13)).textFieldStyle(.plain).focused($focused).onSubmit(submit)
                    .accessibilityIdentifier(compact ? "panel.quickAdd" : "main.quickAdd")
                if !text.isEmpty {
                    CompactButton(action: submit) { Image(systemName: "arrow.turn.down.left").font(.system(size: 11, weight: .medium)) }
                        .foregroundStyle(TickStyle.accent).help("添加待办（回车）")
                } else if compact {
                    Text("↵").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }.padding(.horizontal, 10).padding(.vertical, compact ? 10 : 12)
                .background(RoundedRectangle(cornerRadius: 7).fill(TickStyle.accent.opacity(focused ? 0.07 : 0.04)))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(focused ? TickStyle.accent.opacity(0.35) : TickStyle.hairline, lineWidth: 0.7))
            if !text.isEmpty && !parsed.tokens.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(parsed.tokens) { token in
                            Text(token.label).font(.system(size: 10, weight: .medium)).foregroundStyle(token.kind == .priority ? TickStyle.priority(parsed.priority) : TickStyle.accent)
                                .padding(.horizontal, 5).padding(.vertical, 3).background(TickStyle.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }.frame(height: 21)
            } else if compact && focused {
                Text("明天 18:00 提交周报 !高 #工作").font(.system(size: 9)).foregroundStyle(.tertiary).padding(.leading, 2)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .swiftTickFocusQuickAdd)) { _ in
            guard compact else { return }
            focused = false
            DispatchQueue.main.async { focused = true }
        }
    }
    private func submit() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.quickAdd(text, context: context); text = ""
    }
}

struct TaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    var compact = false
    var selected = false
    var action: () -> Void
    private var list: TaskList { model.list(for: task) }
    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            TaskCheckbox(task: task) { model.complete(task) }.padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(task.title).font(.system(size: compact ? 12 : 13, weight: .regular))
                        .foregroundStyle(task.status == .completed ? .secondary : .primary).strikethrough(task.status == .completed)
                        .lineLimit(compact ? 2 : 3).frame(maxWidth: .infinity, alignment: .leading)
                    if task.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(TickStyle.accent) }
                }
                if task.dueDate != nil || task.recurrence != nil || !task.tags.isEmpty || !task.subtasks.isEmpty || task.listId != "inbox" {
                    HStack(spacing: 6) {
                        if let due = task.dueDate {
                            Text(dueText(due)).foregroundStyle(task.isOverdue(now: model.now) ? .red : Calendar.current.isDate(due, inSameDayAs: model.now) ? TickStyle.accent : .secondary)
                        }
                        if task.recurrence != nil { Image(systemName: "repeat").foregroundStyle(.secondary) }
                        if let progress = task.subtaskProgress { Label(progress, systemImage: "checklist").foregroundStyle(.secondary) }
                        ForEach(Array(task.tags.prefix(compact ? 1 : 2)), id: \.self) { tag in
                            Text("#" + tag).foregroundStyle(TickStyle.accent.opacity(0.8)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if list.id != "inbox" {
                            Circle().fill(Color(hex: list.color)).frame(width: 5, height: 5)
                            if !compact { Text(list.name).foregroundStyle(.tertiary).lineLimit(1) }
                        }
                    }.font(.system(size: compact ? 9 : 10)).lineLimit(1)
                }
            }.padding(.vertical, 4)
            if compact && selected { Image(systemName: "chevron.up").font(.system(size: 8, weight: .medium)).foregroundStyle(.tertiary).padding(.top, 8) }
        }
        .padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 5 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? TickStyle.accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle()).onTapGesture(perform: action)
        .contextMenu {
            Button(task.status == .completed ? "重新打开" : "完成", systemImage: "checkmark") { model.complete(task) }
            Button(task.isPinned ? "取消置顶" : "置顶", systemImage: "pin") { model.modify(task) { $0.isPinned.toggle() } }
            Divider()
            Button("今天", systemImage: "sun.max") { model.setDue(task, days: 0) }
            Button("明天", systemImage: "sunrise") { model.setDue(task, days: 1) }
            Divider()
            Button("删除待办", systemImage: "trash", role: .destructive) { model.delete(task) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("task.\(task.id)")
    }
    private func dueText(_ date: Date) -> String {
        let calendar = Calendar.current
        let day: String
        if calendar.isDate(date, inSameDayAs: model.now) { day = "今天" }
        else if calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: model.now)!) { day = "明天" }
        else { day = date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return task.isAllDay ? day : day + " " + formatter.string(from: date)
    }
}

struct EmptyStateView: View {
    var title = "一切井然有序"
    var subtitle = "写下下一件小事，然后专注当下。"
    var compact = false
    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            ZStack {
                Circle().fill(TickStyle.accent.opacity(0.06)).frame(width: compact ? 48 : 68, height: compact ? 48 : 68)
                Image(systemName: "checkmark").font(.system(size: compact ? 20 : 28, weight: .light)).foregroundStyle(TickStyle.accent.opacity(0.65))
            }
            Text(title).font(.system(size: compact ? 12 : 15, weight: .medium)).foregroundStyle(.secondary)
            Text(subtitle).font(.system(size: compact ? 10 : 12)).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(compact ? 16 : 28)
    }
}

struct ErrorBanner: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let message = model.errorMessage {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(message).frame(maxWidth: .infinity, alignment: .leading)
                CompactButton { model.errorMessage = nil } label: { Image(systemName: "xmark") }
            }.font(.system(size: 11)).foregroundStyle(.red).padding(9).background(.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
