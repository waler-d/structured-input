import AppKit
import WebKit
import ServiceManagement

@MainActor
final class Controller: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    let testing = CommandLine.arguments.contains("--self-test")
    let dock = Dock()
    var editor: Editor!
    var store: Store!
    var statusItem: NSStatusItem?
    var ready = false
    var sending = false
    var ending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            store = try Store(testing: testing)
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let bridge = try resource("bridge", "js")
            config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
            config.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart,
                                                                    forMainFrameOnly: true))
            editor = Editor(frame: dock.panel.contentView!.bounds, configuration: config)
            editor.navigationDelegate = self
            dock.panel.contentView = editor
            let html = try resource("ui", "html")
                .replacingOccurrences(of: "<head>", with: #"<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: blob:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'">"#)
                .replacingOccurrences(of: "Ctrl+Alt+M", with: "⌥⌘M")
                .replacingOccurrences(of: "Win+Shift+S", with: "⌃⇧⌘4")
                .replacingOccurrences(of: "Ctrl+", with: "⌘")
                .replacingOccurrences(of: "Ctrl", with: "⌘")
                .replacingOccurrences(of: "e.ctrlKey", with: "(e.ctrlKey || e.metaKey)")
                .replacingOccurrences(of: "user-select:none", with: "-webkit-user-select:none;user-select:none")
            editor.loadHTMLString(html, baseURL: nil)
            if testing {
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("WebKit test timeout"); exit(1) }
                return
            }
            menu()
            if !installKeys() { alert("部分全局热键已被占用。可从菜单栏图标打开编辑器。") }
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.dock.panel.isVisible, self.dock.panel.isKeyWindow,
                          self.dock.target != nil else { return }
                    self.dock.place()
                }
            }
            let trusted = AXIsProcessTrusted()
            NSLog("StructuredInput accessibility granted: %@", trusted ? "yes" : "no")
        } catch {
            if testing { print(error); exit(1) }
            alert("启动失败：" + error.localizedDescription)
            exit(1)
        }
    }

    func resource(_ name: String, _ type: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: type) else { throw Problem("缺少 " + name) }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func alert(_ text: String) {
        let box = NSAlert()
        box.messageText = "结构化输入"
        box.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        box.runModal()
    }

    func menu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        item.button?.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: "结构化输入")
            ?? NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "结构化输入")
        item.button?.toolTip = "结构化输入 · ⌥⌘M"
        let menu = NSMenu()
        for (label, action) in [("打开独立编辑器", #selector(standalone)), ("收起浮窗", #selector(hide)),
                                ("辅助功能权限", #selector(requestAccess)), ("打开数据文件夹", #selector(openFolder)),
                                ("退出结构化输入", #selector(quit))] {
            menu.addItem(withTitle: label, action: action, keyEquivalent: "").target = self
        }
        item.menu = menu
    }

    @objc func requestAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func openFolder() { NSWorkspace.shared.open(store.root) }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func standalone() { if !sending { show(nil) } }
    @objc func hide() {
        dock.panel.orderOut(nil)
        if dock.target?.app.isTerminated == false && NSApp.isActive {
            dock.target?.app.activate(options: [.activateIgnoringOtherApps])
        }
    }
    private var overlay: Panel?

    private func calibrate(_ host: CGRect, key: String, front: NSRunningApplication) {
        let panel = Panel(contentRect: host, styleMask: [.borderless], backing: .buffered, defer: false)
        let view = CalibrationView(frame: CGRect(origin: .zero, size: host.size))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = view
        view.finish = { [weak self] rect in
            if let rect {
                if rect.isEmpty {
                    UserDefaults.standard.removeObject(forKey: key)
                } else {
                    UserDefaults.standard.set(InputPlacement(rect: rect, host: host).values, forKey: key)
                }
            }
            self?.overlay?.orderOut(nil)
            self?.overlay = nil
            front.activate(options: [.activateIgnoringOtherApps])
        }
        overlay = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    func show(_ target: Target?, anchor: CGPoint? = nil, host: CGRect? = nil, key: String? = nil) {
        dock.calibrationHost = host
        dock.placement = key.flatMap { InputPlacement(key: $0) }
        dock.target = target
        dock.pointerAnchor = anchor
        dock.free = false
        dock.place()
        NSApp.activate(ignoringOtherApps: true)
        dock.panel.makeKeyAndOrderFront(nil)
        dock.panel.makeFirstResponder(editor)
        let name = target?.name ?? ""
        editor.callAsyncJavaScript("MI.onShow({name: title, focus:true, free:false})",
                                   arguments: ["title": name], in: nil, in: .page, completionHandler: nil)
    }

    func hotKey(_ id: UInt32) {
        if id == 2 { quit(); return }
        guard ready, !sending, overlay == nil else { return }
        if id == 0 && dock.panel.isKeyWindow { hide(); return }
        guard let front = NSWorkspace.shared.frontmostApplication,
              Target.supports(name: front.localizedName ?? "", bundleID: front.bundleIdentifier) else {
            standalone()
            editor.evaluateJavaScript("MI.toast('请切换到 ChatGPT、Codex、Claude 或 Antigravity 后再唤出')")
            return
        }
        let mouse = NSEvent.mouseLocation
        let trusted = AXIsProcessTrusted()
        NSLog("InputLocator accessibility=%@", trusted ? "yes" : "no")
        guard trusted else {
            screenPlacement(front, mouse: mouse, selecting: id == 1)
            return
        }
        connect(front, mouse: mouse, calibrate: id == 1, retries: 2)
    }

    private func screenPlacement(_ front: NSRunningApplication, mouse: CGPoint, selecting: Bool) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        let host = screen.visibleFrame
        let key = "screenRect." + (front.bundleIdentifier ?? "") + "." + screen.localizedName
        if selecting { calibrate(host, key: key, front: front); return }
        show(nil, anchor: mouse, host: host, key: key)
        if dock.placement == nil {
            editor.evaluateJavaScript("MI.toast('未连接聊天窗口。回到聊天窗口按 ⌥⌘K 框选输入框。')")
        }
    }

    private func connect(_ front: NSRunningApplication, mouse: CGPoint, calibrate: Bool, retries: Int) {
        guard front.isActive, !sending else { return }
        let candidate = Target(front, pointer: mouse, expanded: retries == 0)
        if !calibrate && candidate?.input == nil && retries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.connect(front, mouse: mouse, calibrate: calibrate, retries: retries - 1)
            }
            return
        }
        guard let target = candidate, let host = target.bounds else {
            screenPlacement(front, mouse: mouse, selecting: calibrate)
            return
        }
        let key = "inputRect." + target.calibrationKey
        if calibrate {
            self.calibrate(host, key: key, front: front)
            return
        }
        guard front.isActive else { return }
        dock.big = false
        show(target, anchor: mouse, host: host, key: key)
        if let rect = target.input {
            let actual = dock.panel.frame
            NSLog("InputLocator alignment dx=%.1f dy=%.1f dw=%.1f",
                  actual.minX - rect.minX, actual.minY - rect.minY, actual.width - rect.width)
        }
        if target.input == nil && dock.placement == nil {
            editor.evaluateJavaScript("MI.toast('未识别输入框。回到聊天窗口按 ⌥⌘K 框选一次。')")
        }
    }

    func applicationWillResignActive(_ notification: Notification) {
        overlay?.orderOut(nil)
        overlay = nil
        if !testing && !sending { dock.panel.orderOut(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard ready, !testing, !ending else { return .terminateNow }
        ending = true
        editor.evaluateJavaScript("flushDraft()") { result, _ in
            if let json = result as? String { try? json.write(to: self.store.draft, atomically: true, encoding: .utf8) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [Any], let op = body.first as? String
        else { reply(nil, "无效请求"); return }
        let args = Array(body.dropFirst())
        func str(_ i: Int) -> String { args.indices.contains(i) ? args[i] as? String ?? "" : "" }
        let ids = args.count > 1 ? args[1] as? [String] ?? [] : []
        func done(_ value: Any? = nil) { reply(value, nil) }
        do {
            switch op {
            case "editor_error":
                if testing { print("JavaScript error:", args); exit(1) }
                done()
            case "ready":
                done()
                Task { await self.didLoad() }
            case "get_config": done(store.config)
            case "load_draft": done(try? String(contentsOf: store.draft, encoding: .utf8))
            case "save_draft":
                try str(0).write(to: store.draft, atomically: true, encoding: .utf8)
                done(true)
            case "save_image":
                try store.saveImage(str(0), str(1))
                done(true)
            case "load_image":
                done("data:image/png;base64," + (try Data(contentsOf: store.image(str(0)))).base64EncodedString())
            case "save_map":
                let name = try store.saveMap(str(0), ids, str(2))
                done(["ok": true, "name": name] as [String: Any])
            case "send":
                guard !testing, !sending, let target = dock.target, !str(0).isEmpty else {
                    throw Problem("在聊天输入框按 ⌥⌘M 连接，或用 ⇧⌘C 复制。")
                }
                sending = true
                Task {
                    defer { self.sending = false }
                    do {
                        try await deliver(str(0), images: ids, to: target, store: store) { self.dock.panel.orderOut(nil) }
                        done(["ok": true])
                        if self.store.config["stay_after_send"] as? Bool ?? true, target.app.isActive { self.show(target) }
                    } catch {
                        self.show(target)
                        reply(nil, error.localizedDescription)
                    }
                }
            case "copy":
                NSPasteboard.general.clearContents()
                done(NSPasteboard.general.setString(str(0), forType: .string))
            case "paste_text": done(NSPasteboard.general.string(forType: .string))
            case "paste_image":
                if let data = NSImage(pasteboard: .general)?.tiffRepresentation,
                   let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                    done("data:image/png;base64," + png.base64EncodedString())
                } else { done() }
            case "open_path":
                let paths = ["images": store.images, "saved": store.saved, "config": store.settings, "history": store.history]
                if let url = paths[str(0)] { NSWorkspace.shared.open(url) }
                done()
            case "shortcut_state": done(["startup": SMAppService.mainApp.status == .enabled])
            case "toggle_shortcut":
                guard str(0) == "startup" else { throw Problem("请将应用拖到程序坞") }
                let service = SMAppService.mainApp
                if service.status == .enabled { try service.unregister() } else { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                done(["ok": true, "on": service.status == .enabled])
            case "hide": hide(); done()
            case "quit_app": done(); quit()
            case "begin_drag": dock.move(str(0)) { self.editor.evaluateJavaScript("MI.onFree(true)") }; done()
            case "redock", "set_mode":
                if op == "set_mode" { dock.big = str(0) == "big" }
                dock.free = false
                dock.place()
                editor.evaluateJavaScript("MI.onFree(false)")
                done()
            case "set_content_height":
                if let h = args.first as? NSNumber, h.doubleValue.isFinite {
                    dock.height = CGFloat(h.doubleValue)
                    if dock.panel.isVisible { dock.place() }
                }
                done()
            default: reply(nil, "未知操作")
            }
        } catch { reply(nil, error.localizedDescription) }
    }
}

@main
struct StructuredInput {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = Controller()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
