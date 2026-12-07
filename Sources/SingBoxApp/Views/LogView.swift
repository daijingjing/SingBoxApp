import SwiftUI
import AppKit
import SingBoxCore

struct LogView: View {
    @EnvironmentObject var state: AppState
    @VState private var text: String = ""
    @VState private var autoScroll = true
    @VState private var paused = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(state.settings.logPath, systemImage: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Toggle("自动滚动", isOn: $autoScroll).toggleStyle(.checkbox).font(.caption)
                Toggle("暂停", isOn: $paused).toggleStyle(.checkbox).font(.caption)
                Button {
                    refresh()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(text, forType: .string)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                Button(role: .destructive) {
                    state.clearLog()
                    refresh()
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    Text(text.isEmpty ? "（暂无日志）" : text)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .id("bottom")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: text) { _, _ in
                    if autoScroll {
                        withAnimation(.linear(duration: 0.1)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .task { refresh() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            if !paused { refresh() }
        }
        .appAlert(state)
    }

    private func refresh() {
        let tail = state.logTail()
        if tail != text { text = tail }
    }
}
