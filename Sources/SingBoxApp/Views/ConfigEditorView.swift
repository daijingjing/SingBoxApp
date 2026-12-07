import SwiftUI
import AppKit
import SingBoxCore

struct ConfigEditorView: View {
    @EnvironmentObject var state: AppState
    @VState private var tab: Int = 0
    @VState private var validation: ValidationState?
    @VState private var validating = false

    struct ValidationState {
        var ok: Bool
        var text: String
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TabView(selection: $tab) {
                GeneralTab(doc: state.doc)
                    .tabItem { Label("通用", systemImage: "gearshape.2") }
                    .tag(0)
                InboundsTab(doc: state.doc)
                    .tabItem { Label("入站", systemImage: "arrow.down.right.circle") }
                    .tag(1)
                OutboundsTab(doc: state.doc)
                    .tabItem { Label("出站", systemImage: "arrow.up.right.circle") }
                    .tag(2)
                EndpointsTab(doc: state.doc)
                    .tabItem { Label("端点", systemImage: "point.3.filled.connected.trianglepath.dotted") }
                    .tag(3)
                RoutesTab(doc: state.doc)
                    .tabItem { Label("路由规则", systemImage: "arrow.triangle.branch") }
                    .tag(4)
                RuleSetsTab(doc: state.doc)
                    .environmentObject(state)
                    .tabItem { Label("规则集", systemImage: "square.stack.3d.down.right") }
                    .tag(5)
                DNSTab(doc: state.doc)
                    .tabItem { Label("DNS", systemImage: "globe") }
                    .tag(6)
                RawConfigTab()
                    .environmentObject(state)
                    .tabItem { Label("JSON", systemImage: "curlybraces") }
                    .tag(7)
            }
            .padding(8)

            if let validation {
                Divider()
                validationBar(validation)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            state.doc.loadIfNeeded(path: state.settings.configPath)
        }
        .appAlert(state)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("配置文件").font(.caption).foregroundStyle(.secondary)
                    if state.doc.isDirty {
                        Text("未保存")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .foregroundStyle(.orange)
                    }
                    if state.running || state.externalProcess {
                        Label("运行中", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.green)
                    }
                }
                Text(state.settings.configPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 400, alignment: .leading)
                    .help(state.settings.configPath)
            }

            Spacer(minLength: 6)

            Button {
                state.reloadConfig()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12.5))
            }
            .help("丢弃未保存的修改并重新读取文件")

            Button {
                save()
            } label: {
                Label("保存", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!state.doc.isDirty)

            Button {
                Task { await saveAndValidate() }
            } label: {
                if validating {
                    ProgressView().controlSize(.small)
                } else {
                    Label("校验", systemImage: "checkmark.seal")
                }
            }
            .disabled(validating)
            .help("保存并运行 sing-box check")

            Menu {
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: state.settings.configPath)])
                }
                Button("格式化 JSON 并保存") { state.formatConfigFile() }
                Divider()
                if state.running || state.externalProcess {
                    Button("重启 sing-box") { state.restart() }
                } else {
                    Button("启动 sing-box") { state.start() }
                }
                Button("打开运行日志") { WindowManager.shared.open(.logs, state: state) }
                Divider()
                Button("配置保存到 \(state.settings.configPath)") {}.disabled(true)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("更多操作")
        }
        .controlSize(.large)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.04))
    }

    private func validationBar(_ validation: ValidationState) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: validation.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(validation.ok ? .green : .red)
            Text(validation.ok ? "配置校验通过" : validation.text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(6)
            Spacer()
            Button {
                self.validation = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(validation.ok ? Color.green.opacity(0.08) : Color.red.opacity(0.08))
    }

    private func save() {
        do {
            try state.doc.save()
            state.updateClashEndpoint()
        } catch {
            state.alert = AlertMessage(title: "保存失败", message: error.localizedDescription, isError: true)
        }
    }

    private func saveAndValidate() async {
        validating = true
        defer { validating = false }
        save()
        let result = await state.validateConfig()
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        validation = ValidationState(ok: result.succeeded,
                                     text: output.isEmpty ? "（无输出）" : output)
    }
}

// MARK: - 通用

struct GeneralTab: View {
    @ObservedObject var doc: ConfigDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Schema.generalSections) { section in
                    FieldSectionView(doc: doc, base: "", section: section)
                }
                Card(title: "配置说明", icon: "info.circle") {
                    Text("""
                    · 修改后需要点击“保存”，然后重启 sing-box 才会生效。
                    · 统计功能依赖 experimental.clash_api，启动时如果缺失会自动补上（可在设置中关闭）。
                    · 规则集 tab 里可以一键更新 geosite / geoip / gfwlist 文件。
                    """)
                    .font(.system(size: 11.5))
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

// MARK: - JSON

struct RawConfigTab: View {
    @EnvironmentObject var state: AppState
    @VState private var text = ""
    @VState private var error: String?
    @VState private var loaded = false

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("直接编辑完整配置 JSON（高级用户）")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("从文件重新载入") {
                    state.reloadConfig()
                    load()
                }
                Button("应用修改") { apply() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(error == nil ? Color.primary.opacity(0.12) : Color.red.opacity(0.6)))
                .onChange(of: text) { _, _ in validate() }
            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.red)
                } else {
                    Label("JSON 语法正确", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.green)
                }
                Spacer()
                Text("\(text.count) 字符").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .onAppear(perform: load)
    }

    private func load() {
        text = state.doc.root.prettyJSON()
        validate()
    }

    private func validate() {
        do {
            let parsed = try JSONValue.parse(text)
            error = parsed.object == nil ? "顶层必须是 JSON 对象" : nil
        } catch {
            self.error = "JSON 语法错误"
        }
    }

    private func apply() {
        guard error == nil else { return }
        do {
            try state.doc.replaceAll(with: text)
            state.alert = AlertMessage(title: "已应用", message: "修改已应用到当前编辑会话，请记得保存。")
        } catch {
            state.alert = AlertMessage(title: "应用失败", message: error.localizedDescription, isError: true)
        }
    }
}
