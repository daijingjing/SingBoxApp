import Foundation

// MARK: - Clash API 客户端
//
// sing-box 的 experimental.clash_api 提供了 /connections、/traffic 等接口，
// 用来做流量、连接数、内存等运行统计。

public struct ClashEndpoint: Sendable, Equatable {
    public var baseURL: URL
    public var secret: String

    public init(baseURL: URL, secret: String) {
        self.baseURL = baseURL
        self.secret = secret
    }

    /// 从 sing-box 配置里解析出 Clash API 地址
    public static func from(config: JSONValue) -> ClashEndpoint? {
        let controller = config["experimental"]["clash_api"]["external_controller"].string
            ?? config["experimental"]["clash_api"]["external_controller"].displayText
        let trimmed = (controller ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var raw = trimmed
        if !raw.contains("://") { raw = "http://" + raw }
        guard let url = URL(string: raw.hasSuffix("/") ? String(raw.dropLast()) : raw) else { return nil }
        let secret = config["experimental"]["clash_api"]["secret"].string ?? ""
        return ClashEndpoint(baseURL: url, secret: secret)
    }

    public static let fallback = ClashEndpoint(baseURL: URL(string: "http://127.0.0.1:9090")!, secret: "")
}

public struct ConnectionDetail: Identifiable, Sendable {
    public init(id: String, host: String, network: String, type: String, chains: String,
                download: Int64, upload: Int64, start: Date?) {
        self.id = id
        self.host = host
        self.network = network
        self.type = type
        self.chains = chains
        self.download = download
        self.upload = upload
        self.start = start
    }

    public var id: String
    public var host: String
    public var network: String
    public var type: String
    public var chains: String
    public var download: Int64
    public var upload: Int64
    public var start: Date?
}

public struct ConnectionsSummary: Sendable {
    public init(downloadTotal: Int64, uploadTotal: Int64, activeConnections: Int, memory: Int64,
                downloadSpeed: Double, uploadSpeed: Double, rows: [ConnectionDetail]) {
        self.downloadTotal = downloadTotal
        self.uploadTotal = uploadTotal
        self.activeConnections = activeConnections
        self.memory = memory
        self.downloadSpeed = downloadSpeed
        self.uploadSpeed = uploadSpeed
        self.rows = rows
    }

    public var downloadTotal: Int64
    public var uploadTotal: Int64
    public var activeConnections: Int
    public var memory: Int64
    public var downloadSpeed: Double
    public var uploadSpeed: Double
    public var rows: [ConnectionDetail]

    public static let zero = ConnectionsSummary(downloadTotal: 0, uploadTotal: 0, activeConnections: 0,
                                                memory: 0, downloadSpeed: 0, uploadSpeed: 0, rows: [])
}

public enum ClashClientError: LocalizedError {
    case badStatus(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .badStatus(let code): return "Clash API 返回 HTTP \(code)（请确认配置里已启用 experimental.clash_api）"
        case .invalidResponse: return "Clash API 响应无法解析"
        }
    }
}

public enum ClashClient {
    private static func request(_ endpoint: ClashEndpoint, path: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: endpoint.baseURL.appendingPathComponent(path))
        request.timeoutInterval = timeout
        if !endpoint.secret.isEmpty {
            request.setValue("Bearer \(endpoint.secret)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func connections(endpoint: ClashEndpoint, timeout: TimeInterval = 4) async throws -> ConnectionsSummary {
        let (data, response) = try await URLSession.shared.data(for: request(endpoint, path: "/connections", timeout: timeout))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClashClientError.badStatus(http.statusCode)
        }
        guard let root = try? JSONValue.parse(data: data), let dict = root.object else {
            throw ClashClientError.invalidResponse
        }
        let downloadTotal = Int64(dict["downloadTotal"]?.double ?? 0)
        let uploadTotal = Int64(dict["uploadTotal"]?.double ?? 0)
        let memory = Int64(dict["memory"]?.double ?? 0)
        var rows: [ConnectionDetail] = []
        for item in dict["connections"]?.array ?? [] {
            let metadata = item["metadata"] ?? .object([:])
            let host = metadata["host"].string ?? metadata["destinationIP"].string ?? ""
            let port = metadata["destinationPort"].displayText
            let chains = (item["chains"].stringList).joined(separator: " → ")
            rows.append(ConnectionDetail(
                id: item["id"].string ?? UUID().uuidString,
                host: port.isEmpty ? host : "\(host):\(port)",
                network: metadata["network"].string ?? "",
                type: metadata["type"].string ?? "",
                chains: chains,
                download: Int64(item["download"].double ?? 0),
                upload: Int64(item["upload"].double ?? 0),
                start: item["start"].string.flatMap { ISO8601DateFormatter().date(from: $0) }))
        }
        rows.sort { ($0.download + $0.upload) > ($1.download + $1.upload) }
        return ConnectionsSummary(downloadTotal: downloadTotal, uploadTotal: uploadTotal,
                                  activeConnections: rows.count, memory: memory,
                                  downloadSpeed: 0, uploadSpeed: 0, rows: rows)
    }

    public static func version(endpoint: ClashEndpoint, timeout: TimeInterval = 4) async throws -> String {
        let (data, response) = try await URLSession.shared.data(for: request(endpoint, path: "/version", timeout: timeout))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClashClientError.badStatus(http.statusCode)
        }
        guard let root = try? JSONValue.parse(data: data) else { throw ClashClientError.invalidResponse }
        return root["version"].string ?? "sing-box"
    }

    /// 关闭所有连接（切换配置后可用）
    public static func closeAllConnections(endpoint: ClashEndpoint) async throws {
        var req = request(endpoint, path: "/connections", timeout: 5)
        req.httpMethod = "DELETE"
        _ = try await URLSession.shared.data(for: req)
    }
}

// MARK: - 网络下载

public struct DownloadResult: Sendable {
    public let data: Data
    public let contentType: String?
}

public enum Downloader {
    /// proxy 形如 "127.0.0.1:1080"
    public static func fetch(urlString: String, proxy: String? = nil,
                             timeout: TimeInterval = 60) async throws -> DownloadResult {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        // 有代理时用系统自带的 curl，SOCKS 代理支持更可靠
        if let proxy, !proxy.isEmpty {
            let tempPath = NSTemporaryDirectory() + "singbox-download-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: tempPath) }
            let result = runCurl(urlString: urlString, proxy: proxy, timeout: timeout, outputPath: tempPath)
            guard result.status == 0 else {
                throw NSError(domain: "Downloader", code: Int(result.status),
                              userInfo: [NSLocalizedDescriptionKey: "下载失败：\(result.output.suffix(300))"])
            }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: tempPath)), !data.isEmpty else {
                throw NSError(domain: "Downloader", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "下载结果为空"])
            }
            return DownloadResult(data: data, contentType: nil)
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        if let proxy, !proxy.isEmpty, let colon = proxy.lastIndex(of: ":") {
            let host = String(proxy[proxy.startIndex..<colon])
            let port = Int(proxy[proxy.index(after: colon)...]) ?? 1080
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesSOCKSEnable as String: 1,
                kCFNetworkProxiesSOCKSProxy as String: host,
                kCFNetworkProxiesSOCKSPort as String: port,
                "HTTPSEnable": 1,
                "HTTPSProxy": host,
                "HTTPSPort": port,
                "HTTPEnable": 1,
                "HTTPProxy": host,
                "HTTPPort": port,
            ]
        }

        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse {
            guard (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "Downloader", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(urlString)"])
            }
        }
        return DownloadResult(data: data, contentType: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"))
    }

    private static func runCurl(urlString: String, proxy: String, timeout: TimeInterval,
                                outputPath: String) -> CommandResult {
        let proxyURL = proxy.contains("://") ? proxy : "socks5h://\(proxy)"
        return CommandRunner.run("/usr/bin/curl", [
            "-L", "--fail", "--silent", "--show-error",
            "--connect-timeout", "20",
            "--max-time", String(Int(timeout)),
            "--retry", "2",
            "--proxy", proxyURL,
            "-o", outputPath,
            urlString,
        ], timeout: timeout + 30)
    }
}
