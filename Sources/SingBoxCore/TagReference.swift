import Foundation

/// 配置里可以互相引用的 tag。
///
/// sing-box 的配置通过 tag 把出站 / 入站 / 规则集 / DNS 服务器串起来，
/// 手写时很容易出现「改了定义，引用没改」的不一致。这里把「哪些字段是引用」
/// 集中描述清楚，供界面下拉选择、以及改名时同步所有引用使用。
public enum TagRef: String, CaseIterable, Identifiable, Sendable {
    case outbound
    /// 端点（endpoints[]，wireguard / tailscale）：只用于“只能选端点”的引用处
    case endpoint
    case inbound
    case ruleSet
    case dnsServer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .outbound: return "出站 tag"
        case .endpoint: return "端点 tag"
        case .inbound: return "入站 tag"
        case .ruleSet: return "规则集 tag"
        case .dnsServer: return "DNS 服务器 tag"
        }
    }

    /// tag 定义所在的列表路径（endpoints 也可以被出站引用）
    public var definitionPaths: [String] {
        switch self {
        case .outbound: return ["outbounds", "endpoints"]
        case .endpoint: return ["endpoints"]
        case .inbound: return ["inbounds"]
        case .ruleSet: return ["route.rule_set"]
        case .dnsServer: return ["dns.servers"]
        }
    }
}

public extension JSONValue {
    /// 判断某个 key 在给定父路径下引用了哪类 tag
    static func tagReferenceKind(key: String, in path: [String]) -> TagRef? {
        let parent = path.last
        switch key {
        case "outbound", "detour", "download_detour", "preferred_by":
            return .outbound
        case "outbounds":
            // 根节点的 outbounds 是定义列表；selector / urltest 里的才是引用
            return path.isEmpty ? nil : .outbound
        case "default":
            return path.first == "outbounds" ? .outbound : nil
        case "inbound":
            return .inbound
        case "rule_set":
            return .ruleSet
        case "final":
            if path.first == "dns" { return .dnsServer }
            if path.first == "route" { return .outbound }
            return nil
        case "domain_resolver":
            return .dnsServer
        case "server":
            // dns.servers[].server 是服务器地址而不是 tag
            if path.count >= 2, path[0] == "route" || path[0] == "dns", path[1] == "rules" {
                return .dnsServer
            }
            if parent == "default_domain_resolver" || parent == "domain_resolver" {
                return .dnsServer
            }
            return nil
        default:
            return nil
        }
    }

    /// 从定义处取出所有可用的 tag（保持出现顺序、去重）
    func tags(for ref: TagRef) -> [String] {
        var result: [String] = []
        for listPath in ref.definitionPaths {
            for item in self[listPath].array ?? [] {
                guard let tag = item["tag"].string?.trimmingCharacters(in: .whitespaces), !tag.isEmpty else { continue }
                if !result.contains(tag) { result.append(tag) }
            }
        }
        return result
    }

    /// 某个 tag 在整份配置里被引用了多少次
    func tagReferenceCount(_ tag: String, ref: TagRef) -> Int {
        guard !tag.isEmpty else { return 0 }
        return countTagReferences(tag: tag, ref: ref, path: [])
    }

    /// 改名：先改定义处，再改所有引用处（包括界面没有暴露的高级字段）
    func renamingTag(from old: String, to new: String, ref: TagRef) -> JSONValue {
        guard !old.isEmpty, old != new else { return self }
        var result = self
        for listPath in ref.definitionPaths {
            guard var list = result[listPath].array else { continue }
            var changed = false
            for index in list.indices where list[index]["tag"].string == old {
                list[index]["tag"] = .string(new)
                changed = true
            }
            if changed { result[listPath] = .array(list) }
        }
        if ref == .ruleSet {
            result = result.retargetingRuleSets(from: old, to: new)
        }
        return result.renamingTagReferences(from: old, to: new, ref: ref, path: [])
    }

    /// 规则集 tag 改名时，把 local 的文件名 / remote 的 URL 文件名一起改掉，
    /// 否则下次「更新规则集」会按新 tag 下载、却写进旧文件名的路径
    func retargetingRuleSets(from old: String, to new: String) -> JSONValue {
        var result = self
        guard var list = result["route.rule_set"].array else { return result }
        var changed = false
        for index in list.indices {
            guard var item = list[index].object else { continue }
            let type = item["type"]?.string ?? "local"
            if type == "local", let path = item["path"]?.string, !path.isEmpty {
                if let newPath = JSONValue.replacingFileBaseName(in: path, old: old, new: new) {
                    item["path"] = .string(newPath)
                    changed = true
                }
            } else if type == "remote", let link = item["url"]?.string, !link.isEmpty {
                if let newLink = JSONValue.replacingFileBaseName(in: link, old: old, new: new) {
                    item["url"] = .string(newLink)
                    changed = true
                }
            }
            list[index] = .object(item)
        }
        if changed { result["route.rule_set"] = .array(list) }
        return result
    }

    /// 把路径 / URL 里以 old 为文件名主体的部分换成 new
    static func replacingFileBaseName(in text: String, old: String, new: String) -> String? {
        if text.hasPrefix("/") {
            let url = URL(fileURLWithPath: text)
            guard url.deletingPathExtension().lastPathComponent == old else { return nil }
            let ext = url.pathExtension
            return url.deletingLastPathComponent()
                .appendingPathComponent(new + (ext.isEmpty ? "" : "." + ext))
                .path
        }
        guard let url = URL(string: text) else { return nil }
        guard url.deletingPathExtension().lastPathComponent == old else { return nil }
        let ext = url.pathExtension
        let replaced = url.deletingPathExtension().deletingLastPathComponent()
            .appendingPathComponent(new + (ext.isEmpty ? "" : "." + ext))
        var components = URLComponents(url: replaced, resolvingAgainstBaseURL: false)
        components?.query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.query
        return components?.string ?? replaced.absoluteString
    }

    /// 删除某个定义时，把引用它的地方一并清掉（数组里移除、单值字段删除）
    func removingTagReferences(_ tag: String, ref: TagRef) -> JSONValue {
        guard !tag.isEmpty else { return self }
        return removingTagReferences(tag, ref: ref, path: [])
    }

    /// 列出某个 tag 被哪些字段引用（给「删除」时的确认提示用）
    func tagReferenceLocations(_ tag: String, ref: TagRef) -> [String] {
        guard !tag.isEmpty else { return [] }
        var result: [String] = []
        collectTagReferences(tag: tag, ref: ref, path: [], into: &result)
        return result
    }

    private func removingTagReferences(_ tag: String, ref: TagRef, path: [String]) -> JSONValue {
        switch self {
        case .object(let object):
            var result = object
            for (key, child) in object {
                if JSONValue.tagReferenceKind(key: key, in: path) == ref {
                    if child.string == tag {
                        result.removeValue(forKey: key)
                        continue
                    }
                    if let items = child.array, items.contains(where: { $0.string == tag }) {
                        let kept = items.filter { $0.string != tag }
                        if kept.isEmpty {
                            result.removeValue(forKey: key)
                        } else {
                            result[key] = .array(kept)
                        }
                        continue
                    }
                }
                result[key] = child.removingTagReferences(tag, ref: ref, path: path + [key])
            }
            return .object(result)
        case .array(let items):
            return .array(items.map { $0.removingTagReferences(tag, ref: ref, path: path + ["*"]) })
        default:
            return self
        }
    }

    private func collectTagReferences(tag: String, ref: TagRef, path: [String], into result: inout [String]) {
        switch self {
        case .object(let object):
            for (key, child) in object {
                if JSONValue.tagReferenceKind(key: key, in: path) == ref {
                    let hits: Int = (child.string == tag ? 1 : 0) + (child.array?.filter { $0.string == tag }.count ?? 0)
                    for _ in 0..<hits { result.append(Self.readablePath(path + [key])) }
                }
                child.collectTagReferences(tag: tag, ref: ref, path: path + [key], into: &result)
            }
        case .array(let items):
            for (index, item) in items.enumerated() {
                item.collectTagReferences(tag: tag, ref: ref, path: path + [String(index)], into: &result)
            }
        default:
            break
        }
    }

    private static func readablePath(_ components: [String]) -> String {
        var text = ""
        for component in components {
            if component == "*" { continue }
            if Int(component) != nil {
                text += "[\(component)]"
            } else {
                text += text.isEmpty ? component : "." + component
            }
        }
        return text
    }

    private func renamingTagReferences(from old: String, to new: String, ref: TagRef, path: [String]) -> JSONValue {
        switch self {
        case .object(let object):
            var result = object
            for (key, child) in object {
                if JSONValue.tagReferenceKind(key: key, in: path) == ref {
                    if child.string == old {
                        result[key] = .string(new)
                        continue
                    }
                    if let items = child.array, items.contains(where: { $0.string == old }) {
                        result[key] = .array(items.map { $0.string == old ? .string(new) : $0 })
                        continue
                    }
                }
                result[key] = child.renamingTagReferences(from: old, to: new, ref: ref, path: path + [key])
            }
            return .object(result)
        case .array(let items):
            return .array(items.map { $0.renamingTagReferences(from: old, to: new, ref: ref, path: path + ["*"]) })
        default:
            return self
        }
    }

    private func countTagReferences(tag: String, ref: TagRef, path: [String]) -> Int {
        switch self {
        case .object(let object):
            var count = 0
            for (key, child) in object {
                if JSONValue.tagReferenceKind(key: key, in: path) == ref {
                    if child.string == tag {
                        count += 1
                        continue
                    }
                    count += child.array?.filter { $0.string == tag }.count ?? 0
                }
                count += child.countTagReferences(tag: tag, ref: ref, path: path + [key])
            }
            return count
        case .array(let items):
            return items.reduce(0) { $0 + $1.countTagReferences(tag: tag, ref: ref, path: path + ["*"]) }
        default:
            return 0
        }
    }
}
