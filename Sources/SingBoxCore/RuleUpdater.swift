import Foundation

// MARK: - 规则集更新
//
// 支持更新：
//   - geosite / geoip 的二进制 .srs（来自 SagerNet/sing-geosite、SagerNet/sing-geoip）
//   - gfwlist（下载 base64 列表并转换成 sing-box source 格式 rule-set）

public struct RuleSetTask: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case geosite
        case geoip
        case gfwlist
        case remoteInConfig

        public var title: String {
            switch self {
            case .geosite: return "geosite"
            case .geoip: return "geoip"
            case .gfwlist: return "gfwlist"
            case .remoteInConfig: return "远程规则集"
            }
        }
    }

    public let id = UUID()
    public var tag: String
    public var kind: Kind
    public var url: String
    /// nil 表示由 sing-box 自己维护（remote 类型）
    public var destination: String?
    public var note: String
    public var currentSize: Int64?

    public var isDownloadable: Bool { destination != nil }
}

public struct RuleUpdateOutcome: Sendable {
    public var tag: String
    public var succeeded: Bool
    public var message: String
    public var newSize: Int64?
}

public enum RuleUpdater {
    public static let geositeBase = "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set"
    public static let geoipBase = "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set"
    public static let gfwlistURL = "https://raw.githubusercontent.com/gfwlist/gfwlist/master/gfwlist.txt"

    public static let suggestedGeosite = [
        "geosite-cn", "geosite-geolocation-!cn", "geosite-openai", "geosite-anthropic",
        "geosite-google", "geosite-youtube", "geosite-netflix", "geosite-disney",
        "geosite-telegram", "geosite-twitter", "geosite-facebook", "geosite-instagram",
        "geosite-github", "geosite-apple", "geosite-microsoft", "geosite-amazon",
        "geosite-category-ads-all", "geosite-category-ai-!cn",
    ]

    public static let suggestedGeoip = [
        "geoip-cn", "geoip-us", "geoip-jp", "geoip-hk", "geoip-tw",
        "geoip-sg", "geoip-kr", "geoip-google", "geoip-telegram", "geoip-twitter",
    ]

    public static func url(for tag: String, kind: RuleSetTask.Kind) -> String {
        switch kind {
        case .geosite: return "\(geositeBase)/\(tag).srs"
        case .geoip: return "\(geoipBase)/\(tag).srs"
        case .gfwlist: return gfwlistURL
        case .remoteInConfig: return ""
        }
    }

    /// 扫描配置中的 route.rule_set，生成更新计划
    public static func tasks(config: JSONValue) -> [RuleSetTask] {
        var result: [RuleSetTask] = []
        let sets = config["route"]["rule_set"].array ?? []
        for item in sets {
            guard let tag = item["tag"].string else { continue }
            let type = item["type"].string ?? "local"
            let format = item["format"].string ?? "binary"
            let path = item["path"].string

            if type == "remote" {
                let url = item["url"].string ?? ""
                let interval = item["update_interval"].string
                result.append(RuleSetTask(
                    tag: tag, kind: .remoteInConfig, url: url, destination: nil,
                    note: interval == nil ? "远程规则集（由 sing-box 自动下载）" : "远程规则集，sing-box 每 \(interval!) 自动更新",
                    currentSize: nil))
                continue
            }

            if type == "inline" {
                result.append(RuleSetTask(tag: tag, kind: .geosite, url: "", destination: nil,
                                          note: "内联规则集，不涉及文件更新", currentSize: nil))
                continue
            }

            guard type == "local" else { continue }
            guard let path, !path.isEmpty else {
                result.append(RuleSetTask(tag: tag, kind: .geosite, url: "", destination: nil,
                                          note: "本地规则集缺少 path，无法更新", currentSize: nil))
                continue
            }

            if format == "source", tag.lowercased().contains("gfwlist") {
                result.append(RuleSetTask(
                    tag: tag, kind: .gfwlist, url: gfwlistURL, destination: path,
                    note: "下载 gfwlist 并转换为 source 规则集", currentSize: AppPaths.fileSize(path)))
                continue
            }

            if format == "source" {
                result.append(RuleSetTask(tag: tag, kind: .geosite, url: "", destination: nil,
                                          note: "source 格式规则集不支持自动更新（可改为 binary .srs）",
                                          currentSize: AppPaths.fileSize(path)))
                continue
            }

            let kind: RuleSetTask.Kind = tag.lowercased().hasPrefix("geoip") ? .geoip : .geosite
            result.append(RuleSetTask(
                tag: tag, kind: kind, url: url(for: tag, kind: kind), destination: path,
                note: "\(kind.title) 二进制规则集", currentSize: AppPaths.fileSize(path)))
        }
        return result
    }

    /// 直接为某个目录生成“新增规则集”的任务
    public static func catalogTask(tag: String, kind: RuleSetTask.Kind, directory: String) -> RuleSetTask {
        let path = (directory as NSString).appendingPathComponent("\(tag).srs")
        return RuleSetTask(tag: tag, kind: kind, url: url(for: tag, kind: kind), destination: path,
                           note: "\(kind.title) → \(path)", currentSize: AppPaths.fileSize(path))
    }

    public static func update(_ task: RuleSetTask, proxy: String?) async -> RuleUpdateOutcome {
        guard let destination = task.destination else {
            return RuleUpdateOutcome(tag: task.tag, succeeded: false, message: "该规则集无需手动下载", newSize: nil)
        }

        do {
            let downloaded = try await Downloader.fetch(urlString: task.url, proxy: proxy)
            let data: Data
            switch task.kind {
            case .gfwlist:
                guard let text = String(data: downloaded.data, encoding: .utf8) else {
                    throw NSError(domain: "RuleUpdater", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "gfwlist 内容不是 UTF-8 文本"])
                }
                let listText = GfwlistConverter.decodeIfBase64(text)
                let converted = GfwlistConverter.convert(listText)
                data = Data(converted.prettyJSON().utf8)
            default:
                data = downloaded.data
                if data.count < 16 {
                    throw NSError(domain: "RuleUpdater", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "下载内容过短，可能不是有效的规则集"])
                }
                if let head = String(data: data.prefix(8), encoding: .ascii), head.hasPrefix("<") {
                    throw NSError(domain: "RuleUpdater", code: 3,
                                  userInfo: [NSLocalizedDescriptionKey: "服务器返回了网页而不是规则集文件"])
                }
            }

            let directory = (destination as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let temp = destination + ".download"
            try data.write(to: URL(fileURLWithPath: temp))
            _ = try? FileManager.default.removeItem(atPath: destination)
            try FileManager.default.moveItem(atPath: temp, toPath: destination)

            return RuleUpdateOutcome(tag: task.tag, succeeded: true,
                                     message: "已更新 \(task.tag)（\(ByteFormat.size(Int64(data.count)))）",
                                     newSize: Int64(data.count))
        } catch {
            return RuleUpdateOutcome(tag: task.tag, succeeded: false,
                                     message: "更新 \(task.tag) 失败：\(error.localizedDescription)",
                                     newSize: nil)
        }
    }
}

// MARK: - gfwlist → sing-box source rule-set

public enum GfwlistConverter {
    public static func decodeIfBase64(_ text: String) -> String {
        let compact = text.components(separatedBy: .whitespacesAndNewlines).joined()
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard !compact.isEmpty,
              compact.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              let data = Data(base64Encoded: compact, options: [.ignoreUnknownCharacters]),
              let decoded = String(data: data, encoding: .utf8),
              decoded.contains("[AutoProxy") || decoded.contains("||") || decoded.hasPrefix("!")
        else {
            return text
        }
        return decoded
    }

    public static func convert(_ text: String) -> JSONValue {
        var domainSuffix = Set<String>()
        var domain = Set<String>()
        var domainRegex = Set<String>()

        func toRegex(_ pattern: String) -> String {
            var out = "^"
            for ch in pattern {
                if ch == "*" {
                    out += ".*"
                } else if "\\^$.|?+()[]{}".contains(ch) {
                    out += "\\\(ch)"
                } else {
                    out += String(ch)
                }
            }
            return out + "$"
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let raw = rawLine.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty || raw.hasPrefix("!") || raw.hasPrefix("[") || raw.hasPrefix("@@") { continue }

            if raw.hasPrefix("|http://") || raw.hasPrefix("|https://") {
                let candidate = String(raw.dropFirst())
                guard let host = URL(string: candidate)?.host?.lowercased(), !host.isEmpty else { continue }
                if isIPv4(host) { continue }
                if host.contains("*") { domainRegex.insert(toRegex(host)) } else { domain.insert(host) }
                continue
            }

            if raw.hasPrefix("||") {
                var value = String(raw.dropFirst(2))
                if let cut = value.firstIndex(where: { $0 == "^" || $0 == "/" || $0 == "|" }) {
                    value = String(value[value.startIndex..<cut])
                }
                if value.hasPrefix("*.") { value = String(value.dropFirst(2)) }
                guard !value.isEmpty else { continue }
                if value.contains("*") { domainRegex.insert(toRegex(value)) } else { domainSuffix.insert(value) }
                continue
            }

            if raw.hasPrefix("/") && raw.hasSuffix("/") && raw.count > 2 {
                let body = String(raw.dropFirst().dropLast())
                if body.contains("://") { continue }
                domainRegex.insert(body)
                continue
            }

            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*")
            if raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
                if raw.contains("*") {
                    domainRegex.insert(toRegex(String(raw.drop(while: { $0 == "*" || $0 == "." }))))
                } else {
                    domainSuffix.insert(String(raw.drop(while: { $0 == "." })))
                }
            }
        }

        var rules: [JSONValue] = []
        if !domainSuffix.isEmpty {
            rules.append(.object(["domain_suffix": .array(domainSuffix.sorted().map { .string($0) })]))
        }
        if !domain.isEmpty {
            rules.append(.object(["domain": .array(domain.sorted().map { .string($0) })]))
        }
        if !domainRegex.isEmpty {
            rules.append(.object(["domain_regex": .array(domainRegex.sorted().map { .string($0) })]))
        }
        return .object([
            "version": .number(1),
            "rules": .array(rules),
        ])
    }

    private static func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let number = Int(part), (0...255).contains(number) else { return false }
            return Int(part) != nil
        }
    }
}
