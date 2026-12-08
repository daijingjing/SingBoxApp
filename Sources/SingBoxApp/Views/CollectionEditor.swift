import SwiftUI
import SingBoxCore

// MARK: - 通用集合编辑器（左侧列表 + 右侧表单）

struct CollectionEditor: View {
    @ObservedObject var doc: ConfigDocument
    let listPath: String
    let addOptions: [String]
    let makeItem: (String) -> JSONValue
    let rowTitle: (JSONValue) -> String
    let rowSubtitle: (JSONValue) -> String
    let detail: (Int) -> AnyView
    /// 该集合里的条目如果是可以被他处引用的 tag，删除前会提示并清理引用
    var tagRef: TagRef? = nil

    @VState private var selection: Int?
    @VState private var pendingRemoval: RemovalRequest?

    struct RemovalRequest: Identifiable {
        let id = UUID()
        var index: Int
        var tag: String
        var ref: TagRef
        var locations: [String]
    }

    private var items: [JSONValue] { doc.root[listPath].array ?? [] }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 200, idealWidth: 230, maxWidth: 320)
            Group {
                if let index = selection, items.indices.contains(index) {
                    ScrollView {
                        detail(index)
                            .padding(16)
                            .frame(maxWidth: 880, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "square.dashed")
                            .font(.system(size: 34)).foregroundStyle(.tertiary)
                        Text(items.isEmpty ? "还没有配置，点击左下角 + 添加" : "在左侧选择一个条目进行编辑")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.35))
                }
            }
        }
        .onAppear {
            if selection == nil, !items.isEmpty { selection = 0 }
        }
        .alert(
            "删除「\(pendingRemoval?.tag ?? "")」？",
            isPresented: Binding(get: { pendingRemoval != nil },
                                 set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { request in
            Button("删除并清理引用", role: .destructive) {
                performRemove(index: request.index, cleaningTag: request.tag, ref: request.ref)
                pendingRemoval = nil
            }
            Button("仅删除条目") {
                performRemove(index: request.index, cleaningTag: nil, ref: nil)
                pendingRemoval = nil
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        } message: { request in
            Text("有 \(request.locations.count) 处引用了这个 tag，删除后这些引用会变成空：\n\n"
                 + request.locations.prefix(8).joined(separator: "\n")
                 + (request.locations.count > 8 ? "\n…" : ""))
        }
        .onChange(of: items.count) { oldCount, newCount in
            if let index = selection, index >= newCount {
                selection = newCount > 0 ? newCount - 1 : nil
            } else if selection == nil, newCount > 0 {
                selection = 0
            } else if oldCount == 0, newCount > 0 {
                selection = 0
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rowTitle(item))
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(rowSubtitle(item))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 6)
                    .tag(index)
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 2) {
                if addOptions.isEmpty {
                    Button {
                        add("")
                    } label: {
                        Image(systemName: "plus")
                    }
                } else {
                    Menu {
                        ForEach(addOptions, id: \.self) { option in
                            Button(option) { add(option) }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                Spacer()
                Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }
                    .disabled(selection == nil)
                Button { move(-1) } label: { Image(systemName: "chevron.up") }
                    .disabled(selection == nil || selection == 0)
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .disabled(selection == nil || selection! >= items.count - 1)
                Button { remove() } label: { Image(systemName: "trash") }
                    .disabled(selection == nil)
            }
            .buttonStyle(.borderless)
            .controlSize(.large)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func add(_ option: String) {
        let item = makeItem(option)
        doc.appendItem(listPath, item: item)
        selection = max((doc.root[listPath].array?.count ?? 1) - 1, 0)
    }

    private func duplicate() {
        guard let index = selection else { return }
        doc.duplicateItem(listPath, index: index)
        selection = min(index + 1, max((doc.root[listPath].array?.count ?? 1) - 1, 0))
    }

    private func move(_ delta: Int) {
        guard let index = selection else { return }
        let target = index + delta
        guard target >= 0, target < items.count else { return }
        doc.moveItem(listPath, from: index, to: target)
        selection = target
    }

    private func remove() {
        guard let index = selection else { return }
        if let ref = tagRef, let tag = items[index]["tag"].string, !tag.trimmingCharacters(in: .whitespaces).isEmpty {
            let locations = doc.tagReferenceLocations(tag, ref: ref)
            if !locations.isEmpty {
                pendingRemoval = RemovalRequest(index: index, tag: tag, ref: ref, locations: locations)
                return
            }
        }
        performRemove(index: index, cleaningTag: nil, ref: nil)
    }

    private func performRemove(index: Int, cleaningTag: String?, ref: TagRef?) {
        if let tag = cleaningTag, let ref {
            doc.removeItemAndReferences(listPath, index: index, tag: tag, ref: ref)
        } else {
            doc.removeItem(listPath, index: index)
        }
        let count = doc.root[listPath].array?.count ?? 0
        selection = count == 0 ? nil : min(index, count - 1)
    }
}

// MARK: - 默认条目

enum ItemDefaults {
    static func uniqueTag(_ base: String, existing: [String]) -> String {
        var index = 1
        while existing.contains("\(base)-\(index)") { index += 1 }
        return "\(base)-\(index)"
    }

    static func outbound(type: String) -> JSONValue {
        var item: [String: JSONValue] = ["type": .string(type)]
        switch type {
        case "vless":
            item["server_port"] = .number(443)
            item["tls"] = .object(["enabled": .bool(true), "utls": .object(["enabled": .bool(true), "fingerprint": .string("chrome")])])
        case "vmess":
            item["server_port"] = .number(443)
            item["security"] = .string("auto")
            item["tls"] = .object(["enabled": .bool(true)])
        case "trojan":
            item["server_port"] = .number(443)
            item["tls"] = .object(["enabled": .bool(true)])
        case "shadowsocks":
            item["server_port"] = .number(8388)
            item["method"] = .string("2022-blake3-aes-128-gcm")
        case "hysteria2":
            item["server_port"] = .number(443)
            item["tls"] = .object(["enabled": .bool(true)])
        case "tuic":
            item["server_port"] = .number(443)
            item["tls"] = .object(["enabled": .bool(true)])
        case "anytls":
            item["server_port"] = .number(443)
            item["tls"] = .object(["enabled": .bool(true)])
        case "socks":
            item["server_port"] = .number(1080)
            item["version"] = .string("5")
        case "ssh":
            item["server_port"] = .number(22)
            item["user"] = .string("root")
        case "http":
            item["server_port"] = .number(8080)
        case "selector", "urltest":
            item["outbounds"] = .array([])
        default:
            break
        }
        return .object(item)
    }

    static func inbound(type: String) -> JSONValue {
        var item: [String: JSONValue] = ["type": .string(type)]
        switch type {
        case "tun":
            item["interface_name"] = .string("utun888")
            item["address"] = .array([.string("172.30.0.1/30")])
            item["auto_route"] = .bool(true)
            item["strict_route"] = .bool(true)
            item["stack"] = .string("mixed")
        case "socks", "mixed":
            item["listen"] = .string("127.0.0.1")
            item["listen_port"] = .number(1080)
        case "http":
            item["listen"] = .string("127.0.0.1")
            item["listen_port"] = .number(8080)
        case "redirect", "tproxy":
            item["listen"] = .string("127.0.0.1")
            item["listen_port"] = .number(1080)
        default:
            break
        }
        return .object(item)
    }

    static func endpoint(type: String) -> JSONValue {
        var item: [String: JSONValue] = ["type": .string(type)]
        if type == "wireguard" {
            item["system"] = .bool(false)
            item["mtu"] = .number(1408)
            item["address"] = .array([.string("10.0.0.2/32")])
        } else {
            item["hostname"] = .string("sing-box")
            item["state_directory"] = .string("tailscale")
            item["accept_routes"] = .bool(true)
        }
        return .object(item)
    }

    static func ruleSet(type: String, directory: String) -> JSONValue {
        var item: [String: JSONValue] = ["type": .string(type)]
        switch type {
        case "local":
            item["format"] = .string("binary")
            item["path"] = .string((directory as NSString).appendingPathComponent("geosite-cn.srs"))
        case "remote":
            item["format"] = .string("binary")
            item["url"] = .string("https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs")
            item["update_interval"] = .string("1d")
        default:
            item["rules"] = .array([.object(["domain_suffix": .array([.string("example.com")])])])
        }
        return .object(item)
    }
}

// MARK: - 出站

struct OutboundsTab: View {
    @ObservedObject var doc: ConfigDocument

    var body: some View {
        CollectionEditor(
            doc: doc,
            listPath: "outbounds",
            addOptions: Schema.outboundTypes,
            makeItem: { type in
                var item = ItemDefaults.outbound(type: type)
                let existing = (doc.root["outbounds"].array ?? []).compactMap { $0["tag"].string }
                item["tag"] = .string(ItemDefaults.uniqueTag(type, existing: existing))
                return item
            },
            rowTitle: { $0["tag"].string ?? "未命名" },
            rowSubtitle: { $0["type"].string ?? "" },
            detail: { index in AnyView(OutboundDetailView(doc: doc, index: index)) },
            tagRef: .outbound
        )
    }
}

struct OutboundDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "outbounds.\(index)" }
    private var type: String { doc.root[base + ".type"].string ?? "" }
    private var tag: String { doc.root[base + ".tag"].string ?? "未命名" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag).font(.title3.weight(.semibold))
                    Text("出站 · \(type)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                typePicker
            }

            ForEach(Schema.outboundSections(type: type)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            if type == "selector" || type == "urltest" {
                candidateWarnings
            }

            advancedSection
        }
    }

    private var typePicker: some View {
        Picker("类型", selection: Binding(
            get: { type },
            set: { newType in changeType(newType) }
        )) {
            ForEach(Schema.outboundTypes, id: \.self) { Text($0).tag($0) }
        }
        .frame(width: 240)
    }

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            RawJSONEditor(doc: doc, path: base, height: 260)
        } label: {
            Label("高级：直接编辑该出站的 JSON", systemImage: "curlybraces")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
    }

    /// 换类型时保留两种类型都支持的字段（server / server_port / tls / transport / tag ...），
    /// 只丢掉新类型没有的字段，避免把配置清空重填
    /// selector / urltest 的候选出站与默认出站必须一致
    private var candidateWarnings: some View {
        let candidates = doc.root[base + ".outbounds"].stringList
        let fallback = doc.root[base + ".default"].string ?? ""
        let known = Set(doc.tagOptions(.outbound))
        var messages: [String] = []
        if candidates.isEmpty { messages.append("候选出站为空，这个组没有可用节点。") }
        if !fallback.isEmpty, !candidates.isEmpty, !candidates.contains(fallback) {
            messages.append("默认出站「\(fallback)」不在候选列表里。")
        }
        for tag in candidates where !known.contains(tag) {
            messages.append("候选「\(tag)」在配置里不存在。")
        }
        return Group {
            if !messages.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(messages, id: \.self) { message in
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
            }
        }
    }

    private func changeType(_ newType: String) {
        doc.changeType("outbounds", index: index,
                       newTemplate: ItemDefaults.outbound(type: newType),
                       keepKeys: Schema.outboundKeys(type).intersection(Schema.outboundKeys(newType)))
    }
}

// MARK: - 入站

struct InboundsTab: View {
    @ObservedObject var doc: ConfigDocument

    var body: some View {
        CollectionEditor(
            doc: doc,
            listPath: "inbounds",
            addOptions: Schema.inboundTypes,
            makeItem: { type in
                var item = ItemDefaults.inbound(type: type)
                let existing = (doc.root["inbounds"].array ?? []).compactMap { $0["tag"].string }
                item["tag"] = .string(ItemDefaults.uniqueTag("\(type)-in", existing: existing))
                return item
            },
            rowTitle: { $0["tag"].string ?? "未命名" },
            rowSubtitle: { $0["type"].string ?? "" },
            detail: { index in AnyView(InboundDetailView(doc: doc, index: index)) },
            tagRef: .inbound
        )
    }
}

struct InboundDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "inbounds.\(index)" }
    private var type: String { doc.root[base + ".type"].string ?? "" }
    private var tag: String { doc.root[base + ".tag"].string ?? "未命名" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag).font(.title3.weight(.semibold))
                    Text("入站 · \(type)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("类型", selection: Binding(
                    get: { type },
                    set: { newType in changeType(newType) }
                )) {
                    ForEach(Schema.inboundTypes, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 240)
            }

            ForEach(Schema.inboundSections(type: type)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 240)
            } label: {
                Label("高级：直接编辑该入站的 JSON", systemImage: "curlybraces")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }

    private func changeType(_ newType: String) {
        doc.changeType("inbounds", index: index,
                       newTemplate: ItemDefaults.inbound(type: newType),
                       keepKeys: Schema.inboundKeys(type).intersection(Schema.inboundKeys(newType)))
    }
}

// MARK: - 端点

struct EndpointsTab: View {
    @ObservedObject var doc: ConfigDocument

    var body: some View {
        CollectionEditor(
            doc: doc,
            listPath: "endpoints",
            addOptions: Schema.endpointTypes,
            makeItem: { type in
                var item = ItemDefaults.endpoint(type: type)
                let existing = (doc.root["endpoints"].array ?? []).compactMap { $0["tag"].string }
                item["tag"] = .string(ItemDefaults.uniqueTag("\(type)-out", existing: existing))
                return item
            },
            rowTitle: { $0["tag"].string ?? "未命名" },
            rowSubtitle: { $0["type"].string ?? "" },
            detail: { index in AnyView(EndpointDetailView(doc: doc, index: index)) },
            tagRef: .outbound
        )
    }
}

struct EndpointDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "endpoints.\(index)" }
    private var type: String { doc.root[base + ".type"].string ?? "" }
    private var tag: String { doc.root[base + ".tag"].string ?? "未命名" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag).font(.title3.weight(.semibold))
                    Text("端点 · \(type)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("类型", selection: Binding(
                    get: { type },
                    set: { newType in changeType(newType) }
                )) {
                    ForEach(Schema.endpointTypes, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 240)
            }

            ForEach(Schema.endpointSections(type: type)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            if type == "wireguard" {
                WireGuardPeersEditor(doc: doc, base: base)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 240)
            } label: {
                Label("高级：直接编辑该端点的 JSON", systemImage: "curlybraces")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }

    private func changeType(_ newType: String) {
        doc.changeType("endpoints", index: index,
                       newTemplate: ItemDefaults.endpoint(type: newType),
                       keepKeys: Schema.endpointKeys(type).intersection(Schema.endpointKeys(newType)))
    }
}

struct WireGuardPeersEditor: View {
    @ObservedObject var doc: ConfigDocument
    let base: String

    private var peers: [JSONValue] { doc.root[base + ".peers"].array ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Peers", systemImage: "person.2").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    var list = doc.root[base + ".peers"].array ?? []
                    list.append(.object([
                        "port": .number(51820),
                        "allowed_ips": .array([.string("0.0.0.0/0"), .string("::/0")]),
                    ]))
                    doc.root[base + ".peers"] = .array(list)
                    doc.markDirty()
                } label: {
                    Label("添加 Peer", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if peers.isEmpty {
                Text("WireGuard 需要至少一个 peer（对端）。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            ForEach(Array(peers.enumerated()), id: \.offset) { index, _ in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Peer \(index + 1)").font(.callout.weight(.medium))
                        Spacer()
                        Button {
                            var list = doc.root[base + ".peers"].array ?? []
                            guard list.indices.contains(index) else { return }
                            list.remove(at: index)
                            doc.root[base + ".peers"] = list.isEmpty ? .null : .array(list)
                            doc.markDirty()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    ForEach(Schema.wireGuardPeerFields) { spec in
                        FieldRowView(doc: doc, path: "\(base).peers.\(index).\(spec.key)", spec: spec)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.5)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06)))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.05)))
    }
}
