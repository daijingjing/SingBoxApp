import Foundation
import SwiftUI
import AppKit
import SingBoxCore

struct AlertMessage: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var isError: Bool = false
}

struct SpeedSample: Identifiable {
    let id = UUID()
    let date: Date
    let upload: Double
    let download: Double
}

struct AppError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class AppState: ObservableObject {
    let settings: AppSettings
    let doc: ConfigDocument

    @Published var running = false
    @Published var pid: Int32?
    @Published var startedAt: Date?
    @Published var externalProcess = false
    @Published var busy = false
    @Published var busyText = ""
    @Published var helperReady = false
    @Published var helperBusy = false

    @Published var stats = ConnectionsSummary.zero
    @Published var samples: [SpeedSample] = []
    @Published var statsReachable = false
    @Published var statsError: String?
    @Published var clashEndpoint: ClashEndpoint = .fallback
    @Published var clashVersion: String?

    @Published var alert: AlertMessage?
    @Published var configPathDisplay: String = ""

    @Published var pendingRuleUpdates: [RuleSetTask] = []
    @Published var ruleUpdateLog: [String] = []
    @Published var ruleUpdating = false
    @Published var ruleUpdateProgress: Double = 0

    private var timer: Timer?
    private var statusInFlight = false
    private var statsInFlight = false
    private var lastTotals: (up: Int64, down: Int64, at: Date)?
    private var tickCount = 0
    private var lastExternalCheck = Date.distantPast
    private var lastStatsPoll = Date.distantPast

    init(settings: AppSettings? = nil, preview: Bool = false) {
        let settings = settings ?? AppSettings()
        self.settings = settings
        self.doc = ConfigDocument()
        HelperPaths.ensureSupportDirectories()
        configPathDisplay = settings.configPath
        try? doc.load(from: settings.configPath)
        updateClashEndpoint()
        if !preview {
            refreshHelperState()
            startTimer()
            Task { await refreshStatus(force: true) }
        }
    }

    // MARK: - 生命周期

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        tickCount += 1
        if tickCount % 2 == 0 {
            Task { await refreshStatus() }
        }
        if running, Date().timeIntervalSince(lastStatsPoll) >= max(settings.pollInterval, 0.5) {
            lastStatsPoll = Date()
            pollStats()
        }
    }

    var uptime: TimeInterval {
        guard running, let startedAt else { return 0 }
        return Date().timeIntervalSince(startedAt)
    }

    var statusText: String {
        if externalProcess { return "运行中（外部进程）" }
        return running ? "运行中" : "已停止"
    }

    func shutdown() {
        if settings.stopOnQuit, running {
            stop(quiet: true)
        }
    }

    // MARK: - 状态

    func refreshHelperState() {
        Task {
            let reachable = await Task.detached { ControlClient.helperReachable() }.value
            helperReady = reachable
        }
    }

    func refreshStatus(force: Bool = false) async {
        if statusInFlight && !force { return }
        statusInFlight = true
        defer { statusInFlight = false }

        let probe = await Task.detached { () -> (Bool, ControlResponse?) in
            let reachable = ControlClient.helperReachable()
            var response: ControlResponse?
            if reachable { response = try? ControlClient.status() }
            return (reachable, response)
        }.value
        let helper = probe.0
        helperReady = helper
        let status = probe.1

        if let status, status.ok {
            let newRunning = status.running ?? false
            let newPid = status.pid
            if newRunning != running || newPid != pid {
                running = newRunning
                pid = newPid
                startedAt = status.startedAt.map { Date(timeIntervalSince1970: $0) }
                if !newRunning { resetStats() }
            }
            externalProcess = false
        } else if let filePid = Self.readSingBoxPid(), Self.processAlive(filePid) {
            let newRunning = true
            if !running || pid != filePid {
                running = newRunning
                pid = filePid
                startedAt = startedAt ?? Self.startTime(of: filePid)
            }
            externalProcess = false
        } else {
            let wasRunning = running
            running = false
            pid = nil
            startedAt = nil
            if wasRunning { resetStats() }
            // 检测是否由用户手动（非本 App）启动
            if Date().timeIntervalSince(lastExternalCheck) > 8 {
                lastExternalCheck = Date()
                let found = await Task.detached { Self.findExternalSingBox() }.value
                externalProcess = !found.isEmpty
                if externalProcess, let first = found.first {
                    pid = first
                    startedAt = Self.startTime(of: first)
                }
            }
        }
        updateClashEndpoint()
    }

    func updateClashEndpoint() {
        if let endpoint = ClashEndpoint.from(config: doc.root) {
            clashEndpoint = endpoint
        } else if let url = URL(string: "http://\(settings.clashController)") {
            clashEndpoint = ClashEndpoint(baseURL: url, secret: "")
        }
    }

    nonisolated private static func readSingBoxPid() -> Int32? {
        guard let text = try? String(contentsOfFile: HelperPaths.singboxPidPath, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    nonisolated private static func processAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        let result = kill(pid, 0)
        return result == 0 || errno == EPERM
    }

    nonisolated private static func findExternalSingBox() -> [Int32] {
        let result = CommandRunner.run("/usr/bin/pgrep", ["-x", "sing-box"], timeout: 5)
        return result.output.split(separator: "\n").compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

    nonisolated private static func startTime(of pid: Int32) -> Date? {
        let result = CommandRunner.run("/bin/ps", ["-o", "lstart=", "-p", "\(pid)"], timeout: 3)
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.succeeded, !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter.date(from: text)
    }

    // MARK: - 控制

    func start() {
        guard !busy else { return }
        alert = nil
        busy = true
        busyText = "正在启动…"
        Task {
            defer { busy = false; busyText = "" }
            do {
                try await prepareForStart()
                if helperReady {
                    let response = try await runControl(.start(config: settings.configPath,
                                                             workdir: settings.configDirectory,
                                                             log: settings.logPath,
                                                             binary: settings.singboxBinary))
                    if !response.ok {
                        throw AppError(message: response.error ?? "启动失败")
                    }
                    if let message = response.message, response.running == nil {
                        alert = AlertMessage(title: "启动", message: message)
                    }
                } else {
                    try startWithoutHelper()
                }
                await refreshStatus(force: true)
                refreshStatsSoon()
            } catch {
                alert = AlertMessage(title: "启动失败", message: error.localizedDescription, isError: true)
                await refreshStatus(force: true)
            }
        }
    }

    func stop(quiet: Bool = false) {
        guard !busy else { return }
        if !quiet { alert = nil }
        busy = true
        busyText = "正在停止…"
        Task {
            defer { busy = false; busyText = ""; resetStats() }
            do {
                if helperReady {
                    let response = try await runControl(.stop())
                    if !response.ok { throw AppError(message: response.error ?? "停止失败") }
                } else if externalProcess {
                    try await stopWithAdministrator(command: "pkill -x sing-box || true")
                } else {
                    try stopWithoutHelper()
                }
                await refreshStatus(force: true)
            } catch {
                if !quiet {
                    alert = AlertMessage(title: "停止失败", message: error.localizedDescription, isError: true)
                }
                await refreshStatus(force: true)
            }
        }
    }

    func restart() {
        guard !busy else { return }
        alert = nil
        busy = true
        busyText = "正在重启…"
        Task {
            defer { busy = false; busyText = "" }
            do {
                try await prepareForStart()
                if helperReady {
                    let response = try await runControl(.restart(config: settings.configPath,
                                                                 workdir: settings.configDirectory,
                                                                 log: settings.logPath,
                                                                 binary: settings.singboxBinary))
                    if !response.ok { throw AppError(message: response.error ?? "重启失败") }
                } else {
                    try stopWithoutHelper()
                    try startWithoutHelper()
                }
                resetStats()
                await refreshStatus(force: true)
                refreshStatsSoon()
            } catch {
                alert = AlertMessage(title: "重启失败", message: error.localizedDescription, isError: true)
                await refreshStatus(force: true)
            }
        }
    }

    func toggle() {
        if running || externalProcess { stop() } else { start() }
    }

    private func runControl(_ request: ControlRequest, timeout: TimeInterval = 40) async throws -> ControlResponse {
        try await Task.detached {
            try ControlClient.send(request, timeout: timeout)
        }.value
    }

    /// 启动前：按需补全 Clash API 配置，用临时文件校验，通过后才保存
    func prepareForStart() async throws {
        configPathDisplay = settings.configPath
        if doc.path != settings.configPath || doc.isEmpty {
            try doc.load(from: settings.configPath)
        }

        var candidate = doc.root
        var injected = false
        if settings.clashAutoInject, ClashEndpoint.from(config: candidate) == nil {
            candidate["experimental"]["clash_api"]["external_controller"] = .string(settings.clashController)
            if candidate["experimental"]["clash_api"]["secret"].isNull {
                candidate["experimental"]["clash_api"]["secret"] = .string("")
            }
            injected = true
        }

        guard !settings.singboxBinary.isEmpty, FileManager.default.isExecutableFile(atPath: settings.singboxBinary) else {
            throw AppError(message: "sing-box 可执行文件不存在：\(settings.singboxBinary)\n请到设置里修改路径。")
        }
        guard FileManager.default.fileExists(atPath: settings.configPath) else {
            throw AppError(message: "配置文件不存在：\(settings.configPath)")
        }

        let binary = settings.singboxBinary
        let config = settings.configPath
        let dir = settings.configDirectory
        let needsValidation = doc.isDirty || injected
        var checkPath = config

        if needsValidation {
            let tempURL = URL(fileURLWithPath: dir).appendingPathComponent(".sing-box-check.json")
            try candidate.prettyJSON().write(to: tempURL, atomically: true, encoding: .utf8)
            checkPath = tempURL.path
        }

        let result = await Task.detached {
            CommandRunner.run(binary, ["check", "-c", checkPath, "-D", dir], timeout: 30)
        }.value

        if checkPath != config {
            try? FileManager.default.removeItem(atPath: checkPath)
        }

        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.succeeded else {
            throw AppError(message: "配置校验失败：\n" + (output.isEmpty ? "sing-box check 返回 \(result.status)" : output))
        }

        if needsValidation {
            doc.root = candidate
            try doc.save()
        }
        updateClashEndpoint()

        if injected {
            alert = AlertMessage(title: "已自动启用统计接口",
                                 message: "配置中已写入 experimental.clash_api（\(settings.clashController)），用于显示流量速度统计。")
        }
    }

    // MARK: 无特权助手时的 osascript 兜底

    private func startWithoutHelper() throws {
        let script = """
        set -e
        PIDFILE="\(HelperPaths.singboxPidPath)"
        if [ -f "$PIDFILE" ]; then
          PID=$(cat "$PIDFILE")
          if kill -0 "$PID" 2>/dev/null; then exit 0; fi
        fi
        mkdir -p "\(settings.configDirectory)"
        cd "\(settings.configDirectory)"
        nohup "\(settings.singboxBinary)" run -c "\(settings.configPath)" -D "\(settings.configDirectory)" >> "\(settings.logPath)" 2>&1 &
        NEWPID=$!
        echo $NEWPID > "$PIDFILE"
        chmod 644 "$PIDFILE"
        sleep 1.5
        if kill -0 $NEWPID 2>/dev/null; then exit 0; else tail -n 30 "\(settings.logPath)"; exit 1; fi
        """
        let result = CommandRunner.runAsAdministrator(script)
        guard result.succeeded else {
            throw AppError(message: "启动失败（管理员授权被拒绝或 sing-box 无法运行）：\n\(result.output)")
        }
    }

    private func stopWithoutHelper() throws {
        let script = """
        PIDFILE="\(HelperPaths.singboxPidPath)"
        if [ -f "$PIDFILE" ]; then
          PID=$(cat "$PIDFILE")
          kill "$PID" 2>/dev/null || true
          for i in 1 2 3 4 5 6 7 8 9 10; do
            kill -0 "$PID" 2>/dev/null || break
            sleep 0.4
          done
          kill -9 "$PID" 2>/dev/null || true
          rm -f "$PIDFILE"
        fi
        exit 0
        """
        let result = CommandRunner.runAsAdministrator(script)
        guard result.succeeded else {
            throw AppError(message: "停止失败：\(result.output)")
        }
    }

    private func stopWithAdministrator(command: String) async throws {
        let result = await Task.detached {
            CommandRunner.runAsAdministrator(command)
        }.value
        guard result.succeeded else {
            throw AppError(message: "执行失败：\(result.output)")
        }
    }

    // MARK: - 特权助手

    func helperBinaryPath() -> String? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/singbox-helper").path,
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/singbox-helper").path,
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("singbox-helper").path ?? "",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func installHelper() {
        guard !helperBusy else { return }
        guard let helperPath = helperBinaryPath() else {
            alert = AlertMessage(title: "安装失败", message: "App 包内未找到 singbox-helper，请重新构建应用。", isError: true)
            return
        }
        helperBusy = true
        Task {
            defer { helperBusy = false }
            let result = await Task.detached {
                PrivilegedHelperInstaller.install(helperBinaryPath: helperPath)
            }.value
            helperReady = ControlClient.helperReachable()
            alert = AlertMessage(title: result.succeeded ? "安装完成" : "安装失败",
                                 message: result.message, isError: !result.succeeded)
            await refreshStatus(force: true)
        }
    }

    func uninstallHelper() {
        guard !helperBusy else { return }
        helperBusy = true
        Task {
            defer { helperBusy = false }
            let result = await Task.detached {
                PrivilegedHelperInstaller.uninstall(stopSingBox: true)
            }.value
            helperReady = ControlClient.helperReachable()
            alert = AlertMessage(title: result.succeeded ? "已卸载" : "卸载失败",
                                 message: result.message, isError: !result.succeeded)
            await refreshStatus(force: true)
        }
    }

    // MARK: - 统计

    private func refreshStatsSoon() {
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            pollStats()
        }
    }

    func refreshStatsNow() {
        pollStats()
    }

    private func pollStats() {
        guard !statsInFlight else { return }
        statsInFlight = true
        let endpoint = clashEndpoint
        Task {
            defer { statsInFlight = false }
            do {
                let summary = try await ClashClient.connections(endpoint: endpoint)
                apply(summary)
                if clashVersion == nil {
                    clashVersion = try? await ClashClient.version(endpoint: endpoint)
                }
            } catch {
                statsReachable = false
                statsError = error.localizedDescription
            }
        }
    }

    private func apply(_ summary: ConnectionsSummary) {
        let now = Date()
        var result = summary
        if let last = lastTotals {
            let dt = max(now.timeIntervalSince(last.at), 0.2)
            let downDelta = summary.downloadTotal >= last.down ? summary.downloadTotal - last.down : 0
            let upDelta = summary.uploadTotal >= last.up ? summary.uploadTotal - last.up : 0
            result.downloadSpeed = Double(downDelta) / dt
            result.uploadSpeed = Double(upDelta) / dt
        }
        lastTotals = (summary.uploadTotal, summary.downloadTotal, now)
        stats = result
        statsReachable = true
        statsError = nil
        samples.append(SpeedSample(date: now, upload: result.uploadSpeed, download: result.downloadSpeed))
        if samples.count > 150 { samples.removeFirst(samples.count - 150) }
    }

    private func resetStats() {
        stats = .zero
        samples.removeAll()
        lastTotals = nil
        statsReachable = false
        clashVersion = nil
    }

    // MARK: - 规则更新

    func reloadRuleTasks() {
        pendingRuleUpdates = RuleUpdater.tasks(config: doc.root)
    }

    func updateAllRuleSets(tasks: [RuleSetTask]) async {
        guard !ruleUpdating else { return }
        ruleUpdating = true
        ruleUpdateLog = []
        ruleUpdateProgress = 0
        let proxy = settings.effectiveDownloadProxy
        let downloadable = tasks.filter { $0.isDownloadable }
        guard !downloadable.isEmpty else {
            ruleUpdateLog.append("没有需要下载的规则集")
            ruleUpdating = false
            return
        }
        var index = 0
        for task in downloadable {
            ruleUpdateLog.append("开始更新 \(task.tag) …")
            let outcome = await RuleUpdater.update(task, proxy: proxy)
            ruleUpdateLog.append(outcome.message)
            index += 1
            ruleUpdateProgress = Double(index) / Double(downloadable.count)
        }
        ruleUpdating = false
        reloadRuleTasks()
        ruleUpdateLog.append("全部完成")
    }

    func updateSingleRuleSet(_ task: RuleSetTask) async {
        guard !ruleUpdating else { return }
        ruleUpdating = true
        ruleUpdateLog = ["开始更新 \(task.tag) …"]
        let outcome = await RuleUpdater.update(task, proxy: settings.effectiveDownloadProxy)
        ruleUpdateLog.append(outcome.message)
        ruleUpdating = false
        reloadRuleTasks()
    }

    // MARK: - 配置

    func reloadConfig() {
        do {
            try doc.load(from: settings.configPath)
            configPathDisplay = settings.configPath
            updateClashEndpoint()
        } catch {
            alert = AlertMessage(title: "读取配置失败", message: error.localizedDescription, isError: true)
        }
    }

    func saveConfig() {
        do {
            try doc.save()
            configPathDisplay = settings.configPath
            updateClashEndpoint()
            alert = AlertMessage(title: "已保存", message: "配置已写入 \(settings.configPath)")
        } catch {
            alert = AlertMessage(title: "保存失败", message: error.localizedDescription, isError: true)
        }
    }

    func validateConfig() async -> CommandResult {
        let binary = settings.singboxBinary
        let config = settings.configPath
        let dir = settings.configDirectory
        return await Task.detached {
            CommandRunner.run(binary, ["check", "-c", config, "-D", dir], timeout: 30)
        }.value
    }

    func formatConfigFile() {
        do {
            try doc.save()
            alert = AlertMessage(title: "已格式化", message: "配置已重新排版并保存")
        } catch {
            alert = AlertMessage(title: "格式化失败", message: error.localizedDescription, isError: true)
        }
    }

    // MARK: - 日志

    func logTail(maxBytes: Int = 120_000) -> String {
        let path = settings.logPath
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return "（暂无日志，启动 sing-box 后这里会显示输出）"
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    func clearLog() {
        let path = settings.logPath
        Task {
            if helperReady, let response = try? await runControl(.init(cmd: "clearlog", log: path), timeout: 10) {
                if response.ok { return }
                // 旧版本助手不支持 clearlog，继续走授权方式
                if let error = response.error, !error.contains("未知命令") {
                    alert = AlertMessage(title: "无法清空日志", message: error, isError: true)
                    return
                }
            }
            let result = await Task.detached {
                CommandRunner.runAsAdministrator("> \"\(path)\" 2>/dev/null || true")
            }.value
            if !result.succeeded {
                alert = AlertMessage(title: "无法清空日志", message: result.output, isError: true)
            }
        }
    }

    func quit() {
        if settings.stopOnQuit, running || externalProcess {
            Task {
                if helperReady {
                    _ = try? await runControl(.stop(), timeout: 15)
                } else {
                    _ = await Task.detached {
                        CommandRunner.runAsAdministrator("pkill -x sing-box || true")
                    }.value
                }
                NSApplication.shared.terminate(nil)
            }
            return
        }
        NSApplication.shared.terminate(nil)
    }
}
