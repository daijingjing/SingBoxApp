import SwiftUI
import SingBoxCore

struct StatsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                trafficGrid
                Card(title: "速度曲线", icon: "chart.xyaxis.line") {
                    VStack(alignment: .leading, spacing: 10) {
                        TrafficGraph(samples: state.samples, height: 160)
                        legend
                    }
                }
                connectionsCard
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .appAlert(state)
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatusDot(color: state.running ? .green : .secondary, pulsing: state.running)
            Text(state.statusText).font(.headline)
            if state.running, state.startedAt != nil {
                Text("· 已运行 \(ByteFormat.duration(state.uptime))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let version = state.clashVersion {
                Label(version, systemImage: "bolt.horizontal.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var trafficGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)], spacing: 10) {
            StatTile(title: "下载速度", value: ByteFormat.speed(state.stats.downloadSpeed), icon: "arrow.down", color: .accentColor)
            StatTile(title: "上传速度", value: ByteFormat.speed(state.stats.uploadSpeed), icon: "arrow.up", color: .orange)
            StatTile(title: "连接数", value: "\(state.stats.activeConnections)", icon: "point.3.connected.trianglepath.dotted", color: .purple)
            StatTile(title: "下载总计", value: ByteFormat.size(state.stats.downloadTotal), icon: "arrow.down.to.line", color: .blue)
            StatTile(title: "上传总计", value: ByteFormat.size(state.stats.uploadTotal), icon: "arrow.up.to.line", color: .pink)
            StatTile(title: "内存占用", value: ByteFormat.size(state.stats.memory), icon: "memorychip", color: .teal)
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            Label("下载", systemImage: "minus").foregroundStyle(Color.accentColor)
            Label("上传", systemImage: "minus").foregroundStyle(.orange)
            Spacer()
            if state.statsReachable {
                Label("实时", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.green)
            } else if state.running {
                Label(state.statsError ?? "统计接口未连接", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else {
                Label("sing-box 未运行", systemImage: "pause.circle").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private var connectionsCard: some View {
        Card(title: "活动连接", icon: "list.bullet.rectangle") {
            if state.stats.rows.isEmpty {
                HStack {
                    Text(state.statsReachable ? "当前没有活动连接"
                         : (state.running ? "无法获取连接信息（需要在配置中启用 experimental.clash_api）" : "sing-box 未运行"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if state.running && !state.statsReachable {
                        Button("重试") { state.refreshStatsNow() }
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("目标").frame(maxWidth: .infinity, alignment: .leading)
                        Text("网络").frame(width: 55, alignment: .leading)
                        Text("出站链").frame(width: 160, alignment: .leading)
                        Text("↓").frame(width: 70, alignment: .trailing)
                        Text("↑").frame(width: 70, alignment: .trailing)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)

                    Divider()

                    ForEach(state.stats.rows.prefix(60)) { row in
                        HStack {
                            Text(row.host.isEmpty ? "—" : row.host)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.network)
                                .font(.caption2).foregroundStyle(.secondary)
                                .frame(width: 55, alignment: .leading)
                            Text(row.chains)
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(width: 160, alignment: .leading)
                            Text(ByteFormat.size(row.download))
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 70, alignment: .trailing)
                            Text(ByteFormat.size(row.upload))
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 70, alignment: .trailing)
                        }
                        .padding(.vertical, 3)
                        Divider().opacity(0.4)
                    }
                }
            }
        }
    }
}
