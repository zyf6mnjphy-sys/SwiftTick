import SwiftUI
import SwiftTickCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var login = false
    @State private var copied = false
    static let mcpExecutable = "/Applications/SwiftTick.app/Contents/MacOS/swifttick-mcp"
    static let mcpConfiguration = """
    {
      "mcpServers": {
        "swifttick": {
          "command": "/Applications/SwiftTick.app/Contents/MacOS/swifttick-mcp",
          "args": []
        }
      }
    }
    """
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 28)).foregroundStyle(TickStyle.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SwiftTick").font(.system(size: 19, weight: .semibold, design: .rounded))
                    Text("轻盈记录，专注当下。  " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            ErrorBanner(model: model)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(model.repository.location.isICloud ? "iCloud Drive 同步" : "本地存储", systemImage: model.repository.location.isICloud ? "icloud" : "internaldrive").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Circle().fill(model.snapshot.warnings.isEmpty ? .green : .orange).frame(width: 5, height: 5)
                    Text(model.snapshot.warnings.isEmpty ? "文件已保存" : "需留意").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Text(model.repository.rootURL.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                Text(model.repository.location.isICloud ? "跨设备传输由 iCloud Drive 自动管理；请在各台 Mac 上登录同一个 Apple 账户。" : "当前文件保存在本地；默认启用 iCloud Drive 后，将使用 iCloud 文件夹。").font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("在 Finder 中显示") { model.revealData() }
                    Button(model.isRefreshing ? "刷新中…" : "立即刷新") { model.refresh() }.disabled(model.isRefreshing)
                }.controlSize(.small)
                if !model.snapshot.warnings.isEmpty { Text(model.snapshot.warnings.joined(separator: "\n")).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(3) }
            }.padding(14).background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
            Toggle(isOn: $login) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("开机自启").font(.system(size: 12, weight: .medium))
                    Text("登录后在菜单栏静候。").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }.toggleStyle(.switch).controlSize(.small).onChange(of: login) { _, value in
                guard model.launchAtLogin.isEnabled != value else { return }
                do { try model.launchAtLogin.setEnabled(value) } catch { model.errorMessage = error.localizedDescription; login = model.launchAtLogin.isEnabled }
            }
            VStack(alignment: .leading, spacing: 10) {
                Label("连接 AI 助手 · MCP", systemImage: "terminal").font(.system(size: 12, weight: .medium))
                Text(Self.mcpExecutable).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Text("标准 stdio · 8 个工具 · 与应用共享同一份待办").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Spacer()
                    Button(copied ? "已复制 ✓" : "复制 MCP JSON 配置") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Self.mcpConfiguration, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    }.controlSize(.small)
                }
            }.padding(14).background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
            Spacer(minLength: 0)
        }.padding(24).frame(width: 530).frame(minHeight: 440).tint(TickStyle.accent)
            .onAppear { login = model.launchAtLogin.isEnabled }
    }
}
