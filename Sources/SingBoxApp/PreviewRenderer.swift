import SwiftUI
import AppKit
import SingBoxCore

/// 开发辅助：`SingBox --render-previews <目录>` 把各个界面离屏渲染成 PNG，
/// 便于在没有 Xcode / 无法截图时检查布局。
enum PreviewRenderer {
    @MainActor
    static func runIfRequested() {
        if CommandLine.arguments.contains("--selftest") {
            runSelfTest()
            fflush(stdout)
            exit(0)
        }
        if let index = CommandLine.arguments.firstIndex(of: "--control-test"),
           index + 1 < CommandLine.arguments.count {
            runControlTest(CommandLine.arguments[index + 1])
            fflush(stdout)
            exit(0)
        }
        if CommandLine.arguments.contains("--stats-test") {
            runStatsTest()
            fflush(stdout)
            exit(0)
        }
        guard let index = CommandLine.arguments.firstIndex(of: "--render-previews"),
              index + 1 < CommandLine.arguments.count else { return }
        let directory = CommandLine.arguments[index + 1]
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // 截图固定用浅色外观，避免无窗口快照时深浅模式混排导致看不清
        app.appearance = NSAppearance(named: .aqua)

        let previewDefaults = UserDefaults(suiteName: "com.singbox.app.preview") ?? .standard
        let settings = AppSettings(defaults: previewDefaults, persist: false)
        let state = AppState(settings: settings, preview: true)
        state.doc.loadIfNeeded(path: settings.configPath)
        state.helperReady = true
        state.running = true
        state.pid = 19925
        state.startedAt = Date().addingTimeInterval(-2726)
        // 预览用示例数据：一个 wireguard endpoint + 一些速度采样
        state.doc.root["endpoints"] = .array([
            .object([
                "type": .string("wireguard"),
                "tag": .string("wg-hk"),
                "system": .bool(false),
                "mtu": .number(1408),
                "address": .array([.string("10.66.66.2/32")]),
                "private_key": .string("yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="),
                "peers": .array([
                    .object([
                        "address": .string("wg.example.com"),
                        "port": .number(51820),
                        "public_key": .string("xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg="),
                        "reserved": .array([.number(0), .number(0), .number(0)]),
                        "allowed_ips": .array([.string("0.0.0.0/0"), .string("::/0")]),
                        "persistent_keepalive_interval": .number(25),
                    ]),
                ]),
            ]),
        ])
        // 预览用：一个 ssh 出站，用来检查 SSH 表单布局
        do {
            var ssh = ItemDefaults.outbound(type: "ssh")
            ssh["tag"] = .string("ssh-jump")
            ssh["server"] = .string("jump.example.com")
            ssh["user"] = .string("tunnel")
            ssh["private_key_path"] = .string("$HOME/.ssh/id_ed25519")
            ssh["client_version"] = .string("SSH-2.0-OpenSSH_9.6")
            ssh["cipher"] = .array([.string("aes128-ctr")])
            ssh["detour"] = .string("outbound-jp")
            var outbounds = state.doc.root["outbounds"].array ?? []
            outbounds.append(ssh)
            state.doc.root["outbounds"] = .array(outbounds)
        }
        let sshPreviewIndex = (state.doc.root["outbounds"].array ?? []).count - 1

        // 预览用：一条出站指向 wireguard 端点的规则，用来展示 preferred_by 字段
        if var rules = state.doc.root["route.rules"].array {
            let endpointTag = (state.doc.root["endpoints"].array ?? []).compactMap { $0["tag"].string }.first ?? "wg-hk"
            rules.insert(.object(["outbound": .string(endpointTag)]), at: 0)
            state.doc.root["route.rules"] = .array(rules)
        }
        state.samples = (0..<60).map { index in
            let down = 2.4e6 + sin(Double(index) / 5) * 1.6e6 + Double.random(in: 0...6e5)
            let up = 2.2e5 + cos(Double(index) / 7) * 1.4e5 + Double.random(in: 0...8e4)
            return SpeedSample(date: Date().addingTimeInterval(Double(index) - 60), upload: up, download: down)
        }
        state.stats = ConnectionsSummary(downloadTotal: 8_420_000_000, uploadTotal: 640_000_000,
                                         activeConnections: 3, memory: 92_000_000,
                                         downloadSpeed: 2_600_000, uploadSpeed: 240_000, rows: [])

        let stoppedState = AppState(settings: settings, preview: true)
        stoppedState.doc.loadIfNeeded(path: settings.configPath)
        stoppedState.helperReady = false

        let scenarios: [(String, AnyView, CGSize)] = [
            ("menu-panel", AnyView(MenuPanelView().environmentObject(state)), CGSize(width: 388, height: 580)),
            ("menu-panel-no-helper", AnyView(MenuPanelView().environmentObject(stoppedState)), CGSize(width: 388, height: 580)),
            ("dashboard", AnyView(DashboardView().environmentObject(state)), CGSize(width: 880, height: 720)),
            ("config-editor", AnyView(ConfigEditorView().environmentObject(state)), CGSize(width: 1120, height: 780)),
            ("config-general", AnyView(GeneralTab(doc: state.doc)), CGSize(width: 1000, height: 1100)),
            ("config-outbounds", AnyView(OutboundsTab(doc: state.doc)), CGSize(width: 1000, height: 1100)),
            ("config-outbound-ssh", AnyView(OutboundDetailView(doc: state.doc, index: sshPreviewIndex).padding(16)),
             CGSize(width: 900, height: 1340)),
            ("config-inbounds", AnyView(InboundsTab(doc: state.doc)), CGSize(width: 1000, height: 800)),
            ("config-endpoints", AnyView(EndpointsTab(doc: state.doc)), CGSize(width: 1000, height: 800)),
            ("config-routes", AnyView(RoutesTab(doc: state.doc)), CGSize(width: 1000, height: 900)),
            ("config-route-rule", AnyView(RouteRuleDetailView(doc: state.doc, index: 0).padding(16)),
             CGSize(width: 900, height: 1700)),
            ("config-rulesets", AnyView(RuleSetsTab(doc: state.doc).environmentObject(state)), CGSize(width: 1000, height: 900)),
            ("config-rulesets-update", AnyView(RuleUpdatePanel(doc: state.doc).environmentObject(state)), CGSize(width: 1000, height: 1000)),
            ("config-dns", AnyView(DNSTab(doc: state.doc)), CGSize(width: 1000, height: 900)),
            ("stats", AnyView(StatsView().environmentObject(state)), CGSize(width: 860, height: 660)),
            ("logs", AnyView(LogView().environmentObject(state)), CGSize(width: 900, height: 600)),
            ("settings", AnyView(SettingsView(settings: settings).environmentObject(state)), CGSize(width: 660, height: 700)),
        ]

        for (name, view, size) in scenarios {
            if name.hasPrefix("menu-panel") {
                let probe = NSHostingView(rootView: view)
                probe.layoutSubtreeIfNeeded()
                print("fittingSize[\(name)] = \(probe.fittingSize)")
                print("intrinsicContentSize[\(name)] = \(probe.intrinsicContentSize)")
            }
            render(view: view, size: size, to: "\(directory)/\(name).png")
        }
        renderStatusIcons(to: "\(directory)/status-icons.png")
        print("previews written to \(directory)")
        exit(0)
    }

    /// 开发自检：走 AppState 的启动/重启/停止流程（需要预先启动 helper）
    @MainActor
    private static func runControlTest(_ configPath: String) {
        let settings = AppSettings(persist: false)
        settings.configPath = configPath
        settings.singboxBinary = NSHomeDirectory() + "/sing-box/bin/sing-box"
        settings.clashAutoInject = true
        settings.clashController = "127.0.0.1:19090"
        settings.stopOnQuit = false
        let state = AppState(settings: settings)

        runSyncVoid { await state.refreshStatus(force: true) }
        print("helper ready:", state.helperReady)
        waitUntil(40) { !state.busy }
        state.start()
        waitUntil(40) { !state.busy }
        print("after start: running=\(state.running) pid=\(String(describing: state.pid)) alert=\(state.alert?.message ?? "-")")
        runSyncVoid { try? await Task.sleep(nanoseconds: 2_500_000_000) }
        print("stats: reachable=\(state.statsReachable) memory=\(state.stats.memory) connections=\(state.stats.activeConnections) speed=\(state.stats.downloadSpeed)")

        state.restart()
        waitUntil(40) { !state.busy }
        print("after restart: running=\(state.running) pid=\(String(describing: state.pid)) alert=\(state.alert?.message ?? "-")")

        state.stop()
        waitUntil(40) { !state.busy }
        print("after stop: running=\(state.running) alert=\(state.alert?.message ?? "-")")
        print("clash config injected: \(state.doc.root["experimental.clash_api.external_controller"].string ?? "nil")")
    }

    @MainActor
    private static func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// 开发自检：通过特权助手启动 sing-box，并验证 Clash API 统计
    @MainActor
    private static func runStatsTest() {
        let workDir = "/tmp/singbox-statstest"
        try? FileManager.default.createDirectory(atPath: workDir, withIntermediateDirectories: true)
        let config = workDir + "/config.json"
        let binary = NSHomeDirectory() + "/sing-box/bin/sing-box"
        let log = workDir + "/sing-box.log"
        print("helper reachable:", ControlClient.helperReachable())
        let start = runSync { try? ControlClient.send(.init(cmd: "start", config: config, workdir: workDir,
                                                           log: log, binary: binary), timeout: 30) }
        print("start:", String(describing: start))
        runSyncVoid { try? await Task.sleep(nanoseconds: 1_500_000_000) }

        let endpoint = ClashEndpoint(baseURL: URL(string: "http://127.0.0.1:19090")!, secret: "")
        let first = runSync { try? await ClashClient.connections(endpoint: endpoint) }
        print("stats before:", String(describing: first))

        let fetched = runSync { try? await Downloader.fetch(urlString: "http://127.0.0.1:18888/", proxy: "127.0.0.1:18080") }
        print("proxy fetch bytes:", fetched?.data.count ?? -1)

        runSyncVoid { try? await Task.sleep(nanoseconds: 600_000_000) }
        let second = runSync { try? await ClashClient.connections(endpoint: endpoint) }
        print("stats after: total=\(second?.downloadTotal ?? -1) rows=\(second?.rows.count ?? -1) memory=\(second?.memory ?? -1)")
        if let row = second?.rows.first {
            print("first row: host=\(row.host) chains=\(row.chains) type=\(row.type)")
        }
        let version = runSync { try? await ClashClient.version(endpoint: endpoint) }
        print("clash version:", version ?? "nil")

        let stop = runSync { try? ControlClient.send(.stop(), timeout: 20) }
        print("stop:", String(describing: stop))
    }

    /// 开发自检：配置读写 + 规则集更新 + gfwlist 转换
    @MainActor
    private static func runSelfTest() {
        let settings = AppSettings(persist: false)
        let doc = ConfigDocument()
        let workDir = "/tmp/singbox-selftest"
        let tempConfig = workDir + "/config.json"
        try? FileManager.default.createDirectory(atPath: workDir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: tempConfig)
        do {
            try FileManager.default.copyItem(atPath: settings.configPath, toPath: tempConfig)
        } catch {
            print("SELFTEST copy \(settings.configPath) -> \(tempConfig) failed: \(error)")
        }
        do {
            try doc.load(from: tempConfig)

            // 修改：加一个 wireguard endpoint、一个 mixed 入站、改 tag
            doc.appendItem("endpoints", item: .object([
                "type": .string("wireguard"),
                "tag": .string("wg-test"),
                "system": .bool(false),
                "address": .array([.string("10.1.0.2/32")]),
                "private_key": .string("yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="),
                "peers": .array([.object([
                    "address": .string("1.2.3.4"),
                    "port": .number(51820),
                    "public_key": .string("xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg="),
                    "allowed_ips": .array([.string("0.0.0.0/0"), .string("::/0")]),
                ])]),
            ]))
            doc.appendItem("inbounds", item: .object([
                "type": .string("mixed"),
                "tag": .string("mixed-test"),
                "listen": .string("127.0.0.1"),
                "listen_port": .number(2080),
            ]))
            doc.appendItem("route.rules", item: .object([
                "action": .string("route"),
                "rule_set": .array([.string("geosite-cn")]),
                "outbound": .string("direct"),
                "invert": .bool(false),
            ]))
            doc.root["route"]["rule_set"].array?.isEmpty
            var sets = doc.root["route"]["rule_set"].array ?? []
            sets.append(.object([
                "type": .string("local"),
                "tag": .string("geosite-youtube"),
                "format": .string("binary"),
                "path": .string("/tmp/singbox-selftest/geosite-youtube.srs"),
            ]))
            doc.root["route"]["rule_set"] = .array(sets)

            // SSH 出站：按 Schema 的表单字段生成一份，交给下面的 sing-box check 验证
            do {
                var ssh = ItemDefaults.outbound(type: "ssh")
                ssh["tag"] = .string("ssh-test")
                ssh["server"] = .string("192.0.2.10")
                ssh["user"] = .string("tunnel")
                ssh["password"] = .string("secret")
                ssh["private_key_path"] = .string("$HOME/.ssh/id_ed25519")
                ssh["private_key_passphrase"] = .string("")
                ssh["host_key_algorithms"] = .array([.string("ssh-ed25519")])
                ssh["client_version"] = .string("SSH-2.0-OpenSSH_9.6")
                ssh["cipher"] = .array([.string("aes128-ctr")])
                ssh["mac"] = .array([.string("hmac-sha2-256")])
                ssh["kex_algorithm"] = .array([.string("curve25519-sha256")])
                ssh["detour"] = .string("direct")
                ssh["domain_resolver"] = .string("dns-local")
                doc.appendItem("outbounds", item: ssh)
                print("SELFTEST ssh outbound fields: \(Schema.outboundKeys("ssh").sorted())")
                let sshIndex = (doc.root["outbounds"].array ?? []).count - 1
                print("SELFTEST ssh outbound json: \(doc.root["outbounds.\(sshIndex)"].compactJSON)")
            }
            doc.root["experimental"]["clash_api"] = .object(["external_controller": .string("127.0.0.1:9090"), "secret": .string("")])

            // MARK: 联动自检（tag 改名 / 删除清理 / 切换类型 / 切换动作）
            SELFTEST: do {
                let original = doc.root
                // 1) 改 tag 名 → 引用一起改
                doc.root = doc.root.renamingTag(from: "geosite-openai", to: "openai", ref: .ruleSet)
                let allSets = (doc.root["route.rules"].array ?? []).map { $0["rule_set"].stringList }
                print("SELFTEST rename tag: rules=\(allSets)")
                doc.root = original

                // 2) 删除定义时清理引用
                let directRefs = doc.tagReferenceLocations("direct", ref: .outbound)
                let directIndex = (doc.root["outbounds"].array ?? []).firstIndex { $0["tag"].string == "direct" }
                if let directIndex {
                    doc.removeItemAndReferences("outbounds", index: directIndex, tag: "direct", ref: .outbound)
                    print("SELFTEST delete direct: refs=\(directRefs) final=\(doc.root["route.final"].displayText)")
                    doc.root = original
                }

                // 3) 切换出站类型：保留 server / tls
                let vlessKeys = Schema.outboundKeys("vless")
                let trojanKeys = Schema.outboundKeys("trojan")
                doc.changeType("outbounds", index: 0,
                               newTemplate: ItemDefaults.outbound(type: "trojan"),
                               keepKeys: vlessKeys.intersection(trojanKeys))
                let switched = doc.root["outbounds.0"]
                print("SELFTEST change type: type=\(switched["type"].displayText) tag=\(switched["tag"].displayText) "
                      + "server=\(switched["server"].displayText) sni=\(switched["tls.server_name"].displayText) "
                      + "uuid=\(switched["uuid"].displayText)")

                // 4a) preferred_by 填的是端点 tag，改名时要跟着变
                let rulesBefore = original["route.rules"].array ?? []
                if let idx = rulesBefore.firstIndex(where: { !$0["preferred_by"].isNull }),
                   let endpointTag = rulesBefore[idx]["preferred_by"].stringList.first {
                    let renamed = original.renamingTag(from: endpointTag, to: endpointTag + "-x", ref: .outbound)
                    print("SELFTEST preferred_by rename: \(endpointTag) → \(endpointTag)-x, "
                          + "value=\(renamed["route.rules.\(idx).preferred_by"].stringList), "
                          + "endpoints=\(original.tags(for: .endpoint))")
                }

                // 4b) preferred_by：仅当出站是端点时才出现
                let endpointRule = JSONValue.object(["outbound": .string("wg-test")])
                let withEndpoint = Schema.routeRuleSections(action: "route", rule: endpointRule, outboundIsEndpoint: true)
                    .flatMap { $0.fields }.map(\.key)
                let withoutEndpoint = Schema.routeRuleSections(action: "route", rule: endpointRule, outboundIsEndpoint: false)
                    .flatMap { $0.fields }.map(\.key)
                print("SELFTEST preferred_by: endpoint=\(withEndpoint.contains("preferred_by")) "
                      + "normal=\(withoutEndpoint.contains("preferred_by"))")

                // 5) 切换规则动作：清掉只属于旧动作的字段
                doc.actionBinding("route.rules.0.action").wrappedValue = "resolve"
                print("SELFTEST change action: action=\(doc.root["route.rules.0.action"].displayText) "
                      + "outbound=\(doc.root["route.rules.0.outbound"].displayText)")
                doc.root = original
            }

            try doc.save()
            let check = CommandRunner.run(settings.singboxBinary, ["check", "-c", tempConfig, "-D", workDir], timeout: 30)
            print("SELFTEST check after edits: status=\(check.status)")
            if !check.output.isEmpty { print(check.output) }


        } catch {
            print("SELFTEST failed: \(error)")
        }

        let tasks = RuleUpdater.tasks(config: (try? JSONValue.parse(String(contentsOfFile: settings.configPath, encoding: .utf8))) ?? .object([:]))
        print("SELFTEST tasks:")
        for task in tasks { print("  - \(task.tag) [\(task.kind.rawValue)] -> \(task.destination ?? "-")") }

        let geosite = RuleUpdater.catalogTask(tag: "geosite-youtube", kind: .geosite, directory: "/tmp/singbox-selftest")
        let outcome = runSync { await RuleUpdater.update(geosite, proxy: nil) }
        print("SELFTEST update geosite-youtube: \(outcome.message)")

        // 模拟“启动前准备”：注入 clash_api + 校验 + 保存
        let settings2 = AppSettings(defaults: UserDefaults(suiteName: "com.singbox.app.preview") ?? .standard, persist: false)
        settings2.configPath = workDir + "/prepare.json"
        settings2.clashController = "127.0.0.1:19090"
        settings2.clashAutoInject = true
        try? FileManager.default.removeItem(atPath: settings2.configPath)
        try? FileManager.default.copyItem(atPath: settings.configPath, toPath: settings2.configPath)
        let state2 = AppState(settings: settings2)
        var prepareError: String?
        runSyncVoid {
            do { try await state2.prepareForStart() } catch { prepareError = error.localizedDescription }
        }
        print("SELFTEST prepare: \(prepareError ?? "ok")")
        if let injected = try? JSONValue.parse(String(contentsOfFile: settings2.configPath, encoding: .utf8))["experimental.clash_api.external_controller"].string {
            print("SELFTEST injected clash api: \(injected)")
        }

        let sample = "W0F1dG9Qcm94eSAwLjIuOV0KfHxnb29nbGUuY29tCnx8Ki5nb29nbGVhcGlzLmNvbQp8aHR0cDovL2V4YW1wbGUuY29tL2FiYw=="
        let listText = GfwlistConverter.decodeIfBase64(sample)
        let converted = GfwlistConverter.convert(listText)
        print("SELFTEST gfwlist rules: \(converted["rules"].array?.count ?? 0)")
        print(converted.compactJSON)
    }

    @MainActor
    private static func runSyncVoid(_ operation: @escaping () async -> Void) {
        let semaphore = DispatchSemaphore(value: 0)
        var done = false
        Task {
            await operation()
            done = true
            semaphore.signal()
        }
        while !done {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        _ = semaphore.wait(timeout: .now())
    }

    @MainActor
    private static func runSync<T>(_ operation: @escaping () async -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var result: T?
        Task {
            result = await operation()
            semaphore.signal()
        }
        while result == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = semaphore.wait(timeout: .now())
        }
        return result!
    }

    @MainActor
    private static func renderStatusIcons(to path: String) {
        let canvas = CGSize(width: 200, height: 110)
        let image = NSImage(size: canvas)
        image.lockFocus()
        NSColor(calibratedWhite: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 55, width: canvas.width, height: 55).fill()
        NSColor(calibratedWhite: 0.15, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: canvas.width, height: 55).fill()

        func draw(_ icon: NSImage, at point: CGPoint) {
            icon.draw(in: NSRect(x: point.x, y: point.y, width: 36, height: 36))
        }
        draw(StatusIcon.image(running: false), at: CGPoint(x: 25, y: 62))
        draw(StatusIcon.image(running: true), at: CGPoint(x: 110, y: 62))
        draw(StatusIcon.image(running: false), at: CGPoint(x: 25, y: 8))
        draw(StatusIcon.image(running: true), at: CGPoint(x: 110, y: 8))
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor
    private static func render(view: AnyView, size: CGSize, to path: String) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)

        // 用一层不透明背景包住，否则透明区域截图出来是黑的，文字会看不清
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        container.addSubview(host)

        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = container
        window.orderFrontRegardless()

        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()

        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return }
        container.cacheDisplay(in: container.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
        window.orderOut(nil)
    }
}
