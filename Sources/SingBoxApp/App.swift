import SwiftUI
import AppKit
import Combine
import SingBoxCore

// =============================================================================
// 应用入口：NSStatusItem + NSPopover（自己控制弹出位置与外观），
// 其余窗口用 NSWindow + NSHostingController 管理。
// =============================================================================

@main
struct SingBoxMain {
    @MainActor
    static func main() {
        PreviewRenderer.runIfRequested()

        let app = NSApplication.shared
        let delegate = AppDelegate()
        AppDelegate.shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

extension Notification.Name {
    static let singBoxClosePopover = Notification.Name("SingBoxClosePopover")
}

// MARK: - 菜单栏图标

enum StatusIcon {
    static func image(running: Bool, external: Bool = false) -> NSImage {
        let symbol: String
        if external {
            symbol = "shield.lefthalf.filled"
        } else if running {
            symbol = "shield.fill"
        } else {
            symbol = "shield.slash"
        }
        let base = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        if external || running {
            let color: NSColor = external ? .systemOrange : .systemGreen
            let configuration = base.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sing-Box")?
                .withSymbolConfiguration(configuration) ?? NSImage(size: NSSize(width: 16, height: 16))
            image.isTemplate = false
            return image
        }
        // 停止状态使用模板图标，自动适配浅色/深色菜单栏
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sing-Box")?
            .withSymbolConfiguration(base) ?? NSImage(size: NSSize(width: 16, height: 16))
        image.isTemplate = true
        return image
    }
}

enum CompactSpeed {
    static func string(_ bytesPerSecond: Double) -> String {
        let value = max(bytesPerSecond, 0)
        if value < 1024 { return "0K" }
        if value < 1024 * 1024 { return String(format: "%.0fK", value / 1024) }
        if value < 1024 * 1024 * 1024 { return String(format: "%.1fM", value / 1024 / 1024) }
        return String(format: "%.1fG", value / 1024 / 1024 / 1024)
    }
}

// MARK: - AppDelegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static var shared: AppDelegate?

    let state = AppState()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    /// 点击面板外部时自动收起
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        observeState()
        NotificationCenter.default.addObserver(forName: .singBoxClosePopover, object: nil, queue: .main) { _ in
            Task { @MainActor in AppDelegate.shared?.closePopover() }
        }
        if CommandLine.arguments.contains("--popover-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.popoverTest() }
        }
        if CommandLine.arguments.contains("--menu-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.menuTest() }
        }
        if CommandLine.arguments.contains("--popover-click-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.popoverClickTest() }
        }
        if CommandLine.arguments.contains("--popover-dismiss-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.popoverDismissTest() }
        }
    }

    /// 开发自检：主菜单里的标准快捷键（⌘V / ⌘A / ⌘C / ⌘Z / ⌘W）是否真的生效
    private func menuTest() {
        setvbuf(stdout, nil, _IONBF, 0)
        let menus = NSApp.mainMenu?.items.compactMap { $0.submenu?.title } ?? []
        print("MENUTEST 主菜单:", menus)

        // 用一个真实的 NSTextView（配置页的 TextField / TextEditor 底层就是它）来验证
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 100))
        let textView = NSTextView(frame: scroll.bounds)
        textView.isRichText = false
        textView.allowsUndo = true
        scroll.documentView = textView
        let window = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 360, height: 100),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: true)
        window.title = "menu-test"
        window.isReleasedWhenClosed = false    // 关窗后还要读 isVisible，不能被释放
        window.contentView = scroll

        // 备份用户剪贴板，测试完还原
        let pasteboard = NSPasteboard.general
        let backup = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString("HELLO", forType: .string)

        enum Key: CGKeyCode {
            case v = 9, c = 8, a = 0, z = 6, w = 13
        }

        func focus() {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(textView)
        }

        func post(_ key: Key) {
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key.rawValue, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: key.rawValue, keyDown: false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }

        var failures = 0
        func check(_ ok: Bool, _ label: String) {
            print(ok ? "PASS \(label)" : "FAIL \(label)")
            if !ok { failures += 1 }
        }

        // 第二阶段：真正的 SwiftUI TextEditor（配置页 JSON / 列表编辑器就是它）
        final class Box: ObservableObject { @Published var text = "" }
        let box = Box()
        let host = NSHostingView(rootView: TextEditor(text: Binding(get: { box.text },
                                                                    set: { box.text = $0 }))
            .font(.system(size: 13))
            .padding(6)
            .frame(width: 460, height: 160))
        let swiftUIWindow = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 460, height: 160),
                                     styleMask: [.titled, .closable, .resizable],
                                     backing: .buffered, defer: true)
        swiftUIWindow.title = "menu-test-swiftui"
        swiftUIWindow.isReleasedWhenClosed = false
        swiftUIWindow.contentView = host

        func clickInSwiftUIEditor() {
            NSApp.activate(ignoringOtherApps: true)
            swiftUIWindow.makeKeyAndOrderFront(nil)
            let center = NSPoint(x: swiftUIWindow.frame.midX, y: swiftUIWindow.frame.midY)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let point = CGPoint(x: center.x, y: primaryHeight - center.y)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }

        var steps: [() -> Void] = [
            { focus(); post(.v) },
            { check(textView.string == "HELLO", "⌘V 粘贴（内容=\(textView.string.debugDescription)）") },
            { focus(); post(.a) },
            { check(textView.selectedRange().length == textView.string.count
                    && !textView.string.isEmpty, "⌘A 全选（\(NSStringFromRange(textView.selectedRange()))）") },
            { focus(); pasteboard.clearContents(); post(.c) },
            { check(pasteboard.string(forType: .string) == "HELLO", "⌘C 拷贝") },
            { focus(); textView.insertText("X", replacementRange: textView.selectedRange()) },
            { focus(); post(.z) },
            { check(textView.string == "HELLO", "⌘Z 撤销（内容=\(textView.string.debugDescription)）") },
            { NSApp.activate(ignoringOtherApps: true); post(.w) },
            { check(!window.isVisible, "⌘W 关闭窗口") },
            // SwiftUI TextEditor：先点进去取焦点，再 ⌘V
            { clickInSwiftUIEditor() },
            { },   // 留一拍给 SwiftUI 把焦点交给内部的 PlatformTextView
            { NSApp.activate(ignoringOtherApps: true); swiftUIWindow.makeKeyAndOrderFront(nil); post(.v) },
            { check(box.text == "HELLO", "SwiftUI TextEditor ⌘V（内容=\(box.text.debugDescription)）") },
            { NSApp.activate(ignoringOtherApps: true); post(.a); post(.c) },
            { check(pasteboard.string(forType: .string) == "HELLO", "SwiftUI TextEditor ⌘A/⌘C") },
        ]

        func run() {
            guard !steps.isEmpty else {
                print(failures == 0 ? "MENUTEST 全部通过" : "MENUTEST 失败项=\(failures)")
                pasteboard.clearContents()
                if let backup { pasteboard.setString(backup, forType: .string) }
                exit(failures == 0 ? 0 : 1)
            }
            let step = steps.removeFirst()
            step()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { run() }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { run() }
    }

    /// 开发自检：打印状态栏图标与 popover 的实际位置，确认锚点正确
    private func popoverTest() {
        togglePopover()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let button = self.statusItem.button {
                let rectInWindow = button.convert(button.bounds, to: nil)
                let screenRect = button.window?.convertToScreen(rectInWindow)
                print("STATUSBUTTON", screenRect.map { NSStringFromRect($0) } ?? "nil")
            }
            if let window = self.popover?.contentViewController?.view.window {
                print("POPOVER", NSStringFromRect(window.frame))
                print("CONTENT", NSStringFromRect(window.contentLayoutRect))
            } else {
                print("POPOVER nil")
            }
            fflush(stdout)
            self.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) }
        }
    }

    /// 开发自检：真点一下面板里的按钮，确认事件能到 SwiftUI
    private func popoverClickTest() {
        togglePopover()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let window = self.popover?.contentViewController?.view.window else {
                print("CLICKTEST no popover"); fflush(stdout); exit(1)
            }
            print("CLICKTEST popover frame=\(NSStringFromRect(window.frame)) active=\(NSApp.isActive)")

            // 面板右上角的「打开概览窗口」按钮（用内容视图坐标换算，避免手动猜偏移）
            let content = self.popover!.contentViewController!.view
            let localPoint = NSPoint(x: content.bounds.width - 25, y: 27)   // SwiftUI 宿主视图是 flipped 坐标

            let windowPoint = content.convert(localPoint, to: nil)
            let cocoaPoint = window.convertPoint(toScreen: windowPoint)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let point = CGPoint(x: cocoaPoint.x, y: primaryHeight - cocoaPoint.y)


            func click() {
                CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                        mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
                CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                        mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            }

            click()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                click()   // 第一次点击可能只用来激活 App
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    let titles = NSApp.windows.filter { $0.isVisible }.map { $0.title }
                    print(titles.contains("Sing-Box 概览") ? "PASS 面板内按钮可点击" : "FAIL 面板内按钮没有响应")
                    print("CLICKTEST popover still shown: \(self.popover?.isShown ?? false)")
                    fflush(stdout)
                    self.closePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
                }
            }
        }
    }

    /// 测试用：构造一个「点击了某个窗口」的事件交给面板收起逻辑
    private func simulateMouseDown(window: NSWindow, at screenPoint: NSPoint) {
        guard let event = NSEvent.mouseEvent(with: .leftMouseDown,
                                             location: window.convertPoint(fromScreen: screenPoint),
                                             modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        handlePopupEvent(event)
    }

    /// 开发自检：面板内点击不收起、点状态栏图标不收起、点外部自动收起
    private func popoverDismissTest() {
        togglePopover()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let popWindow = self.popover?.contentViewController?.view.window else {
                print("FAIL 面板没有弹出"); fflush(stdout); exit(1)
            }
            print("POPOVER shown:", self.popover?.isShown ?? false)

            // 1) 面板内部点击
            self.simulateMouseDown(window: popWindow, at: NSPoint(x: 10, y: 10))
            print(self.popover?.isShown == true ? "PASS 面板内点击不收起" : "FAIL 面板内点击被收起")

            // 2) 点状态栏图标（由 togglePopover 自己处理）
            let button = self.statusItem.button!
            let rectInWindow = button.convert(button.bounds, to: nil)
            let statusRect = button.window!.convertToScreen(rectInWindow)
            self.simulateMouseDown(window: button.window!, at: NSPoint(x: statusRect.midX, y: statusRect.midY))
            print(self.popover?.isShown == true ? "PASS 点菜单栏图标不收起" : "FAIL 点菜单栏图标被收起")

            // 3) 点面板外部（真实的 HID 级点击，落在桌面上）
            let outside = CGPoint(x: 40, y: 40)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                    mouseCursorPosition: outside, mouseButton: .left)?.post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                    mouseCursorPosition: outside, mouseButton: .left)?.post(tap: .cghidEventTap)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                print(self.popover == nil ? "PASS 点外部自动收起" : "FAIL 点外部没有收起")

                // 4) Esc
                self.togglePopover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let window = self.popover?.contentViewController?.view.window,
                       let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                     isARepeat: false, keyCode: 53) {
                        self.handlePopupEvent(escape)
                    }
                    print(self.popover == nil ? "PASS Esc 收起" : "FAIL Esc 没有收起")
                    fflush(stdout)
                    self.closePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        if state.settings.stopOnQuit, state.helperReady, state.running || state.externalProcess {
            _ = try? ControlClient.send(.stop(), timeout: 8)
        }
    }

    // MARK: 主菜单
    //
    // 菜单栏 App（.accessory）也可以有主菜单。⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⌘W / ⌘Q
    // 这些快捷键并不是文本控件自己处理的，而是通过主菜单项的 keyEquivalent 分发
    // 到 first responder 的 copy: / paste: / cut: / selectAll: … 动作。
    // 之前没有主菜单，所以配置界面里的输入框、JSON 编辑器都无法复制粘贴。

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "SingBox")
        appMenu.addItem(withTitle: "关于 Sing-Box",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Sing-Box",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其它",
                                         action: #selector(NSApplication.hideOtherApplications(_:)),
                                         keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部",
                        action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Sing-Box",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 编辑菜单：target 留空，沿响应链找到当前第一响应者（NSTextView / NSTextField）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 窗口菜单（有它才会自动列出已打开的窗口）
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化",
                           action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭",
                           action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: 状态栏

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = StatusIcon.image(running: false)
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Sing-Box"
        }
        statusItem = item
    }

    private func observeState() {
        state.$running
            .combineLatest(state.$externalProcess, state.$stats, state.settings.$showTrafficInMenuBar)
            .receive(on: RunLoop.main)
            .sink { [weak self] running, external, stats, showSpeed in
                self?.updateStatusItem(running: running, external: external, stats: stats, showSpeed: showSpeed)
            }
            .store(in: &cancellables)
    }

    private func updateStatusItem(running: Bool, external: Bool, stats: ConnectionsSummary, showSpeed: Bool) {
        guard let button = statusItem?.button else { return }
        button.image = StatusIcon.image(running: running, external: external)
        if showSpeed, running || external {
            let text = " ↓\(CompactSpeed.string(stats.downloadSpeed)) ↑\(CompactSpeed.string(stats.uploadSpeed))"
            button.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.labelColor,
            ])
        } else {
            button.attributedTitle = NSAttributedString(string: "")
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    // MARK: 弹出面板

    func togglePopover() {
        if let popover, popover.isShown {
            closePopover()
            return
        }
        guard let button = statusItem.button else { return }

        let root = AnyView(MenuPanelView().environmentObject(state))
        let host = NSHostingController(rootView: root)
        host.view.layoutSubtreeIfNeeded()
        var height = host.view.fittingSize.height
        if !height.isFinite || height < 160 { height = 560 }
        height = min(height, 860)
        host.view.frame = NSRect(x: 0, y: 0, width: 388, height: height)

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = host
        pop.contentSize = NSSize(width: 388, height: height)
        popover = pop
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
        NSApp.activate(ignoringOtherApps: true)
        installDismissMonitors()
    }

    func closePopover() {
        removeDismissMonitors()
        popover?.performClose(nil)
        popover = nil
        statusItem?.button?.highlight(false)
    }

    func popoverDidClose(_ notification: Notification) {
        removeDismissMonitors()
        popover = nil
        statusItem?.button?.highlight(false)
    }

    // MARK: 点击外部自动收起

    private func installDismissMonitors() {
        removeDismissMonitors()
        // 点其它 App / 桌面
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePopover() }
        }
        // 点本 App 的其它位置（包括菜单栏图标、自己开出来的窗口）
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
            MainActor.assumeIsolated {
                AppDelegate.shared?.handlePopupEvent(event)
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        globalClickMonitor = nil
        localClickMonitor = nil
    }

    /// 点击落在面板内、状态栏图标上、或者面板弹出的菜单/子面板里时不要收起
    fileprivate func handlePopupEvent(_ event: NSEvent) {
        guard let popover, popover.isShown else { return }
        if event.type == .keyDown {
            if event.keyCode == 53 { closePopover() }   // Esc
            return
        }
        if NSApp.modalWindow != nil { return }          // 文件选择等模态窗口
        let target = NSApp.window(withWindowNumber: event.windowNumber)
        let point = target.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
        if isInsideStatusItem(point) { return }
        if let target {
            if target === popover.contentViewController?.view.window { return }
            if target.sheetParent === popover.contentViewController?.view.window { return }
            if target.level.rawValue >= NSWindow.Level.popUpMenu.rawValue { return }
            let name = String(describing: type(of: target))
            if name.contains("Menu") || name.contains("Popover") || name.contains("Tooltip") { return }
        }
        if let frame = popover.contentViewController?.view.window?.frame, frame.contains(point) { return }
        closePopover()
    }

    private func isInsideStatusItem(_ location: NSPoint) -> Bool {
        guard let button = statusItem.button, let window = button.window else { return false }
        let rectInWindow = button.convert(button.bounds, to: nil)
        let screenRect = window.convertToScreen(rectInWindow)
        return screenRect.insetBy(dx: -2, dy: -2).contains(location)
    }

    // MARK: 右键菜单

    private func showContextMenu() {
        let menu = NSMenu()
        let statusTitle = state.externalProcess ? "运行中（外部进程）" : (state.running ? "运行中" : "已停止")
        let statusItem = NSMenuItem(title: "状态：\(statusTitle)", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        menu.addItem(.separator())

        if state.running || state.externalProcess {
            add(to: menu, title: "停止", action: #selector(menuStop))
            add(to: menu, title: "重启", action: #selector(menuRestart))
        } else {
            add(to: menu, title: "启动", action: #selector(menuStart))
        }
        menu.addItem(.separator())
        add(to: menu, title: "概览", action: #selector(menuDashboard))
        add(to: menu, title: "编辑配置", action: #selector(menuConfig))
        add(to: menu, title: "流量统计", action: #selector(menuStats))
        add(to: menu, title: "运行日志", action: #selector(menuLogs))
        add(to: menu, title: "设置", action: #selector(menuSettings))
        menu.addItem(.separator())
        add(to: menu, title: "退出", action: #selector(menuQuit))

        self.statusItem.menu = menu
        self.statusItem.button?.performClick(nil)
        self.statusItem.menu = nil
    }

    private func add(to menu: NSMenu, title: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func menuStart() { state.start() }
    @objc private func menuStop() { state.stop() }
    @objc private func menuRestart() { state.restart() }
    @objc private func menuDashboard() { WindowManager.shared.open(.dashboard, state: state) }
    @objc private func menuConfig() {
        state.doc.loadIfNeeded(path: state.settings.configPath)
        WindowManager.shared.open(.config, state: state)
    }
    @objc private func menuStats() { WindowManager.shared.open(.stats, state: state) }
    @objc private func menuLogs() { WindowManager.shared.open(.logs, state: state) }
    @objc private func menuSettings() { WindowManager.shared.open(.settings, state: state) }
    @objc private func menuQuit() { state.quit() }
}

// MARK: - 窗口管理

@MainActor
final class WindowManager {
    static let shared = WindowManager()

    enum Kind: String, CaseIterable {
        case dashboard, config, stats, logs, settings

        var title: String {
            switch self {
            case .dashboard: return "Sing-Box 概览"
            case .config: return "Sing-Box 配置"
            case .stats: return "流量统计"
            case .logs: return "运行日志"
            case .settings: return "设置"
            }
        }

        var size: NSSize {
            switch self {
            case .dashboard: return NSSize(width: 880, height: 720)
            case .config: return NSSize(width: 1120, height: 780)
            case .stats: return NSSize(width: 860, height: 660)
            case .logs: return NSSize(width: 900, height: 600)
            case .settings: return NSSize(width: 660, height: 700)
            }
        }

        var minSize: NSSize {
            switch self {
            case .dashboard: return NSSize(width: 760, height: 560)
            case .config: return NSSize(width: 980, height: 640)
            case .stats: return NSSize(width: 760, height: 520)
            case .logs: return NSSize(width: 700, height: 420)
            case .settings: return NSSize(width: 620, height: 560)
            }
        }
    }

    private var controllers: [Kind: NSWindowController] = [:]

    func open(_ kind: Kind, state: AppState) {
        NotificationCenter.default.post(name: .singBoxClosePopover, object: nil)

        if let controller = controllers[kind], let window = controller.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let content: AnyView
        switch kind {
        case .dashboard:
            content = AnyView(DashboardView().environmentObject(state))
        case .config:
            content = AnyView(ConfigEditorView().environmentObject(state))
        case .stats:
            content = AnyView(StatsView().environmentObject(state))
        case .logs:
            content = AnyView(LogView().environmentObject(state))
        case .settings:
            content = AnyView(SettingsView(settings: state.settings).environmentObject(state))
        }

        let host = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: host)
        window.title = kind.title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(kind.size)
        window.minSize = kind.minSize
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("SingBox.\(kind.rawValue)")
        window.center()
        window.tabbingMode = .disallowed

        let controller = NSWindowController(window: window)
        controllers[kind] = controller
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
