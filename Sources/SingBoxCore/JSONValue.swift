import Foundation

/// 一个通用的 JSON 值模型。
///
/// 配置编辑器不把 sing-box 配置映射成强类型 struct（那样会丢掉未知字段，
/// 而 sing-box 新版本字段变化很快），而是直接在这棵 JSON 树上做增删改，
/// 只对需要编辑的节点使用“字段表单”。
public indirect enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: - Codable

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let v = try? container.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? container.decode(Double.self) {
            self = .number(v)
        } else if let v = try? container.decode(String.self) {
            self = .string(v)
        } else if let v = try? container.decode([JSONValue].self) {
            self = .array(v)
        } else if let v = try? container.decode([String: JSONValue].self) {
            self = .object(v)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "不支持的 JSON 值")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .number(let v):
            if v.rounded(.towardZero) == v, abs(v) < 9e15 {
                try container.encode(Int64(v))
            } else {
                try container.encode(v)
            }
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}

// MARK: - 构造 / 解析

public extension JSONValue {
    static func parse(_ text: String) throws -> JSONValue {
        guard let data = text.data(using: .utf8) else {
            throw JSONError.invalidEncoding
        }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func parse(data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    var object: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    var array: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var bool: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    var double: Double? {
        if case .number(let v) = self { return v }
        return nil
    }

    var int: Int? {
        if case .number(let v) = self, v.rounded() == v { return Int(v) }
        return nil
    }

    /// 字符串数组（也接受单个字符串）
    var stringList: [String] {
        switch self {
        case .string(let s): return [s]
        case .array(let items): return items.compactMap { $0.string }
        default: return []
        }
    }

    /// 便于 UI 显示：标量返回字面量，复合类型返回紧凑 JSON
    var displayText: String {
        switch self {
        case .null: return ""
        case .bool(let v): return v ? "true" : "false"
        case .number(let v):
            if v.rounded(.towardZero) == v, abs(v) < 9e15 { return String(Int64(v)) }
            return String(v)
        case .string(let v): return v
        case .array, .object: return compactJSON
        }
    }
}

public enum JSONError: LocalizedError {
    case invalidEncoding

    public var errorDescription: String? {
        switch self {
        case .invalidEncoding: return "文本无法按 UTF-8 编码"
        }
    }
}

// MARK: - 下标访问

public extension JSONValue {
    /// 同时支持 "tag" 这样的键和 "tls.utls.fingerprint" 这样的点号路径；
    /// 纯数字段在路径中视为数组下标。
    subscript(_ key: String) -> JSONValue {
        get {
            guard !key.isEmpty else { return self }
            let components = key.contains(".") ? JSONValue.parsePath(key) : [.key(key)]
            return value(at: components)
        }
        set {
            guard !key.isEmpty else { self = newValue; return }
            let components = key.contains(".") ? JSONValue.parsePath(key) : [.key(key)]
            setValue(newValue, at: components)
        }
    }

    subscript(index: Int) -> JSONValue {
        get {
            if case .array(let items) = self, items.indices.contains(index) {
                return items[index]
            }
            return .null
        }
        set {
            var items: [JSONValue]
            if case .array(let a) = self {
                items = a
            } else if self.isNull {
                items = []
            } else {
                return
            }
            if newValue.isNull {
                if items.indices.contains(index) { items.remove(at: index) }
            } else {
                while items.count <= index { items.append(.null) }
                items[index] = newValue
            }
            self = .array(items)
        }
    }

    /// 从点号路径读取，缺失时返回 nil
    func valueIfExists(_ path: String) -> JSONValue? {
        var current: JSONValue = self
        for component in JSONValue.parsePath(path) {
            switch component {
            case .key(let k):
                guard case .object(let dict) = current, let next = dict[k] else { return nil }
                current = next
            case .index(let i):
                guard case .array(let items) = current, items.indices.contains(i) else { return nil }
                current = items[i]
            }
        }
        return current
    }

    mutating func remove(_ path: String) {
        let components = JSONValue.parsePath(path)
        guard !components.isEmpty else { self = .null; return }
        removeValue(at: components)
    }

    private mutating func removeValue(at components: [JSONValue.PathComponent]) {
        guard let first = components.first else { return }
        if components.count == 1 {
            switch first {
            case .key(let k):
                if case .object(var dict) = self { dict.removeValue(forKey: k); self = .object(dict) }
            case .index(let i):
                if case .array(var items) = self, items.indices.contains(i) { items.remove(at: i); self = .array(items) }
            }
            return
        }
        let rest = Array(components.dropFirst())
        switch first {
        case .key(let k):
            guard case .object(var dict) = self, var child = dict[k] else { return }
            child.removeValue(at: rest)
            if child.isNull { dict.removeValue(forKey: k) } else { dict[k] = child }
            self = .object(dict)
        case .index(let i):
            guard case .array(var items) = self, items.indices.contains(i) else { return }
            var child = items[i]
            child.removeValue(at: rest)
            items[i] = child
            self = .array(items)
        }
    }

    enum PathComponent: Equatable {
        case key(String)
        case index(Int)
    }

    static func parsePath(_ path: String) -> [PathComponent] {
        guard !path.isEmpty else { return [] }
        return path.split(separator: ".", omittingEmptySubsequences: false).map { part in
            if let i = Int(part) { return .index(i) }
            return .key(String(part))
        }
    }

    func value(at components: [PathComponent]) -> JSONValue {
        var current = self
        for component in components {
            switch component {
            case .key(let k):
                guard case .object(let dict) = current, let next = dict[k] else { return .null }
                current = next
            case .index(let i):
                guard case .array(let items) = current, items.indices.contains(i) else { return .null }
                current = items[i]
            }
        }
        return current
    }

    mutating func setValue(_ value: JSONValue, at components: [PathComponent]) {
        guard let first = components.first else { self = value; return }
        if components.count == 1 {
            switch first {
            case .key(let k):
                var dict = self.object ?? [:]
                if value.isNull {
                    dict.removeValue(forKey: k)
                } else {
                    dict[k] = value
                }
                self = .object(dict)
            case .index(let i):
                var items = self.array ?? []
                if value.isNull {
                    if items.indices.contains(i) { items.remove(at: i) }
                } else {
                    while items.count <= i { items.append(.null) }
                    items[i] = value
                }
                self = .array(items)
            }
            return
        }
        let rest = Array(components.dropFirst())
        switch first {
        case .key(let k):
            var dict: [String: JSONValue] = {
                if case .object(let d) = self { return d }
                return [:]
            }()
            var child = dict[k] ?? .null
            child.setValue(value, at: rest)
            if child.isNull { dict.removeValue(forKey: k) } else { dict[k] = child }
            self = .object(dict)
        case .index(let i):
            var items: [JSONValue] = {
                if case .array(let a) = self { return a }
                return []
            }()
            while items.count <= i { items.append(.null) }
            var child = items[i]
            child.setValue(value, at: rest)
            items[i] = child
            self = .array(items)
        }
    }

    // MARK: 便捷写入

    mutating func setString(_ path: String, _ value: String?) {
        self[path] = (value?.isEmpty ?? true) ? .null : .string(value!)
    }

    mutating func setInt(_ path: String, _ value: Int?) {
        self[path] = value.map { .number(Double($0)) } ?? .null
    }

    mutating func setBool(_ path: String, _ value: Bool?) {
        self[path] = value.map { .bool($0) } ?? .null
    }

    mutating func setList(_ path: String, _ values: [String]) {
        let trimmed = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self[path] = trimmed.isEmpty ? .null : .array(trimmed.map { .string($0) })
    }

    mutating func setJSON(_ path: String, _ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            self[path] = .null
        } else {
            self[path] = try JSONValue.parse(trimmed)
        }
    }
}

// MARK: - 序列化

public extension JSONValue {
    /// 紧凑 JSON（用于显示 / 单行文本）
    var compactJSON: String {
        switch self {
        case .null: return "null"
        case .bool(let v): return v ? "true" : "false"
        case .number(let v):
            if v.rounded(.towardZero) == v, abs(v) < 9e15 { return String(Int64(v)) }
            return String(v)
        case .string(let v): return JSONValue.quote(v)
        case .array(let items): return "[" + items.map { $0.compactJSON }.joined(separator: ",") + "]"
        case .object(let dict):
            let keys = JSONValue.orderedKeys(dict)
            return "{" + keys.map { "\(JSONValue.quote($0)):\(dict[$0]!.compactJSON)" }.joined(separator: ",") + "}"
        }
    }

    /// 便于阅读的多行 JSON，缩进 2 空格
    func prettyJSON(indent: Int = 2) -> String {
        func scalarArray(_ items: [JSONValue]) -> String? {
            var parts: [String] = []
            for item in items {
                switch item {
                case .array, .object: return nil
                default: parts.append(item.compactJSON)
                }
            }
            let inline = "[" + parts.joined(separator: ", ") + "]"
            return inline.count <= 72 ? inline : nil
        }

        func render(_ value: JSONValue, level: Int) -> String {
            let pad = String(repeating: " ", count: level * indent)
            let childPad = String(repeating: " ", count: (level + 1) * indent)
            switch value {
            case .array(let items):
                if items.isEmpty { return "[]" }
                if let inline = scalarArray(items) { return inline }
                return "[\n" + items.map { childPad + render($0, level: level + 1) }.joined(separator: ",\n") + "\n" + pad + "]"
            case .object(let dict):
                if dict.isEmpty { return "{}" }
                let keys = JSONValue.orderedKeys(dict)
                let body = keys.map { key -> String in
                    let encodedKey = JSONValue.quote(key)
                    let rendered = render(dict[key]!, level: level + 1)
                    if rendered.hasPrefix("{") || rendered.hasPrefix("[") {
                        return childPad + encodedKey + ": " + rendered
                    }
                    return childPad + encodedKey + ": " + rendered
                }.joined(separator: ",\n")
                return "{\n" + body + "\n" + pad + "}"
            default:
                return value.compactJSON
            }
        }
        return render(self, level: 0) + "\n"
    }

    static func quote(_ string: String) -> String {
        var out = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// 输出时常用的键顺序，让配置文件读起来更自然
    static func orderedKeys(_ dict: [String: JSONValue]) -> [String] {
        let priority: [String] = [
            "version", "log", "dns", "inbounds", "outbounds", "endpoints",
            "route", "experimental", "type", "tag", "format", "path", "url",
            "update_interval", "download_detour", "server", "server_port",
            "listen", "listen_port", "uuid", "password", "user", "method", "flow",
            "network", "transport", "tls", "utls", "reality", "address",
            "private_key", "private_key_path", "private_key_passphrase", "public_key",
            "host_key", "host_key_algorithms", "client_version", "cipher", "mac",
            "kex_algorithm", "pre_shared_key", "peers", "system",
            "mtu", "reserved", "allowed_ips", "persistent_keepalive_interval",
            "detour", "domain_resolver", "enabled", "action", "inbound",
            "outbound", "rule_set", "rules", "final", "strategy",
        ]
        let priorityIndex = Dictionary(uniqueKeysWithValues: priority.enumerated().map { ($1, $0) })
        return dict.keys.sorted { a, b in
            let pa = priorityIndex[a] ?? Int.max
            let pb = priorityIndex[b] ?? Int.max
            if pa != pb { return pa < pb }
            return a < b
        }
    }
}
