import SwiftUI
import AppKit
import SingBoxCore

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var settings: AppSettings
    @VState private var customProxy = false

    var body: some View {
        Form {
            Section {
                pathRow(title: "sing-box 可执行文件", text: $settings.singboxBinary, isDirectory: false)
                pathRow(title: "配置文件", text: $settings.configPath, isDirectory: false)
                HStack {
                    Text("日志文件").frame(width: 150, alignment: .trailing)
                    Text(settings.logPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("打开") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: settings.logPath)])
                    }
                    .controlSize(.small)
                }
                HStack {
                    Text("配置目录").frame(width: 150, alignment: .trailing)
                    Text(settings.configDirectory)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("打开") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: settings.configDirectory))
                    }
                    .controlSize(.small)
                }
            } header: {
                Text("路径")
            }

            Section {
                Toggle("启动时自动写入 Clash API 配置（用于流量统计）", isOn: $settings.clashAutoInject)
                LabeledContent("Clash API 地址") {
                    TextField("", text: $settings.clashController, prompt: Text("127.0.0.1:9090"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                if let configured = appState.doc.root["experimental.clash_api.external_controller"].string,
                   !configured.isEmpty, configured != settings.clashController {
                    HStack(spacing: 8) {
                        Text("配置文件里是 \(configured)，启动时以配置文件为准")
                            .font(.caption).foregroundStyle(.orange)
                        Button("写成当前设置") {
                            appState.doc.root["experimental.clash_api.external_controller"] = .string(settings.clashController)
                            appState.doc.markDirty()
                        }
                        .controlSize(.small)
                    }
                }
                Toggle("在菜单栏显示实时速度", isOn: $settings.showTrafficInMenuBar)
                Toggle("退出 App 时停止 sing-box", isOn: $settings.stopOnQuit)
                LabeledContent("统计刷新间隔") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.pollInterval, in: 0.5...5, step: 0.5)
                            .frame(width: 200)
                        Text(String(format: "%.1f 秒", settings.pollInterval))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                    }
                }
            } header: {
                Text("运行与统计")
            }

            Section {
                Toggle("通过本地代理下载规则集", isOn: $settings.downloadViaLocalProxy)
                LabeledContent("代理地址") {
                    HStack(spacing: 8) {
                        if customProxy {
                            TextField("", text: $settings.downloadProxy, prompt: Text("127.0.0.1:1080"))
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.large)
                                .frame(width: 200)
                            Button("从配置中选") {
                                if let detected = detectedProxies.first {
                                    settings.downloadProxy = detected
                                }
                                customProxy = false
                            }
                            .controlSize(.small)
                        } else {
                            Picker("", selection: $settings.downloadProxy) {
                                ForEach(proxyOptions, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .controlSize(.large)
                            .frame(width: 200)
                            Button("自定义") { customProxy = true }
                                .controlSize(.small)
                        }
                    }
                }
                if let hint = proxyHint {
                    Text(hint).font(.caption).foregroundStyle(.orange)
                }
                Text("下载 geosite / geoip 时如果 GitHub 被墙，可以走 sing-box 的本地 socks 入站。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("规则集下载")
            }

            Section {
                HStack(spacing: 8) {
                    Circle().fill(appState.helperReady ? Color.green : Color.orange).frame(width: 8, height: 8)
                    Text(appState.helperReady ? "已安装：以 root 身份控制 sing-box，无需重复输入密码" : "未安装：每次启动/停止会弹出系统授权窗口")
                        .font(.callout)
                }
                HStack {
                    if appState.helperBusy {
                        ProgressView().controlSize(.small)
                    }
                    if appState.helperReady {
                        Button("重新安装 / 更新后台服务") { appState.installHelper() }
                        Button("卸载后台服务") { appState.uninstallHelper() }
                    } else {
                        Button("安装后台服务（需要一次授权）") { appState.installHelper() }
                            .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                }
                Text("升级 App 后如果提示“未知命令”，点一次“重新安装 / 更新后台服务”即可。安装路径：\(HelperPaths.helperInstallPath)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            } header: {
                Text("特权控制服务")
            }

            Section {
                HStack {
                    Button("重新载入配置") { appState.reloadConfig() }
                    Button("在 Finder 中显示配置") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: settings.configPath)])
                    }
                    Spacer()
                }
                Text("配置文件修改后请点击“保存”，之后重启 sing-box 生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("配置")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 620, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .onAppear {
            // 配置里探测不到当前设置时，直接用文本框让用户手填
            let detected = detectedProxies
            customProxy = detected.isEmpty || !detected.contains(settings.downloadProxy)
        }
        .onChange(of: settings.configPath) { _, _ in
            appState.reloadConfig()
        }
        .onChange(of: settings.singboxBinary) { _, _ in
            appState.updateClashEndpoint()
        }
        .appAlert(appState)
    }

    private var detectedProxies: [String] {
        appState.settings.localProxyOptions(from: appState.doc.root).map(\.address)
    }

    /// 配置里 socks / mixed 入站的 listen_port，改动入站端口后这里会跟着变
    private var proxyOptions: [String] {
        var values = detectedProxies
        if !settings.downloadProxy.isEmpty, !values.contains(settings.downloadProxy) {
            values.insert(settings.downloadProxy, at: 0)
        }
        if values.isEmpty { values = [""] }
        return values
    }

    private var proxyHint: String? {
        let detected = detectedProxies
        guard !detected.isEmpty else {
            return "配置里还没有 socks / mixed 入站，无法通过本地代理下载。"
        }
        if settings.downloadProxy.isEmpty || !detected.contains(settings.downloadProxy) {
            return "配置里的本地入站是 \(detected.joined(separator: "、"))，当前设置可能已过期。"
        }
        return nil
    }

    private func pathRow(title: String, text: Binding<String>, isDirectory: Bool) -> some View {
        HStack {
            Text(title).frame(width: 150, alignment: .trailing)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .font(.system(size: 11.5, design: .monospaced))
            Button("选择…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = !isDirectory
                panel.canChooseDirectories = isDirectory
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    text.wrappedValue = url.path
                }
            }
            .controlSize(.small)
        }
    }
}
