import Foundation
import SwiftUI
import SingBoxCore

// MARK: - 设置

@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    private let persist: Bool

    @Published var singboxBinary: String {
        didSet { if persist { defaults.set(singboxBinary, forKey: "singboxBinary") } }
    }
    @Published var configPath: String {
        didSet { if persist { defaults.set(configPath, forKey: "configPath") } }
    }
    @Published var clashAutoInject: Bool {
        didSet { if persist { defaults.set(clashAutoInject, forKey: "clashAutoInject") } }
    }
    @Published var clashController: String {
        didSet { if persist { defaults.set(clashController, forKey: "clashController") } }
    }
    @Published var showTrafficInMenuBar: Bool {
        didSet { if persist { defaults.set(showTrafficInMenuBar, forKey: "showTrafficInMenuBar") } }
    }
    @Published var pollInterval: Double {
        didSet { if persist { defaults.set(pollInterval, forKey: "pollInterval") } }
    }
    @Published var downloadViaLocalProxy: Bool {
        didSet { if persist { defaults.set(downloadViaLocalProxy, forKey: "downloadViaLocalProxy") } }
    }
    @Published var downloadProxy: String {
        didSet { if persist { defaults.set(downloadProxy, forKey: "downloadProxy") } }
    }
    @Published var stopOnQuit: Bool {
        didSet { if persist { defaults.set(stopOnQuit, forKey: "stopOnQuit") } }
    }

    init(defaults: UserDefaults = .standard, persist: Bool = true) {
        self.defaults = defaults
        self.persist = persist
        let home = NSHomeDirectory()
        let defaultBinaryCandidates = ["\(home)/sing-box/bin/sing-box", "/opt/homebrew/bin/sing-box", "/usr/local/bin/sing-box"]
        let savedBinary = defaults.string(forKey: "singboxBinary") ?? ""
        if !savedBinary.isEmpty {
            singboxBinary = savedBinary
        } else {
            singboxBinary = defaultBinaryCandidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "\(home)/sing-box/bin/sing-box"
        }

        let defaultConfigCandidates = ["\(home)/sing-box/etc/config.json", "/opt/homebrew/etc/sing-box/config.json", "/usr/local/etc/sing-box/config.json"]
        let savedConfig = defaults.string(forKey: "configPath") ?? ""
        if !savedConfig.isEmpty {
            configPath = savedConfig
        } else {
            configPath = defaultConfigCandidates.first { FileManager.default.fileExists(atPath: $0) } ?? "\(home)/sing-box/etc/config.json"
        }

        clashAutoInject = defaults.object(forKey: "clashAutoInject") as? Bool ?? true
        clashController = defaults.string(forKey: "clashController") ?? "127.0.0.1:9090"
        showTrafficInMenuBar = defaults.object(forKey: "showTrafficInMenuBar") as? Bool ?? true
        pollInterval = defaults.object(forKey: "pollInterval") as? Double ?? 1.0
        downloadViaLocalProxy = defaults.object(forKey: "downloadViaLocalProxy") as? Bool ?? true
        downloadProxy = defaults.string(forKey: "downloadProxy") ?? "127.0.0.1:1080"
        stopOnQuit = defaults.object(forKey: "stopOnQuit") as? Bool ?? false
    }

    var configDirectory: String {
        (configPath as NSString).deletingLastPathComponent
    }

    var logPath: String {
        HelperPaths.singboxLogPath
    }

    var effectiveDownloadProxy: String? {
        downloadViaLocalProxy && !downloadProxy.isEmpty ? downloadProxy : nil
    }

    /// 配置里可以作为本地代理的入站（socks / mixed），供设置页直接选择
    func localProxyOptions(from config: JSONValue) -> [(tag: String, address: String)] {
        var result: [(tag: String, address: String)] = []
        for inbound in config["inbounds"].array ?? [] {
            let type = inbound["type"].string ?? ""
            guard ["socks", "mixed"].contains(type) else { continue }
            guard let port = inbound["listen_port"].int else { continue }
            let listen = inbound["listen"].string ?? "127.0.0.1"
            guard ["127.0.0.1", "localhost", "0.0.0.0", "::", "::1"].contains(listen) else { continue }
            let host = listen.contains(":") ? "127.0.0.1" : listen
            result.append((inbound["tag"].string ?? type, "\(host):\(port)"))
        }
        return result
    }

    /// 本地 socks 入站端口，用于自动推荐下载代理
    func detectLocalSocks(from config: JSONValue) -> String? {
        localProxyOptions(from: config).first?.address
    }
}

// MARK: - 配置文档

@MainActor
final class ConfigDocument: ObservableObject {
    @Published var root: JSONValue = .object([:])
    @Published private(set) var isDirty = false
    @Published private(set) var path: String = ""
    @Published var lastError: String?

    var isEmpty: Bool { root.object?.isEmpty ?? true }

    var text: String { root.prettyJSON() }

    func load(from path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        root = try JSONValue.parse(data: data)
        self.path = path
        isDirty = false
        lastError = nil
    }

    func loadIfNeeded(path: String) {
        guard self.path != path || isEmpty else { return }
        do {
            try load(from: path)
        } catch {
            lastError = "读取配置失败：\(error.localizedDescription)"
        }
    }

    func save() throws {
        guard !path.isEmpty else { return }
        let target = URL(fileURLWithPath: path)
        let configDir = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        // 保留一份上一次的配置
        if FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.removeItem(atPath: path + ".bak")
            try? FileManager.default.copyItem(atPath: path, toPath: path + ".bak")
        }

        // 序列化自检：避免因为序列化 bug 写出损坏的配置
        let text = self.text
        guard let reparsed = try? JSONValue.parse(text), reparsed == root else {
            throw AppError(message: "内部序列化校验失败，已中止写入，原配置未改动。")
        }

        try text.data(using: .utf8)?.write(to: target, options: .atomic)
        isDirty = false
    }

    func replaceAll(with text: String) throws {
        root = try JSONValue.parse(text)
        isDirty = true
    }

    func markDirty() { isDirty = true }

    // MARK: 集合操作

    func arrayCount(_ listPath: String) -> Int {
        root[listPath].array?.count ?? 0
    }

    func appendItem(_ listPath: String, item: JSONValue) {
        var list = root[listPath].array ?? []
        list.append(item)
        root[listPath] = .array(list)
        isDirty = true
    }

    func removeItem(_ listPath: String, index: Int) {
        guard var list = root[listPath].array, list.indices.contains(index) else { return }
        list.remove(at: index)
        root[listPath] = .array(list)
        isDirty = true
    }

    /// 删除条目，并把其它地方对它的引用一并清掉
    func removeItemAndReferences(_ listPath: String, index: Int, tag: String, ref: TagRef) {
        root = root.removingTagReferences(tag, ref: ref)
        removeItem(listPath, index: index)
    }

    /// 某个 tag 被哪些字段引用（删除 / 改名前的提示）
    func tagReferenceLocations(_ tag: String, ref: TagRef) -> [String] {
        root.tagReferenceLocations(tag, ref: ref)
    }

    func duplicateItem(_ listPath: String, index: Int) {
        guard var list = root[listPath].array, list.indices.contains(index) else { return }
        var copy = list[index]
        if let tag = copy["tag"].string {
            copy["tag"] = .string(tag + "-copy")
        }
        list.insert(copy, at: index + 1)
        root[listPath] = .array(list)
        isDirty = true
    }

    func moveItem(_ listPath: String, from: Int, to: Int) {
        guard var list = root[listPath].array, list.indices.contains(from), to >= 0, to < list.count else { return }
        let item = list.remove(at: from)
        list.insert(item, at: to)
        root[listPath] = .array(list)
        isDirty = true
    }

    /// 切换条目类型：用新类型模板替换，但保留两边类型都支持的字段（server / tls / tag ...）
    func changeType(_ listPath: String, index: Int, newTemplate: JSONValue, keepKeys: Set<String>) {
        guard var list = root[listPath].array, list.indices.contains(index) else { return }
        let old = list[index]
        var item = newTemplate
        for key in keepKeys where key != "type" && !old[key].isNull {
            // 用户已经填过的通用字段（server / tls / transport ...）优先于新类型的默认值
            item[key] = old[key]
        }
        list[index] = item
        root[listPath] = .array(list)
        isDirty = true
    }

    func item(_ listPath: String, _ index: Int) -> JSONValue {
        root[listPath].array?[safe: index] ?? .null
    }

    // MARK: Bindings

    func stringBinding(_ path: String) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.root[path].string ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                let trimmed = newValue
                if trimmed.isEmpty {
                    self.root[path] = .null
                } else {
                    self.root[path] = .string(trimmed)
                }
                self.isDirty = true
            }
        )
    }

    func textBinding(_ path: String) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.root[path].string ?? self?.root[path].displayText ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                if newValue.isEmpty {
                    self.root[path] = .null
                } else {
                    self.root[path] = .string(newValue)
                }
                self.isDirty = true
            }
        )
    }

    /// 数字输入框，允许留空（删除该字段）
    func numberTextBinding(_ path: String) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.root[path].displayText ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    self.root[path] = .null
                } else if let intValue = Int(trimmed) {
                    self.root[path] = .number(Double(intValue))
                } else if let doubleValue = Double(trimmed) {
                    self.root[path] = .number(doubleValue)
                } else if let list = self.root[path].array {
                    self.root[path] = .array(list)
                } else {
                    self.root[path] = .null
                }
                self.isDirty = true
            }
        )
    }

    func intBinding(_ path: String) -> Binding<Int?> {
        Binding(
            get: { [weak self] in self?.root[path].int },
            set: { [weak self] newValue in
                guard let self else { return }
                self.root[path] = newValue.map { .number(Double($0)) } ?? .null
                self.isDirty = true
            }
        )
    }

    func boolBinding(_ path: String) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.root[path].bool ?? false },
            set: { [weak self] newValue in
                guard let self else { return }
                self.root[path] = .bool(newValue)
                self.isDirty = true
            }
        )
    }

    // MARK: 列表（按行编辑）

    func listStrings(_ path: String) -> [String] {
        switch root[path] {
        case .null: return []
        case .string(let value): return [value]
        case .array(let items): return items.map { $0.displayText }
        default: return [root[path].displayText]
        }
    }

    func setList(_ path: String, _ values: [String], numeric: Bool = true) {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else {
            root[path] = .null
            isDirty = true
            return
        }
        if numeric, cleaned.allSatisfy({ Int($0) != nil }) {
            root[path] = .array(cleaned.map { .number(Double(Int($0) ?? 0)) })
        } else {
            root[path] = .array(cleaned.map { .string($0) })
        }
        isDirty = true
    }

    // MARK: tag 定义 / 引用

    /// 全部可选的 tag（来自定义处）
    func tagOptions(_ ref: TagRef) -> [String] {
        root.tags(for: ref)
    }

    func isDuplicateTag(_ tag: String, ref: TagRef) -> Bool {
        guard !tag.isEmpty else { return false }
        var count = 0
        for listPath in ref.definitionPaths {
            count += (root[listPath].array ?? []).filter { $0["tag"].string == tag }.count
        }
        return count > 1
    }

    /// 某个 tag 被引用的次数（用于给用户明确反馈）
    func tagReferenceCount(_ tag: String, ref: TagRef) -> Int {
        root.tagReferenceCount(tag, ref: ref)
    }

    /// 定义处的 tag 输入框：改名时把整份配置里的引用一起改掉
    func tagBinding(_ path: String, ref: TagRef) -> Binding<String> {
        Binding(
            get: { [weak self] in self?.root[path].string ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let old = self.root[path].string ?? ""
                if trimmed.isEmpty {
                    self.root[path] = .null
                } else {
                    let pathsBefore = ref == .ruleSet
                        ? (self.root["route.rule_set"].array?.map { $0["path"].string ?? "" } ?? [])
                        : []
                    self.root = self.root.renamingTag(from: old, to: trimmed, ref: ref)
                    self.root[path] = .string(trimmed)
                    if ref == .ruleSet, old != trimmed {
                        let pathsAfter = self.root["route.rule_set"].array?.map { $0["path"].string ?? "" } ?? []
                        self.moveRuleSetFiles(from: pathsBefore, to: pathsAfter)
                    }
                }
                self.isDirty = true
            }
        )
    }

    /// route rule 的 action 选择框：换动作时清掉只属于旧动作的字段
    func actionBinding(_ path: String) -> Binding<String> {
        let rulePath = path.hasSuffix(".action") ? String(path.dropLast(".action".count)) : path
        return Binding(
            get: { [weak self] in self?.root[path].string ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                var rule = self.root[rulePath].object ?? [:]
                if newValue.isEmpty {
                    rule.removeValue(forKey: "action")
                } else {
                    rule["action"] = .string(newValue)
                }
                let isDNSRule = rulePath.hasPrefix("dns.rules")
                let allowed = Set(isDNSRule ? Schema.dnsFieldsForAction(newValue)
                                            : Schema.fieldsForAction(newValue))
                let exclusive = isDNSRule ? Schema.dnsActionExclusiveKeys : Schema.actionExclusiveKeys
                for key in exclusive.subtracting(allowed) {
                    rule.removeValue(forKey: key)
                }
                self.root[rulePath] = .object(rule)
                self.isDirty = true
            }
        )
    }

    /// transport.type 选择框：换传输层时清掉不属于它的字段
    func transportTypeBinding(_ path: String) -> Binding<String> {
        let transportPath = path.hasSuffix(".type") ? String(path.dropLast(".type".count)) : path
        return Binding(
            get: { [weak self] in self?.root[path].string ?? "" },
            set: { [weak self] newValue in
                guard let self else { return }
                var transport = self.root[transportPath].object ?? [:]
                if newValue.isEmpty {
                    transport.removeValue(forKey: "type")
                } else {
                    transport["type"] = .string(newValue)
                }
                let allowed = Set(Schema.fieldsForTransport(newValue))
                for key in Schema.transportKnownKeys.subtracting(allowed) {
                    transport.removeValue(forKey: key)
                }
                self.root[transportPath] = .object(transport)
                self.isDirty = true
            }
        )
    }

    func rawBinding(_ path: String) -> Binding<String> {
        Binding(
            get: { [weak self] in
                guard let value = self?.root[path], !value.isNull else { return "" }
                return value.compactJSON
            },
            set: { [weak self] newValue in
                guard let self else { return }
                if let parsed = try? JSONValue.parse(newValue) {
                    self.root[path] = parsed
                } else if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.root[path] = .null
                }
                self.isDirty = true
            }
        )
    }

    /// 规则集 tag 改名时，磁盘上按 tag 命名的 .srs 也一起改名（否则会与配置不一致）
    private func moveRuleSetFiles(from oldPaths: [String], to newPaths: [String]) {
        for (oldPath, newPath) in zip(oldPaths, newPaths) where !oldPath.isEmpty && oldPath != newPath {
            let manager = FileManager.default
            guard manager.fileExists(atPath: oldPath), !manager.fileExists(atPath: newPath) else { continue }
            try? manager.moveItem(atPath: oldPath, toPath: newPath)
        }
    }

    func hasValue(_ path: String) -> Bool {
        !root[path].isNull
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
