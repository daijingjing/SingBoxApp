import SwiftUI
import SingBoxCore

// MARK: - 统一尺寸

enum Layout {
    /// 表单控件统一高度（配合 .controlSize(.large)）
    static let labelWidth: CGFloat = 140
    static let cardCorner: CGFloat = 14
    static let cardPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 14
    static let rowSpacing: CGFloat = 12
    static let labelFont = Font.system(size: 13)
    static let valueFont = Font.system(size: 13)
}

/// 表单控件统一外观：更高的控件 + 清楚的字号
struct FormControlStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .controlSize(.large)
            .font(Layout.valueFont)
    }
}

extension View {
    func formControl() -> some View { modifier(FormControlStyle()) }
}

// MARK: - 基础组件

struct Card<Content: View>: View {
    var title: String?
    var icon: String?
    var trailing: AnyView?
    let content: () -> Content

    init(title: String? = nil, icon: String? = nil, trailing: AnyView? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(.system(size: 12)).foregroundStyle(.secondary) }
                    if let title { Text(title).font(.system(size: 13.5, weight: .semibold)) }
                    Spacer()
                    if let trailing { trailing }
                }
            }
            content()
        }
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Layout.cardCorner, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: Layout.cardCorner, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct StatusDot: View {
    var color: Color
    var pulsing: Bool = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(color.opacity(0.35), lineWidth: pulsing ? 4 : 0))
            .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulsing)
    }
}

struct TrafficGraph: View {
    var samples: [SpeedSample]
    var height: CGFloat = 70

    var body: some View {
        Canvas { context, size in
            let maxValue = max(samples.map { max($0.download, $0.upload) }.max() ?? 1, 1024)
            let stepX = samples.count > 1 ? size.width / CGFloat(samples.count - 1) : size.width

            func path(for keyPath: KeyPath<SpeedSample, Double>, close: Bool) -> Path {
                var path = Path()
                let points = samples.enumerated().map { index, sample -> CGPoint in
                    let value = sample[keyPath: keyPath]
                    let y = size.height - CGFloat(value / maxValue) * (size.height - 6) - 3
                    return CGPoint(x: CGFloat(index) * stepX, y: y)
                }
                guard let first = points.first else { return path }
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                if close, let last = points.last {
                    path.addLine(to: CGPoint(x: last.x, y: size.height))
                    path.addLine(to: CGPoint(x: first.x, y: size.height))
                    path.closeSubpath()
                }
                return path
            }

            if samples.count > 1 {
                context.fill(path(for: \.download, close: true),
                             with: .linearGradient(Gradient(colors: [Color.accentColor.opacity(0.32), Color.accentColor.opacity(0.02)]),
                                                   startPoint: .zero,
                                                   endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(path(for: \.download, close: false),
                               with: .color(.accentColor), lineWidth: 1.6)
                context.stroke(path(for: \.upload, close: false),
                               with: .color(.orange), lineWidth: 1.2)
            }
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 1))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 1))
            context.stroke(baseline, with: .color(Color.primary.opacity(0.08)), lineWidth: 1)
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
        .overlay {
            if samples.count < 2 {
                Text("暂无流量数据")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct StatTile: View {
    var title: String
    var value: String
    var icon: String
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.caption2)
                Text(title).font(.caption2)
            }
            .foregroundStyle(color)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(0.10)))
    }
}

// MARK: - 字段编辑器

struct FieldSectionView: View {
    @ObservedObject var doc: ConfigDocument
    var base: String
    var section: FieldSection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = section.title {
                HStack(spacing: 6) {
                    if let icon = section.icon {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.78))
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 2)
                Divider().opacity(0.5)
            }
            ForEach(section.fields) { spec in
                FieldRowView(doc: doc, path: joined(spec.key), spec: spec)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.05)))
    }

    private func joined(_ key: String) -> String {
        base.isEmpty ? key : base + "." + key
    }
}

struct FieldRowView: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var spec: FieldSpec

    var body: some View {
        HStack(alignment: isTall ? .top : .center, spacing: Layout.rowSpacing) {
            label
            control
            Spacer(minLength: 0)
        }
        .frame(minHeight: 28)
    }

    /// label 是否需要跟多行控件顶端对齐
    private var isTall: Bool {
        switch spec.kind {
        case .list, .textarea, .longText, .tagList, .choiceList: return true
        default: return false
        }
    }

    @ViewBuilder
    private var control: some View {
        switch spec.kind {
        case .tag:
            VStack(alignment: .leading, spacing: 4) {
                TextField(spec.placeholder, text: doc.tagBinding(path, ref: spec.ref ?? .outbound))
                    .textFieldStyle(.roundedBorder)
                    .formControl()
                    .frame(maxWidth: 400)
                TagStatusHint(doc: doc, tag: doc.root[path].string ?? "", ref: spec.ref ?? .outbound)
            }
        case .tagPicker:
            TagRefPicker(doc: doc, path: path, ref: spec.ref ?? .outbound)
        case .tagList:
            TagListEditor(doc: doc, path: path, ref: spec.ref ?? .ruleSet)
                .frame(maxWidth: 440)
        case .choiceList:
            ChoiceListEditor(doc: doc, path: path, options: spec.options)
                .frame(maxWidth: 440)
        case .toggle:
            Toggle("", isOn: doc.boolBinding(path))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.large)
        case .list:
            StringListEditor(doc: doc, path: path, placeholder: spec.placeholder)
                .frame(maxWidth: 440)
        case .textarea:
            TextField(spec.placeholder, text: doc.textBinding(path), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .formControl()
                .font(.system(size: 12.5, design: .monospaced))
                .lineLimit(2...6)
                .frame(maxWidth: 440)
        case .longText:
            // 私钥这类长文本：存成单个字符串（保留换行），固定高度、可滚动
            LongTextEditor(doc: doc, path: path, placeholder: spec.placeholder)
                .frame(maxWidth: 440)
        case .picker:
            Picker("", selection: pickerBinding) {
                Text("（默认）").tag("")
                let current = doc.root[path].string ?? ""
                if !current.isEmpty && !spec.options.contains(current) {
                    Text(current).tag(current)
                }
                ForEach(spec.options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
            .formControl()
            .frame(width: 240)
        case .number:
            TextField(spec.placeholder, text: doc.numberTextBinding(path))
                .textFieldStyle(.roundedBorder)
                .formControl()
                .multilineTextAlignment(.trailing)
                .frame(width: 170)
        case .text:
            TextField(spec.placeholder, text: doc.textBinding(path))
                .textFieldStyle(.roundedBorder)
                .formControl()
                .frame(maxWidth: 400)
        }
    }

    private var pickerBinding: Binding<String> {
        if spec.prunesActionFields { return doc.actionBinding(path) }
        if spec.prunesTransportFields { return doc.transportTypeBinding(path) }
        return doc.stringBinding(path)
    }

    private var label: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(spec.label)
                .font(Layout.labelFont)
                .foregroundStyle(.primary.opacity(0.72))
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            if let help = spec.help, spec.kind != .list, spec.kind != .textarea, spec.kind != .longText {
                Text(help).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: Layout.labelWidth, alignment: .trailing)
        .padding(.top, isTall ? 6 : 0)
    }
}

/// tag 定义处的提示：是否为空 / 重复，以及改名会影响多少处引用
struct TagStatusHint: View {
    @ObservedObject var doc: ConfigDocument
    var tag: String
    var ref: TagRef

    var body: some View {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Text("\(ref.title) 必填，其它地方都从这里选")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
        } else if doc.isDuplicateTag(trimmed, ref: ref) {
            Text("\(ref.title) 重复了，请改成唯一的名字")
                .font(.system(size: 10))
                .foregroundStyle(.red)
        } else {
            let count = doc.tagReferenceCount(trimmed, ref: ref)
            Text(count > 0 ? "已同步 \(count) 处引用" : "暂无引用")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }
}

/// tag 引用处：只能从已有 tag 里选（不会手写导致不一致）
struct TagRefPicker: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var ref: TagRef

    private var stored: JSONValue { doc.root[path] }
    private var options: [String] { doc.tagOptions(ref) }

    /// 当前值；如果是对象等复杂类型，保留原始 JSON 以便原样展示
    private var current: String {
        if stored.isNull { return "" }
        if let value = stored.string { return value }
        return stored.compactJSON
    }

    private var isUnknown: Bool {
        !current.isEmpty && !options.contains(current)
    }

    private var selection: Binding<String> {
        Binding(
            get: { current },
            set: { newValue in
                doc.root[path] = newValue.isEmpty ? .null : .string(newValue)
                doc.markDirty()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Picker("", selection: selection) {
                Text("（未设置）").tag("")
                if isUnknown {
                    Text("\(stored.string == nil ? "自定义" : "未定义")：\(current)").tag(current)
                }
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .formControl()
            .frame(width: 240)
            if isUnknown {
                Text(options.isEmpty ? "还没有可选的 \(ref.title)" : "这个 \(ref.title) 在配置里不存在，请重新选择")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// tag 引用处（多选）：从已有 tag 里勾选，顺序可调整
struct TagListEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var ref: TagRef

    var body: some View {
        MultiChoiceEditor(
            doc: doc,
            path: path,
            current: doc.listStrings(path),
            options: doc.tagOptions(ref),
            title: ref.title,
            emptyText: "尚未选择任何 \(ref.title)",
            unknownText: "（不存在）",
            icon: "tag"
        )
    }
}

/// 固定枚举的多选（protocol / network / query_type ...）
struct ChoiceListEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var options: [String]

    var body: some View {
        MultiChoiceEditor(
            doc: doc,
            path: path,
            current: doc.listStrings(path),
            options: options,
            title: "取值",
            emptyText: "尚未选择",
            unknownText: "（自定义值）",
            icon: "checklist"
        )
    }
}

/// 多选列表的通用界面：当前值 + 勾选菜单 + 顺序调整
struct MultiChoiceEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var current: [String]
    var options: [String]
    var title: String
    var emptyText: String
    var unknownText: String
    var icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if current.isEmpty {
                Text(emptyText)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(current, id: \.self) { value in
                    HStack(spacing: 6) {
                        Image(systemName: options.contains(value) ? icon : "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(options.contains(value) ? Color.secondary : Color.orange)
                        Text(value)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(options.contains(value) ? Color.primary : Color.orange)
                        if !options.contains(value) {
                            Text(unknownText).font(.system(size: 10)).foregroundStyle(.orange)
                        }
                        Spacer(minLength: 0)
                        Button { remove(value) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("从列表移除")
                        if let index = current.firstIndex(of: value), index > 0 {
                            Button { move(value, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.borderless)
                                .help("上移")
                        }
                    }
                }
            }
            Menu {
                if options.isEmpty {
                    Text("没有可选项").disabled(true)
                } else {
                    ForEach(options, id: \.self) { value in
                        Button {
                            toggle(value)
                        } label: {
                            if current.contains(value) {
                                Label(value, systemImage: "checkmark")
                            } else {
                                Text(value)
                            }
                        }
                    }
                }
            } label: {
                Label("选择\(title)", systemImage: "plus.circle")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .controlSize(.large)
            .fixedSize()
            .padding(.top, 2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.14)))
    }

    private func apply(_ values: [String]) {
        doc.setList(path, values, numeric: false)
    }

    private func toggle(_ value: String) {
        var values = current
        if let index = values.firstIndex(of: value) {
            values.remove(at: index)
        } else {
            values.append(value)
        }
        apply(values)
    }

    private func remove(_ value: String) {
        apply(current.filter { $0 != value })
    }

    private func move(_ value: String, by delta: Int) {
        var values = current
        guard let index = values.firstIndex(of: value) else { return }
        let target = index + delta
        guard values.indices.contains(target) else { return }
        values.swapAt(index, target)
        apply(values)
    }
}

/// 多行列表编辑器：一行一项，逗号也会被当作分隔符
struct StringListEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var placeholder: String = ""

    @VState private var text: String = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(4)
            if text.isEmpty, !placeholder.isEmpty {
                Text(placeholder)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 9)
                    .padding(.top, 7)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.16)))
        .onAppear { reload() }
        .onChange(of: path) { _, _ in reload() }
        .onChange(of: text) { _, newValue in commit(newValue) }
        .onChange(of: doc.root) { _, _ in
            // 只有当外部真的改了这份列表（例如 tag 重命名）才回写，否则会把
            // 用户刚输入的换行吃掉（空行会被过滤掉）
            if parsed(text) != doc.listStrings(path) { reload() }
        }
    }

    private func parsed(_ value: String) -> [String] {
        value.split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func reload() {
        text = doc.listStrings(path).joined(separator: "\n")
    }

    private func commit(_ value: String) {
        doc.setList(path, parsed(value))
    }
}

/// 多行长文本（私钥等）：存成单个字符串，换行原样保留
struct LongTextEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var placeholder: String = ""
    var height: CGFloat = 92

    @VState private var text: String = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(4)
            if text.isEmpty, !placeholder.isEmpty {
                Text(placeholder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 9)
                    .padding(.top, 7)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.16)))
        .onAppear { reload() }
        .onChange(of: path) { _, _ in reload() }
        .onChange(of: text) { _, newValue in commit(newValue) }
        .onChange(of: doc.root) { _, _ in
            // 外部改了（例如高级 JSON 编辑）才同步，避免回写时把光标挪走
            if (doc.root[path].string ?? "") != text { reload() }
        }
    }

    private func reload() {
        text = doc.root[path].string ?? ""
    }

    private func commit(_ value: String) {
        guard value != (doc.root[path].string ?? "") else { return }
        doc.root[path] = value.isEmpty ? .null : .string(value)
        doc.markDirty()
    }
}

/// 高级：直接编辑某个节点的 JSON
struct RawJSONEditor: View {
    @ObservedObject var doc: ConfigDocument
    var path: String
    var height: CGFloat = 170

    @VState private var text: String = ""
    @VState private var error: String?
    @VState private var loadedPath: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if path.isEmpty {
                Text("此处编辑整个配置文件").font(.caption).foregroundStyle(.secondary)
            }
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: height)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
                Spacer()
                Button("还原") { load() }
                Button("应用") { apply() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(error != nil)
            }
        }
        .onAppear { load() }
        .onChange(of: path) { _, _ in load() }
        .onChange(of: text) { _, _ in validate() }
    }

    private func load() {
        loadedPath = path
        let value = path.isEmpty ? doc.root : doc.root[path]
        text = value.isNull ? "{}" : value.prettyJSON()
        validate()
    }

    private func apply() {
        do {
            let value: JSONValue
            if path.isEmpty {
                value = try JSONValue.parse(text)
                doc.root = value
                doc.markDirty()
            } else {
                value = try JSONValue.parse(text)
                doc.root[path] = value
                doc.markDirty()
            }
            error = nil
        } catch {
            self.error = "JSON 语法错误：\(error.localizedDescription)"
        }
    }

    private func validate() {
        if let parsed = try? JSONValue.parse(text) {
            if path.isEmpty {
                if parsed.object == nil {
                    error = "顶层必须是 JSON 对象"
                    return
                }
            }
            error = nil
        } else {
            error = "JSON 语法错误"
        }
    }
}
