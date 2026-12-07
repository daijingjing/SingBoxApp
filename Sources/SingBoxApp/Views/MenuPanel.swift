import SwiftUI
import AppKit
import SingBoxCore

// MARK: - 菜单栏弹出面板

struct MenuPanelView: View {
    @EnvironmentObject var state: AppState

    private var running: Bool { state.running || state.externalProcess }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            speedRow
            graphCard
            totals
            controls
            if !state.helperReady { helperBadge }
            if let alert = state.alert { inlineAlert(alert) }
            quickTiles
            Divider()
            menuRows
        }
        .padding(15)
        .frame(width: 388)
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: statusSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Sing-Box")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(statusText)
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(statusColor.opacity(0.14)))
                        .foregroundStyle(statusColor)
                }
                Text(detailText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button {
                WindowManager.shared.open(.dashboard, state: state)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("打开概览窗口")
        }
    }

    private var statusColor: Color {
        if state.externalProcess { return .orange }
        return state.running ? .green : .secondary
    }

    private var statusSymbol: String {
        if state.externalProcess { return "shield.lefthalf.filled" }
        return state.running ? "shield.fill" : "shield.slash"
    }

    private var statusText: String {
        if state.externalProcess { return "运行中（外部）" }
        return state.running ? "运行中" : "已停止"
    }

    private var detailText: String {
        if state.externalProcess {
            return state.pid.map { "外部启动的 sing-box · PID \($0)" } ?? "外部启动的 sing-box"
        }
        if state.running {
            if let pid = state.pid, state.startedAt != nil {
                return "已运行 \(ByteFormat.duration(state.uptime)) · PID \(pid)"
            }
            if let pid = state.pid { return "PID \(pid)" }
            return "运行中"
        }
        return state.helperReady ? "配置已就绪，点下方按钮启动" : "未安装后台控制服务"
    }

    // MARK: 速度

    private var speedRow: some View {
        HStack(spacing: 8) {
            SpeedTile(title: "下载", value: ByteFormat.speed(state.stats.downloadSpeed),
                      icon: "arrow.down", color: .accentColor)
            SpeedTile(title: "上传", value: ByteFormat.speed(state.stats.uploadSpeed),
                      icon: "arrow.up", color: .orange)
        }
    }

    private var graphCard: some View {
        VStack(spacing: 5) {
            TrafficGraph(samples: state.samples, height: 58)
            HStack(spacing: 12) {
                legend(color: .accentColor, text: "下载")
                legend(color: .orange, text: "上传")
                Spacer()
                if state.running {
                    if state.statsReachable {
                        HStack(spacing: 3) {
                            Circle().fill(.green).frame(width: 5, height: 5)
                            Text("实时")
                        }
                    } else {
                        Text("统计接口未连接").foregroundStyle(.tertiary)
                    }
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 8, height: 2.5)
            Text(text)
        }
    }

    private var totals: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                totalItem(icon: "arrow.down.circle", label: "下载总计", value: ByteFormat.size(state.stats.downloadTotal))
                totalItem(icon: "arrow.up.circle", label: "上传总计", value: ByteFormat.size(state.stats.uploadTotal))
            }
            HStack(spacing: 10) {
                totalItem(icon: "point.3.connected.trianglepath.dotted", label: "连接数", value: "\(state.stats.activeConnections)")
                totalItem(icon: "memorychip", label: "内存", value: ByteFormat.size(state.stats.memory))
            }
        }
    }

    private func totalItem(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 3)
            Text(value)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 操作

    private var controls: some View {
        HStack(spacing: 8) {
            if state.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(state.busyText).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            } else if running {
                Button {
                    state.stop()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.escape, modifiers: [])
                Button {
                    state.restart()
                } label: {
                    Label("重启", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    state.start()
                } label: {
                    Label("启动 Sing-Box", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
    }

    private var helperBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("后台控制服务未安装").font(.system(size: 11.5, weight: .semibold))
                Text("安装后启动/停止无需再输密码")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button {
                state.installHelper()
            } label: {
                if state.helperBusy {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("安装").font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.helperBusy)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.orange.opacity(0.09)))
    }

    private func inlineAlert(_ alert: AlertMessage) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: alert.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(alert.isError ? .red : .accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title).font(.system(size: 11.5, weight: .semibold))
                Text(alert.message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 4)
            Button {
                state.alert = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill((alert.isError ? Color.red : Color.accentColor).opacity(0.08)))
    }

    // MARK: 快捷入口

    private var quickTiles: some View {
        HStack(spacing: 6) {
            QuickTile(icon: "gauge.with.dots.needle.50percent", title: "概览") {
                WindowManager.shared.open(.dashboard, state: state)
            }
            QuickTile(icon: "slider.horizontal.3", title: "配置") {
                state.doc.loadIfNeeded(path: state.settings.configPath)
                WindowManager.shared.open(.config, state: state)
            }
            QuickTile(icon: "chart.xyaxis.line", title: "统计") {
                WindowManager.shared.open(.stats, state: state)
            }
            QuickTile(icon: "doc.text.magnifyingglass", title: "日志") {
                WindowManager.shared.open(.logs, state: state)
            }
        }
    }

    private var menuRows: some View {
        VStack(spacing: 1) {
            MenuActionRow(title: "规则集 / geosite · geoip 更新", icon: "arrow.triangle.2.circlepath") {
                WindowManager.shared.open(.config, state: state)
            }
            MenuActionRow(title: "设置", icon: "gearshape") {
                WindowManager.shared.open(.settings, state: state)
            }
            MenuActionRow(title: "退出", icon: "power") {
                state.quit()
            }
        }
    }
}

struct SpeedTile: View {
    var title: String
    var value: String
    var icon: String
    var color: Color

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().fill(color.opacity(0.14)).frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.07)))
    }
}

struct QuickTile: View {
    var icon: String
    var title: String
    var action: () -> Void
    @VState private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(title).font(.system(size: 11.5))
            }
            .foregroundStyle(hovering ? Color.accentColor : .primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.04)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct MenuActionRow: View {
    var title: String
    var icon: String
    var action: () -> Void
    @VState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .font(.system(size: 12.5))
                    .foregroundStyle(hovering ? Color.accentColor : .secondary)
                Text(title).font(.system(size: 13))
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.07) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 概览窗口

struct DashboardView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        trafficCard
                        logPreviewCard
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 14) {
                        configCard
                        serviceCard
                        quickLinksCard
                    }
                    .frame(width: 330)
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .appAlert(state)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill((state.externalProcess ? Color.orange : (state.running ? .green : .secondary)).opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: state.externalProcess ? "shield.lefthalf.filled" : (state.running ? "shield.fill" : "shield.slash"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state.externalProcess ? .orange : (state.running ? .green : .secondary))
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(state.statusText).font(.title3.weight(.semibold))
                    if state.running, state.startedAt != nil {
                        Text(ByteFormat.duration(state.uptime))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(state.pid.map { "PID \($0) · \(state.settings.configPath)" } ?? state.settings.configPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if state.busy {
                ProgressView().controlSize(.small)
                Text(state.busyText).font(.caption).foregroundStyle(.secondary)
            }
            Button {
                Task { await state.refreshStatus(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("刷新状态")

            Button {
                state.doc.loadIfNeeded(path: state.settings.configPath)
                WindowManager.shared.open(.config, state: state)
            } label: {
                Label("编辑配置", systemImage: "slider.horizontal.3")
            }
        }
    }

    private var trafficCard: some View {
        Card(title: "流量", icon: "chart.xyaxis.line", trailing: AnyView(
            HStack(spacing: 8) {
                if state.statsReachable {
                    Label("Clash API 已连接", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                } else if state.running {
                    Label("统计接口未连接", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Button { WindowManager.shared.open(.stats, state: state) } label: {
                    Text("详细统计").font(.caption)
                }.buttonStyle(.link)
            }
        )) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    StatTile(title: "下载", value: ByteFormat.speed(state.stats.downloadSpeed), icon: "arrow.down", color: .accentColor)
                    StatTile(title: "上传", value: ByteFormat.speed(state.stats.uploadSpeed), icon: "arrow.up", color: .orange)
                    StatTile(title: "连接数", value: "\(state.stats.activeConnections)", icon: "point.3.connected.trianglepath.dotted", color: .purple)
                    StatTile(title: "内存", value: ByteFormat.size(state.stats.memory), icon: "memorychip", color: .teal)
                }
                TrafficGraph(samples: state.samples, height: 110)
                HStack(spacing: 18) {
                    Label("下载总计 \(ByteFormat.size(state.stats.downloadTotal))", systemImage: "arrow.down.to.line")
                    Label("上传总计 \(ByteFormat.size(state.stats.uploadTotal))", systemImage: "arrow.up.to.line")
                    Spacer()
                    if let error = state.statsError {
                        Text(error).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var configCard: some View {
        Card(title: "配置", icon: "doc.text") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    countRow(icon: "arrow.up.right.circle", title: "出站", count: state.doc.arrayCount("outbounds"))
                    countRow(icon: "arrow.down.right.circle", title: "入站", count: state.doc.arrayCount("inbounds"))
                    countRow(icon: "point.3.filled.connected.trianglepath.dotted", title: "端点", count: state.doc.arrayCount("endpoints"))
                    countRow(icon: "arrow.triangle.branch", title: "路由规则", count: state.doc.arrayCount("route.rules"))
                    countRow(icon: "square.stack.3d.down.right", title: "规则集", count: state.doc.arrayCount("route.rule_set"))
                }
                HStack {
                    Button("编辑配置") {
                        state.doc.loadIfNeeded(path: state.settings.configPath)
                        WindowManager.shared.open(.config, state: state)
                    }
                    Button("重新载入") { state.reloadConfig() }
                    Spacer()
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func countRow(icon: String, title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 14)
            Text(title).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text("\(count)").font(.callout.monospacedDigit())
        }
    }

    private var serviceCard: some View {
        Card(title: "特权控制服务", icon: "lock.shield") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(state.helperReady ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(state.helperReady ? "已安装并运行" : "未安装（使用系统授权）")
                        .font(.callout)
                }
                Text(state.helperReady
                     ? "启动/停止/重启以 root 身份执行，无需重复授权。"
                     : "安装后无需每次输入管理员密码。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if state.helperBusy {
                        ProgressView().controlSize(.small)
                    } else if state.helperReady {
                        Button("重新安装") { state.installHelper() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("卸载") { state.uninstallHelper() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("安装服务（需要一次授权）") { state.installHelper() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var quickLinksCard: some View {
        Card(title: "快捷入口", icon: "bolt") {
            VStack(spacing: 1) {
                MenuActionRow(title: "规则集 / geosite · geoip 更新", icon: "arrow.triangle.2.circlepath") {
                    WindowManager.shared.open(.config, state: state)
                }
                MenuActionRow(title: "流量统计", icon: "chart.xyaxis.line") {
                    WindowManager.shared.open(.stats, state: state)
                }
                MenuActionRow(title: "运行日志", icon: "doc.text.magnifyingglass") {
                    WindowManager.shared.open(.logs, state: state)
                }
                MenuActionRow(title: "设置", icon: "gearshape") {
                    WindowManager.shared.open(.settings, state: state)
                }
            }
        }
    }

    private var logPreviewCard: some View {
        Card(title: "最近日志", icon: "doc.text.magnifyingglass", trailing: AnyView(
            Button("打开日志") { WindowManager.shared.open(.logs, state: state) }
                .buttonStyle(.link)
                .font(.caption)
        )) {
            Text(String(state.logTail(maxBytes: 6000).suffix(1600)))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(10)
                .textSelection(.enabled)
        }
    }
}

// MARK: - 通用 alert

extension View {
    func appAlert(_ state: AppState) -> some View {
        alert(state.alert?.title ?? "",
              isPresented: Binding(
                get: { state.alert != nil },
                set: { if !$0 { state.alert = nil } }
              ),
              presenting: state.alert) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message.message)
        }
    }
}
