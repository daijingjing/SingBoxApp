import Foundation

// MARK: - 控制协议

public struct ControlRequest: Codable, Sendable {
    public var cmd: String
    public var config: String?
    public var workdir: String?
    public var log: String?
    public var binary: String?

    public init(cmd: String, config: String? = nil, workdir: String? = nil,
                log: String? = nil, binary: String? = nil) {
        self.cmd = cmd
        self.config = config
        self.workdir = workdir
        self.log = log
        self.binary = binary
    }

    public static func status() -> ControlRequest { .init(cmd: "status") }
    public static func stop() -> ControlRequest { .init(cmd: "stop") }
    public static func start(config: String, workdir: String, log: String, binary: String) -> ControlRequest {
        .init(cmd: "start", config: config, workdir: workdir, log: log, binary: binary)
    }
    public static func restart(config: String, workdir: String, log: String, binary: String) -> ControlRequest {
        .init(cmd: "restart", config: config, workdir: workdir, log: log, binary: binary)
    }
}

public struct ControlResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var running: Bool?
    public var pid: Int32?
    public var startedAt: Double?
    public var message: String?
    public var version: String?

    public init(ok: Bool, error: String? = nil, running: Bool? = nil, pid: Int32? = nil,
                startedAt: Double? = nil, message: String? = nil, version: String? = nil) {
        self.ok = ok
        self.error = error
        self.running = running
        self.pid = pid
        self.startedAt = startedAt
        self.message = message
        self.version = version
    }

    public static func failure(_ message: String) -> ControlResponse { .init(ok: false, error: message) }
}

// MARK: - 客户端

public enum ControlClient {
    /// 特权助手是否已经可以用（socket 存在并且能 ping 通）
    public static func helperReachable() -> Bool {
        guard AppPaths.exists(HelperPaths.socketPath) else { return false }
        do {
            let response = try send(.init(cmd: "ping"), timeout: 3)
            return response.ok
        } catch {
            return false
        }
    }

    public static func send(_ request: ControlRequest, timeout: TimeInterval = 20) throws -> ControlResponse {
        let fd = try UnixSocket.connect(path: HelperPaths.socketPath, timeout: timeout)
        defer { close(fd) }
        let encoder = JSONEncoder()
        var payload = try encoder.encode(request)
        payload.append(0x0A)
        try UnixSocket.writeAll(fd: fd, data: payload)
        let line = try UnixSocket.readLine(fd: fd)
        return try JSONDecoder().decode(ControlResponse.self, from: line)
    }

    public static func status() throws -> ControlResponse {
        try send(.status(), timeout: 5)
    }
}

// MARK: - 安装 / 卸载特权助手

public struct HelperInstallResult {
    public let succeeded: Bool
    public let message: String
}

public enum PrivilegedHelperInstaller {
    /// 把 App 包内的 singbox-helper 安装成 launchd 系统守护进程。
    /// 需要一次管理员授权（相当于 sudo）。
    public static func install(helperBinaryPath: String) -> HelperInstallResult {
        guard FileManager.default.isExecutableFile(atPath: helperBinaryPath) else {
            return HelperInstallResult(succeeded: false, message: "安装包内缺少 singbox-helper：\(helperBinaryPath)")
        }
        HelperPaths.ensureSupportDirectories()
        let uid = getuid()
        let gid = getgid()

        let plist = launchDaemonPlist()
        let plistTemp = HelperPaths.supportDirectory.appendingPathComponent("helper.plist")
        do {
            try plist.write(to: plistTemp, atomically: true, encoding: .utf8)
        } catch {
            return HelperInstallResult(succeeded: false, message: "写入 launchd 配置失败：\(error.localizedDescription)")
        }

        let script = """
        set -e
        mkdir -p /Library/PrivilegedHelperTools
        launchctl bootout system/\(HelperPaths.serviceLabel) 2>/dev/null || true
        rm -f "\(HelperPaths.launchDaemonPlistPath)" "\(HelperPaths.helperInstallPath)" "\(HelperPaths.socketPath)"
        cp "\(helperBinaryPath)" "\(HelperPaths.helperInstallPath)"
        chown root:wheel "\(HelperPaths.helperInstallPath)"
        chmod 755 "\(HelperPaths.helperInstallPath)"
        cp "\(plistTemp.path)" "\(HelperPaths.launchDaemonPlistPath)"
        chown root:wheel "\(HelperPaths.launchDaemonPlistPath)"
        chmod 644 "\(HelperPaths.launchDaemonPlistPath)"
        launchctl bootstrap system "\(HelperPaths.launchDaemonPlistPath)" 2>/dev/null || launchctl load -w "\(HelperPaths.launchDaemonPlistPath)"
        launchctl kickstart -k system/\(HelperPaths.serviceLabel) 2>/dev/null || true
        """

        let result = CommandRunner.runAsAdministrator(script)
        guard result.succeeded else {
            return HelperInstallResult(succeeded: false,
                                       message: "安装失败：\(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        // 等待 socket 就绪
        for _ in 0..<50 {
            if helperReachableWithUID(uid: uid, gid: gid) { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        if ControlClient.helperReachable() {
            return HelperInstallResult(succeeded: true, message: "后台控制服务已安装并运行")
        }
        return HelperInstallResult(succeeded: false,
                                   message: "安装脚本执行完毕，但控制服务未响应，请查看 \(HelperPaths.helperLogPath)")
    }

    public static func uninstall(stopSingBox: Bool) -> HelperInstallResult {
        if stopSingBox, ControlClient.helperReachable() {
            _ = try? ControlClient.send(.stop(), timeout: 15)
        }
        let script = """
        launchctl bootout system/\(HelperPaths.serviceLabel) 2>/dev/null || true
        rm -f "\(HelperPaths.launchDaemonPlistPath)" "\(HelperPaths.helperInstallPath)" "\(HelperPaths.socketPath)" "\(HelperPaths.helperPidPath)"
        exit 0
        """
        let result = CommandRunner.runAsAdministrator(script)
        return HelperInstallResult(succeeded: result.succeeded,
                                   message: result.succeeded ? "后台控制服务已卸载" : result.output)
    }

    private static func helperReachableWithUID(uid: uid_t, gid: gid_t) -> Bool {
        ControlClient.helperReachable()
    }

    public static func launchDaemonPlist() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(HelperPaths.serviceLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(HelperPaths.helperInstallPath)</string>
                <string>--socket</string>
                <string>\(HelperPaths.socketPath)</string>
                <string>--uid</string>
                <string>\(getuid())</string>
                <string>--gid</string>
                <string>\(getgid())</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <dict>
                <key>SuccessfulExit</key>
                <false/>
            </dict>
            <key>StandardOutPath</key>
            <string>\(HelperPaths.helperLogPath)</string>
            <key>StandardErrorPath</key>
            <string>\(HelperPaths.helperLogPath)</string>
            <key>ProcessType</key>
            <string>Interactive</string>
        </dict>
        </plist>
        """
    }
}
