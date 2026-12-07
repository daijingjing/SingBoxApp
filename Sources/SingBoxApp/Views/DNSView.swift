import SwiftUI
import SingBoxCore

struct DNSTab: View {
    @ObservedObject var doc: ConfigDocument
    @VState private var mode = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $mode) {
                    Text("DNS 服务器").tag(0)
                    Text("DNS 规则").tag(1)
                    Text("全局设置").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 330)
                Spacer()
                Text("final: \(doc.root["dns.final"].string ?? "（未设置）")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            Divider()

            switch mode {
            case 0:
                CollectionEditor(
                    doc: doc,
                    listPath: "dns.servers",
                    addOptions: ["local", "hosts", "udp", "tcp", "tls", "https", "quic", "h3", "fakeip", "tailscale"],
                    makeItem: { type in
                        var item: [String: JSONValue] = ["type": .string(type)]
                        if !["local", "hosts", "fakeip", "tailscale"].contains(type) {
                            item["server"] = .string("8.8.8.8")
                            item["server_port"] = .number(53)
                        }
                        let existing = (doc.root["dns"]["servers"].array ?? []).compactMap { $0["tag"].string }
                        item["tag"] = .string(ItemDefaults.uniqueTag("dns-\(type)", existing: existing))
                        return .object(item)
                    },
                    rowTitle: { $0["tag"].string ?? "未命名" },
                    rowSubtitle: { "\($0["type"].string ?? "")  \($0["server"].string ?? "")" },
                    detail: { index in AnyView(DNSServerDetailView(doc: doc, index: index)) },
                    tagRef: .dnsServer
                )
            case 1:
                CollectionEditor(
                    doc: doc,
                    listPath: "dns.rules",
                    addOptions: ["空白规则", "规则集走指定 DNS"],
                    makeItem: { option in
                        if option == "规则集走指定 DNS" {
                            // 默认值直接取配置里已有的 DNS 服务器 / 规则集，避免留下空引用
                            let servers = doc.root.tags(for: .dnsServer)
                            let sets = doc.root.tags(for: .ruleSet)
                            var rule: [String: JSONValue] = ["action": .string("route")]
                            if let server = doc.root["dns.final"].string ?? servers.first {
                                rule["server"] = .string(server)
                            }
                            if let first = sets.first {
                                rule["rule_set"] = .array([.string(first)])
                            }
                            return .object(rule)
                        }
                        return .object([:])
                    },
                    rowTitle: { rule in
                        let server = rule["server"].string ?? ""
                        return server.isEmpty ? "DNS 规则" : "→ \(server)"
                    },
                    rowSubtitle: { rule in
                        let sets = rule["rule_set"].stringList
                        let domains = rule["domain_suffix"].stringList
                        if !sets.isEmpty { return sets.joined(separator: ",") }
                        if !domains.isEmpty { return domains.joined(separator: ",") }
                        return rule["action"].string ?? "（无条件）"
                    },
                    detail: { index in AnyView(DNSRuleDetailView(doc: doc, index: index)) }
                )
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        FieldSectionView(doc: doc, base: "", section: Schema.generalSections[2])
                        DisclosureGroup {
                            RawJSONEditor(doc: doc, path: "dns", height: 300)
                        } label: {
                            Label("高级：直接编辑 dns 节点 JSON", systemImage: "curlybraces")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
                    }
                    .padding(14)
                    .frame(maxWidth: 880, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }
}

struct DNSServerDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "dns.servers.\(index)" }
    private var type: String { doc.root[base + ".type"].string ?? "local" }
    private var tag: String { doc.root[base + ".tag"].string ?? "未命名" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag).font(.title3.weight(.semibold))
                    Text("DNS 服务器 · \(type)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("类型", selection: Binding(get: { type }, set: { changeType($0) })) {
                    ForEach(["local", "hosts", "udp", "tcp", "tls", "https", "quic", "h3", "fakeip", "tailscale"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .frame(width: 220)
            }

            ForEach(Schema.dnsServerSections(type: type)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 220)
            } label: {
                Label("高级：直接编辑该 DNS 服务器的 JSON", systemImage: "curlybraces")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }

    private func changeType(_ newType: String) {
        var template: [String: JSONValue] = ["type": .string(newType)]
        if !["local", "hosts", "fakeip", "tailscale"].contains(newType) {
            template["server"] = .string("8.8.8.8")
        }
        doc.changeType("dns.servers", index: index,
                       newTemplate: .object(template),
                       keepKeys: Schema.dnsServerKeys(type).intersection(Schema.dnsServerKeys(newType)))
    }
}

struct DNSRuleDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "dns.rules.\(index)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("DNS 规则 #\(index + 1)").font(.title3.weight(.semibold))
                Spacer()
            }
            ForEach(Schema.dnsRuleSections) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }
            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 200)
            } label: {
                Label("高级：直接编辑该 DNS 规则 JSON", systemImage: "curlybraces")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }
}
