import AppKit
import ApplicationServices
import Carbon.HIToolbox

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}

func element(_ owner: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = attribute(owner, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func frame(_ item: AXUIElement) -> CGRect? {
    guard let pos = attribute(item, kAXPositionAttribute), let size = attribute(item, kAXSizeAttribute),
          CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s),
          s.width > 0, s.height > 0, let top = NSScreen.screens.first?.frame.maxY else { return nil }
    return CGRect(x: p.x, y: top - p.y - s.height, width: s.width, height: s.height)
}

private func isEditor(_ item: AXUIElement) -> Bool {
    guard let role = attribute(item, kAXRoleAttribute) as? String,
          (attribute(item, kAXSubroleAttribute) as? String) != "AXSecureTextField" else { return false }
    return role == kAXTextAreaRole || role == kAXTextFieldRole ||
        (attribute(item, "AXEditable") as? Bool == true)
}

// Capture the specific window and editor at invocation. Never type into a newly focused window.
final class Target {
    let app: NSRunningApplication
    let process: AXUIElement
    let window: AXUIElement
    let field: AXUIElement?
    let name: String
    var bounds: CGRect? { frame(window) }
    private let editor: AXUIElement?
    private let fallback: InputPlacement?
    var input: CGRect? {
        guard let host = bounds else { return nil }
        if let editor, let rect = frame(editor), rect.height < host.height * 0.85,
           host.intersects(rect) { return rect }
        return fallback?.rect(in: host)
    }
    var calibrationKey: String { "position." + (app.bundleIdentifier ?? name) }

    static func supports(name: String, bundleID: String?) -> Bool {
        bundleID == "com.openai.codex" || ["claude", "codex", "antigravity"].contains(name.lowercased())
    }

    init?(_ app: NSRunningApplication, pointer: CGPoint, expanded: Bool) {
        guard let name = app.localizedName, Self.supports(name: name, bundleID: app.bundleIdentifier),
              AXIsProcessTrusted() else { return nil }
        self.app = app
        self.name = name
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.35)
        // Chromium-based apps may not expose focused text fields until requested.
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let focus = element(ax, kAXFocusedUIElementAttribute)
        guard let window = element(ax, kAXFocusedWindowAttribute)
                ?? focus.flatMap({ element($0, kAXWindowAttribute) })
                ?? element(ax, kAXMainWindowAttribute) else { return nil }
        self.window = window
        process = ax
        field = focus
        guard let host = frame(window) else { return nil }
        var locator = InputLocator(process: ax, window: window, host: host, pointer: pointer)
        let located = locator.locate(focus: focus, expanded: expanded)
        editor = located
        fallback = located.flatMap(frame).map { InputPlacement(rect: $0, host: host) }
    }

    var verified: Bool {
        guard !app.isTerminated, app.isActive, let field,
              let active = element(process, kAXFocusedWindowAttribute), CFEqual(active, window),
              let focus = element(process, kAXFocusedUIElementAttribute), CFEqual(focus, field)
        else { return false }
        return isEditor(focus)
    }

    func key(_ code: Int, command: Bool = false) throws {
        guard verified else { throw Problem("请在原聊天输入框点一下，再按 ⌥⌘M。") }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
        else { throw Problem("无法发送按键") }
        down.flags = command ? .maskCommand : []
        up.flags = down.flags
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }
}

private func sleepFor(_ seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(min(30, max(0, seconds)) * 1_000_000_000))
}

@MainActor
func deliver(_ text: String, images: [String], to target: Target, store: Store,
             hide: () -> Void) async throws {
    let config = store.config
    let urls = try images.map(store.image)
    var output = text
    var attachments = [Data]()
    if config["image_mode"] as? String == "path" {
        for (index, url) in urls.enumerated() {
            guard store.fm.fileExists(atPath: url.path) else { throw Problem("截图文件丢失") }
            output += "\n[图\(index + 1)] \(url.path)"
        }
    } else {
        attachments = try urls.map(store.png)
    }
    hide()
    target.app.activate(options: [.activateIgnoringOtherApps])
    for _ in 0..<20 {
        await sleepFor(0.075)
        if target.verified && NSEvent.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty { break }
    }
    guard target.verified else { throw Problem("未确认输入框，已保留草稿。可按 ⇧⌘C 复制。") }
    let board = NSPasteboard.general
    let restore = config["restore_clipboard"] as? Bool ?? true
    var previous = [NSPasteboardItem]()
    if restore {
        for item in board.pasteboardItems ?? [] {
            let clone = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { clone.setData(data, forType: type) }
            }
            if !clone.types.isEmpty { previous.append(clone) }
        }
    }
    var generation = board.changeCount
    func check() throws {
        guard target.verified, generation == board.changeCount,
              NSEvent.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty
        else { throw Problem("焦点、按键或剪贴板变化，已中止。请检查已粘贴内容。") }
    }
    defer {
        if restore && board.changeCount == generation {
            board.clearContents()
            if !previous.isEmpty { board.writeObjects(previous) }
        }
    }
    for data in attachments {
        try check()
        board.clearContents()
        guard board.setData(data, forType: .png) else { throw Problem("无法写入截图") }
        generation = board.changeCount
        try target.key(kVK_ANSI_V, command: true)
        await sleepFor(max(0.3, config["image_paste_delay"] as? Double ?? 0.8))
    }
    try check()
    board.clearContents()
    guard board.setString(output, forType: .string) else { throw Problem("无法写入文字") }
    generation = board.changeCount
    try target.key(kVK_ANSI_V, command: true)
    await sleepFor(min(1.5, 0.45 + Double(output.count) / 8000))
    if !attachments.isEmpty { await sleepFor(config["image_send_wait"] as? Double ?? 1.5) }
    try check()
    if config["auto_send"] as? Bool ?? true { try target.key(kVK_Return) }
    let record = output + urls.map { "\n" + $0.path }.joined()
    let url = store.history.appendingPathComponent(store.stamp + ".txt")
    try? record.write(to: url, atomically: true, encoding: .utf8)
}
