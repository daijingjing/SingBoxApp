import Foundation
import SingBoxCore
import Darwin

// =============================================================================
// singbox-helper
//
// 以 root 身份运行的轻量控制服务（由 launchd 启动）。
// 只接受固定几个命令：status / start / stop / restart / ping。
// 监听 Unix domain socket，socket 归属安装者用户（0600），并校验对端 UID。
// =============================================================================

let runner = SingBoxRunner()
var serverFD: Int32 = -1
let socketPathArg = CommandLine.arguments
let workQueue = DispatchQueue(label: "singbox.helper.connections", attributes: .concurrent)

func argumentValue(_ name: String) -> String? {
    guard let index = socketPathArg.firstIndex(of: name), index + 1 < socketPathArg.count else { return nil }
    return socketPathArg[index + 1]
}

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("[\(formatter.string(from: Date()))] \(message)")
    fflush(stdout)
}

// MARK: - sing-box 进程管理

final class SingBoxRunner {
    private let lock = NSLock()
    private var process: Process?
    private var startedAt: Date?
    private var logHandle: FileHandle?
    private var lastExitDescription: String?

    func statusResponse() -> ControlResponse {
        lock.lock()
        defer { lock.unlock() }
        if let process, process.isRunning {
            return ControlResponse(ok: true, running: true, pid: process.processIdentifier,
                                   startedAt: startedAt?.timeIntervalSince1970, message: lastExitDescription)
        }
        return ControlResponse(ok: true, running: false, message: lastExitDescription)
    }

    func start(config: String, workdir: String, logPath: String, binary: String) -> ControlResponse {
        lock.lock()
        defer { lock.unlock() }

        if let process, process.isRunning {
            return ControlResponse(ok: true, running: true, pid: process.processIdentifier,
                                   startedAt: startedAt?.timeIntervalSince1970, message: "sing-box 已在运行")
        }

        guard FileManager.default.isExecutableFile(atPath: binary) else {
            return .failure("sing-box 可执行文件不存在或不可执行：\(binary)")
        }
        guard FileManager.default.fileExists(atPath: config) else {
            return .failure("配置文件不存在：\(config)")
        }
        if !FileManager.default.fileExists(atPath: workdir) {
            try? FileManager.default.createDirectory(atPath: workdir, withIntermediateDirectories: true)
        }

        let logDir = (logPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil,
                                           attributes: [.posixPermissions: 0o644])
        }
        chmod(logPath, 0o644)

        guard let handle = FileHandle(forWritingAtPath: logPath) else {
            return .failure("无法写入日志文件：\(logPath)")
        }
        handle.seekToEndOfFile()
        self.logHandle = handle

        let banner = "\n========== \(ISO8601DateFormatter().string(from: Date())) 启动 sing-box ==========\n"
        handle.write(banner.data(using: .utf8)!)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = ["run", "-c", config, "-D", workdir]
        proc.currentDirectoryURL = URL(fileURLWithPath: workdir)
        proc.standardOutput = handle
        proc.standardError = handle
        proc.standardInput = FileHandle.nullDevice
        proc.environment = ProcessInfo.processInfo.environment

        proc.terminationHandler = { [weak self] finished in
            let description = "sing-box 已退出（状态码 \(finished.terminationStatus)）"
            guard let self else { return }
            self.lock.lock()
            if self.process === finished { self.process = nil }
            self.lastExitDescription = description
            try? FileManager.default.removeItem(atPath: HelperPaths.singboxPidPath)
            if let handle = self.logHandle {
                let line = "\n========== \(ISO8601DateFormatter().string(from: Date())) \(description) ==========\n"
                handle.write(line.data(using: .utf8)!)
            }
            self.lock.unlock()
            log(description)
        }

        do {
            try proc.run()
        } catch {
            return .failure("启动 sing-box 失败：\(error.localizedDescription)")
        }

        process = proc
        startedAt = Date()
        let pid = proc.processIdentifier
        try? "\(pid)".write(toFile: HelperPaths.singboxPidPath, atomically: true, encoding: .utf8)
        chmod(HelperPaths.singboxPidPath, 0o644)
        log("已启动 sing-box pid=\(pid) config=\(config)")

        // 等待 1.2 秒确认进程没有立刻退出（例如配置错误）
        let deadline = Date().addingTimeInterval(1.2)
        while Date() < deadline {
            if !proc.isRunning { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        if !proc.isRunning {
            process = nil
            let tail = SingBoxRunner.tail(path: logPath, bytes: 4000)
            let message = "sing-box 启动后立即退出，请检查配置。\n" + tail
            lastExitDescription = message
            return .failure(message)
        }

        return ControlResponse(ok: true, running: true, pid: pid,
                               startedAt: startedAt?.timeIntervalSince1970, message: "已启动")
    }

    func stop() -> ControlResponse {
        lock.lock()
        guard let proc = process else {
            lock.unlock()
            return ControlResponse(ok: true, running: false, message: "sing-box 未在运行")
        }
        lock.unlock()

        if !proc.isRunning {
            lock.lock(); process = nil; lock.unlock()
            return ControlResponse(ok: true, running: false, message: "sing-box 未在运行")
        }

        let pid = proc.processIdentifier
        log("正在停止 sing-box pid=\(pid)")
        proc.terminate() // SIGTERM

        let deadline = Date().addingTimeInterval(8)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            log("SIGTERM 超时，强制结束 pid=\(pid)")
            kill(pid, SIGKILL)
            let killDeadline = Date().addingTimeInterval(3)
            while proc.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

        lock.lock()
        if self.process === proc { self.process = nil }
        try? FileManager.default.removeItem(atPath: HelperPaths.singboxPidPath)
        lock.unlock()
        return ControlResponse(ok: true, running: false, message: "已停止")
    }

    func shutdown() {
        _ = stop()
        try? FileManager.default.removeItem(atPath: HelperPaths.singboxPidPath)
        if let handle = logHandle { try? handle.close() }
        logHandle = nil
    }

    static func tail(path: String, bytes: Int) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

// MARK: - 请求处理

func handle(_ request: ControlRequest) -> ControlResponse {
    switch request.cmd {
    case "ping":
        return ControlResponse(ok: true, running: runner.statusResponse().running, message: "pong")
    case "status":
        return runner.statusResponse()
    case "start":
        guard let config = request.config, let workdir = request.workdir,
              let logPath = request.log, let binary = request.binary else {
            return .failure("start 缺少参数")
        }
        return runner.start(config: config, workdir: workdir, logPath: logPath, binary: binary)
    case "stop":
        return runner.stop()
    case "restart":
        guard let config = request.config, let workdir = request.workdir,
              let logPath = request.log, let binary = request.binary else {
            return .failure("restart 缺少参数")
        }
        _ = runner.stop()
        return runner.start(config: config, workdir: workdir, logPath: logPath, binary: binary)
    case "clearlog":
        guard let logPath = request.log else { return .failure("clearlog 缺少 log 参数") }
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil, attributes: [.posixPermissions: 0o644])
        }
        do {
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: logPath))
            try handle.truncate(atOffset: 0)
            try? handle.close()
            chmod(logPath, 0o644)
            return ControlResponse(ok: true, message: "日志已清空")
        } catch {
            return .failure("清空日志失败：\(error.localizedDescription)")
        }
    case "shutdown":
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            runner.shutdown()
            exit(0)
        }
        return ControlResponse(ok: true, message: "正在退出")
    default:
        return .failure("未知命令：\(request.cmd)")
    }
}

func serveClient(_ fd: Int32, expectedUID: uid_t) {
    defer { close(fd) }
    setSocketTimeout(fd, seconds: 60)

    if expectedUID != 0, let peer = UnixSocket.peerUID(fd: fd), peer != expectedUID {
        let response = ControlResponse.failure("调用者 UID \(peer) 未授权")
        if let data = try? JSONEncoder().encode(response) {
            try? UnixSocket.writeAll(fd: fd, data: data + Data([0x0A]))
        }
        log("拒绝来自 uid=\(peer) 的连接")
        return
    }

    do {
        let line = try UnixSocket.readLine(fd: fd)
        let request = try JSONDecoder().decode(ControlRequest.self, from: line)
        let response = handle(request)
        let encoded = try JSONEncoder().encode(response)
        try UnixSocket.writeAll(fd: fd, data: encoded + Data([0x0A]))
    } catch {
        let response = ControlResponse.failure("处理请求失败：\(error.localizedDescription)")
        if let data = try? JSONEncoder().encode(response) {
            try? UnixSocket.writeAll(fd: fd, data: data + Data([0x0A]))
        }
    }
}

func setSocketTimeout(_ fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
}

// MARK: - 启动

let socketPath = argumentValue("--socket") ?? HelperPaths.socketPath
let expectedUID = uid_t(argumentValue("--uid") ?? String(getuid())) ?? getuid()
let expectedGID = gid_t(argumentValue("--gid") ?? String(getgid())) ?? getgid()

signal(SIGPIPE, SIG_IGN)

// 已有实例在运行则直接退出
if AppPaths.exists(socketPath), let fd = try? UnixSocket.connect(path: socketPath, timeout: 1) {
    close(fd)
    log("已有实例在监听 \(socketPath)，退出")
    exit(0)
}

HelperPaths.ensureSupportDirectories()
try? FileManager.default.createDirectory(atPath: (socketPath as NSString).deletingLastPathComponent,
                                         withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o755])
unlink(socketPath)

serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
guard serverFD >= 0 else {
    log("创建 socket 失败：\(String(cString: strerror(errno)))")
    exit(1)
}

var address = UnixSocket.makeAddress(socketPath)
let addressLength = socklen_t(MemoryLayout<sockaddr_un>.size)
let bindResult = withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        Darwin.bind(serverFD, sa, addressLength)
    }
}
guard bindResult == 0 else {
    log("绑定 socket 失败：\(String(cString: strerror(errno)))")
    exit(1)
}
chmod(socketPath, 0o600)
chown(socketPath, expectedUID, expectedGID)

guard listen(serverFD, 16) == 0 else {
    log("监听 socket 失败：\(String(cString: strerror(errno)))")
    exit(1)
}

try? "\(getpid())".write(toFile: HelperPaths.helperPidPath, atomically: true, encoding: .utf8)
log("控制服务已启动 pid=\(getpid()) socket=\(socketPath) uid=\(expectedUID)")

signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler {
    log("收到 SIGTERM，正在退出")
    runner.shutdown()
    unlink(socketPath)
    exit(0)
}
termSource.resume()
let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
intSource.setEventHandler {
    runner.shutdown()
    unlink(socketPath)
    exit(0)
}
intSource.resume()

// 接受连接放在后台线程，主线程跑 RunLoop 以处理 SIGTERM / SIGINT
DispatchQueue.global().async {
    while true {
        var clientAddress = sockaddr_un()
        var clientLength = socklen_t(MemoryLayout<sockaddr_un>.size)
        let clientFD = withUnsafeMutablePointer(to: &clientAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.accept(serverFD, sa, &clientLength)
            }
        }
        if clientFD < 0 {
            if errno == EINTR { continue }
            if errno == EBADF || errno == EINVAL { break }
            log("accept 失败：\(String(cString: strerror(errno)))")
            Thread.sleep(forTimeInterval: 0.2)
            continue
        }
        workQueue.async {
            serveClient(clientFD, expectedUID: expectedUID)
        }
    }
}

RunLoop.main.run()
