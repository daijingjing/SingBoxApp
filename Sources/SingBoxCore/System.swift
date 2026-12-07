import Foundation

// MARK: - 路径

public enum HelperPaths {
    public static let bundleID = "com.singbox.app"
    public static let helperInstallPath = "/Library/PrivilegedHelperTools/com.singbox.app.helper"
    public static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.singbox.app.helper.plist"
    public static let helperLogPath = "/var/log/com.singbox.app.helper.log"
    public static let helperPidPath = "/var/run/com.singbox.app.helper.pid"
    public static let singboxPidPath = "/var/run/com.singbox.app.singbox.pid"
    public static let serviceLabel = "com.singbox.app.helper"

    /// 用户级支持目录（日志、控制 socket）
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("SingBoxApp", isDirectory: true)
    }

    public static var logDirectory: URL {
        supportDirectory.appendingPathComponent("logs", isDirectory: true)
    }

    public static var socketPath: String {
        supportDirectory.appendingPathComponent("control.sock").path
    }

    public static var singboxLogPath: String {
        logDirectory.appendingPathComponent("sing-box.log").path
    }

    public static func ensureSupportDirectories() {
        for url in [supportDirectory, logDirectory] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o755])
        }
    }
}

// MARK: - 命令执行

public struct CommandResult: Sendable {
    public let status: Int32
    public let output: String
    public var succeeded: Bool { status == 0 }
}

public enum CommandRunner {
    /// 同步执行外部命令，合并 stdout / stderr。
    public static func run(_ executable: String, _ arguments: [String],
                           currentDirectory: String? = nil,
                           timeout: TimeInterval = 30,
                           environment: [String: String]? = nil) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory)
        }
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: "无法执行 \(executable): \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(timeout)
        let semaphore = DispatchSemaphore(value: 0)
        var collected = Data()
        let collectQueue = DispatchQueue(label: "command.read")
        collectQueue.async {
            let handle = pipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                collected.append(chunk)
            }
            semaphore.signal()
        }

        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        _ = semaphore.wait(timeout: .now() + 2)
        let text = String(data: collected, encoding: .utf8) ?? ""
        return CommandResult(status: process.terminationStatus, output: text)
    }

    /// 用 /usr/bin/env 在 PATH 中查找可执行文件
    public static func which(_ name: String) -> String? {
        let result = run("/usr/bin/env", ["sh", "-c", "command -v \(name)"], timeout: 5)
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.succeeded && !path.isEmpty ? path : nil
    }

    /// 以管理员权限执行一段 shell 脚本（会弹出系统授权窗口）
    @discardableResult
    public static func runAsAdministrator(_ script: String) -> CommandResult {
        // 通过 osascript 的 do shell script ... with administrator privileges
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
        return run("/usr/bin/osascript", ["-e", appleScript], timeout: 180)
    }
}

// MARK: - Unix domain socket

public enum UnixSocketError: LocalizedError {
    case createFailed(String)
    case connectFailed(String)
    case bindFailed(String)
    case listenFailed(String)
    case timeout
    case closed
    case peerRejected(String)

    public var errorDescription: String? {
        switch self {
        case .createFailed(let s): return "创建 socket 失败：\(s)"
        case .connectFailed(let s): return "连接控制服务失败：\(s)"
        case .bindFailed(let s): return "绑定 socket 失败：\(s)"
        case .listenFailed(let s): return "监听 socket 失败：\(s)"
        case .timeout: return "等待控制服务响应超时"
        case .closed: return "控制服务断开连接"
        case .peerRejected(let s): return "控制服务拒绝请求：\(s)"
        }
    }
}

public enum UnixSocket {
    public static func makeAddress(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        path.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                    strncpy(dst, cstr, maxLen - 1)
                }
            }
        }
        return addr
    }

    public static func connect(path: String, timeout: TimeInterval = 20) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError.createFailed(String(cString: strerror(errno))) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = makeAddress(path)
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, len)
            }
        }
        if result != 0 {
            let message = String(cString: strerror(errno))
            close(fd)
            throw UnixSocketError.connectFailed(message)
        }
        return fd
    }

    public static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n <= 0 { throw UnixSocketError.closed }
                offset += n
            }
        }
    }

    public static func readLine(fd: Int32, maxBytes: Int = 4 << 20) throws -> Data {
        var buffer = Data()
        var byte: UInt8 = 0
        while buffer.count < maxBytes {
            let n = Darwin.read(fd, &byte, 1)
            if n == 0 { throw UnixSocketError.closed }
            if n < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { throw UnixSocketError.timeout }
                throw UnixSocketError.closed
            }
            if byte == 0x0A { return buffer }
            buffer.append(byte)
        }
        return buffer
    }

    /// 拒绝非预期用户的连接（macOS 上的 LOCAL_PEERCRED）
    public static func peerUID(fd: Int32) -> uid_t? {
        var cred = xucred()
        var len = socklen_t(MemoryLayout<xucred>.size)
        let result = getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len)
        guard result == 0 else { return nil }
        return cred.cr_uid
    }
}

// MARK: - 杂项

public enum AppPaths {
    public static var home: String {
        NSHomeDirectory()
    }

    public static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    public static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public static func fileSize(_ path: String) -> Int64? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return attrs?[.size] as? Int64
    }
}

public enum ByteFormat {
    public static func size(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(max(bytes, 0))
        var index = 0
        while value >= 1024 && index < units.count - 1 {
            value /= 1024
            index += 1
        }
        if index == 0 { return "\(Int(value)) \(units[index])" }
        return String(format: value >= 100 ? "%.0f %@" : "%.1f %@", value, units[index])
    }

    public static func speed(_ bytesPerSecond: Double) -> String {
        size(Int64(bytesPerSecond)) + "/s"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if days > 0 { return "\(days)天\(hours)小时" }
        if hours > 0 { return "\(hours)小时\(minutes)分" }
        if minutes > 0 { return "\(minutes)分\(secs)秒" }
        return "\(secs)秒"
    }
}
