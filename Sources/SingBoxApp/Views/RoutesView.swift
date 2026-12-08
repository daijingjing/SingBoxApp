import SwiftUI
import SingBoxCore

// MARK: - 规则模板（引用的 tag 必须真实存在）

@MainActor
enum RuleTemplates {
    /// 直连出站：优先 type=direct 的出站，其次 tag 叫 direct 的
    static func directTag(in doc: ConfigDocument) -> String {
        let outbounds = doc.root["outbounds"].array ?? []
        if let tag = outbounds.first(where: { $0["type"].string == "direct" })?["tag"].string, !tag.isEmpty {
            return tag
        }
        if let tag = outbounds.compactMap({ $0["tag"].string }).first(where: { $0 == "direct" }) {
            return tag
        }
        return "direct"
    }

    /// 广告规则集：优先已有含 “ads” 的规则集，否则自动补一个 remote 规则集
    static func adsRuleSetTag(in doc: ConfigDocument) -> String {
        let sets = doc.root["route.rule_set"].array ?? []
        if let tag = sets.compactMap({ $0["tag"].string }).first(where: { $0.lowercased().contains("ads") }) {
            return tag
        }
        let tag = "geosite-category-ads-all"
        guard !sets.contains(where: { $0["tag"].string == tag }) else { return tag }
        doc.appendItem("route.rule_set", item: .object([
            "type": .string("remote"),
            "tag": .string(tag),
            "format": .string("binary"),
            "url": .string("\(RuleUpdater.geositeBase)/\(tag).srs"),
            "update_interval": .string("1d"),
        ]))
        return tag
    }
}

// MARK: - 路由规则

struct RoutesTab: View {
    @ObservedObject var doc: ConfigDocument

    var body: some View {
        CollectionEditor(
            doc: doc,
            listPath: "route.rules",
            addOptions: ["空白规则", "私有 IP 直连", "DNS 劫持", "流量嗅探", "广告拦截（需 rule_set）"],
            makeItem: { option in
                switch option {
                case "私有 IP 直连":
                    // 用配置里真实存在的直连出站，而不是硬编码 “direct”
                    return .object(["ip_is_private": .bool(true), "outbound": .string(RuleTemplates.directTag(in: doc))])
                case "DNS 劫持":
                    return .object(["protocol": .string("dns"), "action": .string("hijack-dns")])
                case "流量嗅探":
                    return .object(["action": .string("sniff")])
                case "广告拦截（需 rule_set）":
                    return .object(["rule_set": .array([.string(RuleTemplates.adsRuleSetTag(in: doc))]),
                                    "action": .string("reject")])
                default:
                    return .object([:])
                }
            },
            rowTitle: { ruleSummary($0) },
            rowSubtitle: { ruleCondition($0) },
            detail: { index in AnyView(RouteRuleDetailView(doc: doc, index: index)) }
        )
    }

    private func ruleSummary(_ rule: JSONValue) -> String {
        if let outbound = rule["outbound"].string, !outbound.isEmpty { return "→ \(outbound)" }
        if let action = rule["action"].string, !action.isEmpty { return "动作：\(action)" }
        return "规则"
    }

    private func ruleCondition(_ rule: JSONValue) -> String {
        var parts: [String] = []
        if !rule["rule_set"].stringList.isEmpty { parts.append("set: " + rule["rule_set"].stringList.joined(separator: ",")) }
        if !rule["domain_suffix"].stringList.isEmpty { parts.append(rule["domain_suffix"].stringList.prefix(2).joined(separator: ",")) }
        if !rule["domain"].stringList.isEmpty { parts.append(rule["domain"].stringList.prefix(2).joined(separator: ",")) }
        if !rule["ip_cidr"].stringList.isEmpty { parts.append(rule["ip_cidr"].stringList.prefix(2).joined(separator: ",")) }
        if rule["ip_is_private"].bool == true { parts.append("私有 IP") }
        if !rule["inbound"].stringList.isEmpty { parts.append("in: " + rule["inbound"].displayText) }
        if !rule["preferred_by"].stringList.isEmpty { parts.append("preferred_by: " + rule["preferred_by"].stringList.joined(separator: ",")) }
        if parts.isEmpty { parts.append("（无条件）") }
        return parts.joined(separator: " · ")
    }
}

struct RouteRuleDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "route.rules.\(index)" }

    /// 规则里的 outbound 指向 endpoints[]（wireguard / tailscale）时，才提供 preferred_by
    private var outboundIsEndpoint: Bool {
        guard let tag = doc.root[base + ".outbound"].string, !tag.isEmpty else { return false }
        return (doc.root["endpoints"].array ?? []).contains { $0["tag"].string == tag }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("路由规则 #\(index + 1)").font(.title3.weight(.semibold))
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    move(up: true)
                } label: { Image(systemName: "arrow.up").font(.system(size: 12.5)) }
                    .disabled(index == 0)
                    .help("上移")
                Button {
                    move(up: false)
                } label: { Image(systemName: "arrow.down").font(.system(size: 12.5)) }
                    .help("下移")
            }
            .controlSize(.large)

            ForEach(Schema.routeRuleSections(action: doc.root[base + ".action"].string ?? "",
                                             rule: doc.root[base],
                                             outboundIsEndpoint: outboundIsEndpoint)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 220)
            } label: {
                Label("高级：直接编辑该规则的 JSON", systemImage: "curlybraces")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }

    private var summary: String {
        let rule = doc.root[base]
        if let outbound = rule["outbound"].string, !outbound.isEmpty { return "出站：\(outbound)" }
        if let action = rule["action"].string, !action.isEmpty { return "动作：\(action)" }
        return "匹配条件见下"
    }

    private func move(up: Bool) {
        let from = index
        let to = up ? index - 1 : index + 1
        guard to >= 0 else { return }
        doc.moveItem("route.rules", from: from, to: to)
    }
}

// MARK: - 规则集

struct RuleSetsTab: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var doc: ConfigDocument
    @VState private var mode = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $mode) {
                    Text("规则集配置").tag(0)
                    Text("在线更新 geosite / geoip").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)
                Spacer()
                Text("配置中已有 \(doc.arrayCount("route.rule_set")) 个规则集")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            Divider()

            if mode == 0 {
                CollectionEditor(
                    doc: doc,
                    listPath: "route.rule_set",
                    addOptions: ["local", "remote", "inline"],
                    makeItem: { type in
                        var item = ItemDefaults.ruleSet(type: type, directory: state.settings.configDirectory)
                        let existing = (doc.root["route"]["rule_set"].array ?? []).compactMap { $0["tag"].string }
                        let base = type == "local" ? "geosite-cn" : (type == "remote" ? "remote-set" : "inline-set")
                        item["tag"] = .string(ItemDefaults.uniqueTag(base, existing: existing))
                        return item
                    },
                    rowTitle: { $0["tag"].string ?? "未命名" },
                    rowSubtitle: { [$0["type"].string ?? "", $0["format"].string ?? "", $0["path"].string ?? $0["url"].string ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") },
                    detail: { index in AnyView(RuleSetDetailView(doc: doc, index: index)) },
                    tagRef: .ruleSet
                )
            } else {
                RuleUpdatePanel(doc: doc)
                    .environmentObject(state)
            }
        }
    }
}

struct RuleSetDetailView: View {
    @ObservedObject var doc: ConfigDocument
    let index: Int
    @VState private var showAdvanced = false

    private var base: String { "route.rule_set.\(index)" }
    private var type: String { doc.root[base + ".type"].string ?? "local" }
    private var tag: String { doc.root[base + ".tag"].string ?? "未命名" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag).font(.title3.weight(.semibold))
                    Text("规则集 · \(type)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("类型", selection: Binding(
                    get: { type },
                    set: { newType in changeType(newType) }
                )) {
                    Text("local").tag("local")
                    Text("remote").tag("remote")
                    Text("inline").tag("inline")
                }
                .frame(width: 220)
            }

            ForEach(Schema.ruleSetSections(type: type)) { section in
                FieldSectionView(doc: doc, base: base, section: section)
            }

            if type == "inline" {
                InlineRulesEditor(doc: doc, base: base)
            }

            if type == "local", let path = doc.root[base + ".path"].string, !path.isEmpty {
                HStack {
                    Text("文件大小：\(ByteFormat.size(AppPaths.fileSize(path) ?? 0))")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .controlSize(.small)
                }
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                RawJSONEditor(doc: doc, path: base, height: 220)
            } label: {
                Label("高级：直接编辑该规则集的 JSON", systemImage: "curlybraces")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
        }
    }

    private func changeType(_ newType: String) {
        let directory = (doc.path as NSString).deletingLastPathComponent
        doc.changeType("route.rule_set", index: index,
                       newTemplate: ItemDefaults.ruleSet(type: newType, directory: directory),
                       keepKeys: Schema.ruleSetKeys(type).intersection(Schema.ruleSetKeys(newType)))
    }
}

struct InlineRulesEditor: View {
    @ObservedObject var doc: ConfigDocument
    let base: String

    private var rules: [JSONValue] { doc.root[base + ".rules"].array ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("内联规则", systemImage: "list.bullet.indent")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    var list = doc.root[base + ".rules"].array ?? []
                    list.append(.object([:]))
                    doc.root[base + ".rules"] = .array(list)
                    doc.markDirty()
                } label: {
                    Label("添加规则", systemImage: "plus")
                }
                .controlSize(.small)
            }

            ForEach(Array(rules.enumerated()), id: \.offset) { index, _ in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("规则 \(index + 1)").font(.callout.weight(.medium))
                        Spacer()
                        Button {
                            var list = doc.root[base + ".rules"].array ?? []
                            guard list.indices.contains(index) else { return }
                            list.remove(at: index)
                            doc.root[base + ".rules"] = list.isEmpty ? .null : .array(list)
                            doc.markDirty()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    ForEach(Schema.inlineRuleFields) { spec in
                        FieldRowView(doc: doc, path: "\(base).rules.\(index).\(spec.key)", spec: spec)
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
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.05)))
    }
}

// MARK: - 在线更新

struct RuleUpdatePanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var doc: ConfigDocument
    @VState private var tasks: [RuleSetTask] = []
    @VState private var catalogSelection: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                configuredCard
                catalogCard
                logCard
            }
            .padding(14)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onAppear { tasks = RuleUpdater.tasks(config: doc.root) }
        .onChange(of: doc.root) { _, _ in tasks = RuleUpdater.tasks(config: doc.root) }
    }

    private var configuredCard: some View {
        Card(title: "配置中的规则集", icon: "square.stack.3d.down.right", trailing: AnyView(
            HStack(spacing: 8) {
                if state.ruleUpdating {
                    ProgressView(value: state.ruleUpdateProgress)
                        .frame(width: 110)
                }
                Button("全部更新") {
                    let snapshot = tasks
                    Task { await state.updateAllRuleSets(tasks: snapshot) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(state.ruleUpdating || tasks.filter(\.isDownloadable).isEmpty)
            }
        )) {
            if tasks.isEmpty {
                Text("配置中的 route.rule_set 为空。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(tasks) { task in
                        HStack(spacing: 10) {
                            Text(task.kind.title.uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(badgeColor(task.kind).opacity(0.15)))
                                .foregroundStyle(badgeColor(task.kind))
                                .frame(width: 64)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.tag).font(.callout.weight(.medium))
                                Text(task.destination ?? task.note)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if let size = task.currentSize {
                                Text(ByteFormat.size(size))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Button("更新") {
                                Task { await state.updateSingleRuleSet(task) }
                            }
                            .controlSize(.small)
                            .disabled(!task.isDownloadable || state.ruleUpdating)
                        }
                        .padding(.vertical, 5)
                        Divider().opacity(0.4)
                    }
                }
            }
            Text("提示：远程（remote）规则集由 sing-box 自动下载，修改后需要重启。本地（local）规则集点击“更新”会直接覆盖文件。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func badgeColor(_ kind: RuleSetTask.Kind) -> Color {
        switch kind {
        case .geosite: return .blue
        case .geoip: return .purple
        case .gfwlist: return .orange
        case .remoteInConfig: return .teal
        }
    }

    private var catalogCard: some View {
        Card(title: "下载 geosite / geoip 到规则目录", icon: "arrow.down.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text("选中的规则集会保存到 \(state.settings.configDirectory)，并作为 local 规则集添加到配置里。")
                    .font(.caption).foregroundStyle(.secondary)
                ruleSetGrid(prefix: "geosite", tags: RuleUpdater.suggestedGeosite)
                Divider()
                ruleSetGrid(prefix: "geoip", tags: RuleUpdater.suggestedGeoip)
                HStack {
                    Text("已选 \(catalogSelection.count) 个").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("清空选择") { catalogSelection.removeAll() }
                        .controlSize(.small)
                        .disabled(catalogSelection.isEmpty)
                    Button {
                        addAndDownload()
                    } label: {
                        Label("添加到配置并下载", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(catalogSelection.isEmpty || state.ruleUpdating)
                }
            }
        }
    }

    private func ruleSetGrid(prefix: String, tags: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(prefix).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 6)], alignment: .leading, spacing: 4) {
                ForEach(tags, id: \.self) { tag in
                    let exists = tasks.contains { $0.tag == tag }
                    Toggle(isOn: Binding(
                        get: { catalogSelection.contains(tag) },
                        set: { on in
                            if on { catalogSelection.insert(tag) } else { catalogSelection.remove(tag) }
                        }
                    )) {
                        HStack(spacing: 4) {
                            Text(tag).font(.system(size: 11, design: .monospaced))
                            if exists {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 9)).foregroundStyle(.green)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(exists)
                }
            }
        }
    }

    private func addAndDownload() {
        let directory = state.settings.configDirectory
        var sets = doc.root["route"]["rule_set"].array ?? []
        let existingTags = Set(sets.compactMap { $0["tag"].string })
        var newTasks: [RuleSetTask] = []
        for tag in catalogSelection.sorted() {
            guard !existingTags.contains(tag) else { continue }
            let kind: RuleSetTask.Kind = tag.hasPrefix("geoip") ? .geoip : .geosite
            let task = RuleUpdater.catalogTask(tag: tag, kind: kind, directory: directory)
            guard let path = task.destination else { continue }
            sets.append(.object([
                "type": .string("local"),
                "tag": .string(tag),
                "format": .string("binary"),
                "path": .string(path),
            ]))
            newTasks.append(task)
        }
        doc.root["route"]["rule_set"] = .array(sets)
        doc.markDirty()
        catalogSelection.removeAll()
        tasks = RuleUpdater.tasks(config: doc.root)
        Task {
            await state.updateAllRuleSets(tasks: newTasks)
            state.alert = AlertMessage(title: "已下载规则集", message: "已添加 \(newTasks.count) 个规则集，记得保存配置并重启 sing-box 生效。")
        }
    }

    private var logCard: some View {
        Card(title: "更新日志", icon: "doc.text") {
            if state.ruleUpdateLog.isEmpty {
                Text("尚未执行更新").font(.caption).foregroundStyle(.tertiary)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(state.ruleUpdateLog.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            if state.ruleUpdating {
                ProgressView(value: state.ruleUpdateProgress)
                    .padding(.top, 4)
            }
            HStack {
                Text("更新的是磁盘文件，sing-box 需要重启后才会使用新规则。")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button {
                    state.restart()
                } label: {
                    Label("重启 sing-box 使规则生效", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(!state.running && !state.externalProcess)
            }
        }
    }
}
