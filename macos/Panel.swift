import AppKit
import WebKit
import Carbon.HIToolbox

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Editor: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.isKeyWindow == true, flags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "q" { NSApp.terminate(nil); return true }
        if flags == .command {
            let commands = ["v": "paste:", "c": "copy:", "x": "cut:"]
            if let action = commands[key ?? ""] {
                return NSApp.sendAction(NSSelectorFromString(action), to: nil, from: self)
            }
        }
        // Allow the page to handle Command-Return, outline shortcuts and IME input.
        keyDown(with: event)
        return true
    }
}

@MainActor
final class Dock {
    let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 350),
                      styleMask: [.borderless], backing: .buffered, defer: false)
    var target: Target?
    var big = false
    var free = false
    var height: CGFloat = 330
    var drag: Timer?

    init() {
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.center()
    }

    func place() {
        guard !free else { return }
        let window = target?.bounds
        let screen = NSScreen.screens.max { a, b in
            func area(_ s: NSScreen) -> CGFloat {
                guard let w = window else { return s.frame.contains(NSEvent.mouseLocation) ? 1 : 0 }
                let r = s.frame.intersection(w)
                return r.isNull ? 0 : r.width * r.height
            }
            return area(a) < area(b)
        }
        guard let area = screen?.visibleFrame.insetBy(dx: 8, dy: 8) else { return }
        let host = window ?? area
        var x = host.midX, bottom = host.minY + 35
        var width = min(800, host.width * 0.72)
        if let t = target, let point = UserDefaults.standard.array(forKey: t.calibrationKey) as? [Double],
           point.count == 2 {
            x = host.minX + point[0] * host.width
            bottom = host.minY + point[1] - 45
        } else if let field = target?.input, field.width > 100, field.height < host.height * 0.65,
                  host.intersects(field) {
            x = field.midX
            bottom = field.minY
            width = field.width
        }
        width = min(area.width, max(480, big ? host.width * 0.93 : width))
        let h = min(area.height, big ? max(440, host.height * 0.88) : min(480, max(280, height)))
        if target == nil || big { bottom = host.midY - h / 2 }
        let r = CGRect(x: max(area.minX, min(area.maxX - width, x - width / 2)),
                       y: max(area.minY, min(area.maxY - h, bottom)), width: width, height: h).integral
        if r != panel.frame { panel.setFrame(r, display: true) }
    }

    func move(_ kind: String, changed: @escaping () -> Void) {
        drag?.invalidate()
        let start = NSEvent.mouseLocation, old = panel.frame
        drag = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons & 1 != 0 else { timer.invalidate(); return }
                let p = NSEvent.mouseLocation, dx = p.x - start.x, dy = p.y - start.y
                guard abs(dx) + abs(dy) >= 3 else { return }
                if !self.free { self.free = true; changed() }
                var r = old
                if kind == "move" { r = old.offsetBy(dx: dx, dy: dy) }
                else {
                    if kind.contains("e") { r.size.width = max(400, old.width + dx) }
                    if kind.contains("n") { r.size.height = max(220, old.height + dy) }
                    if kind.contains("w") { r.size.width = max(400, old.width - dx); r.origin.x = old.maxX - r.width }
                    if kind.contains("s") { r.size.height = max(220, old.height - dy); r.origin.y = old.maxY - r.height }
                }
                self.panel.setFrame(r, display: true)
            }
        }
    }
}

func installKeys() -> Bool {
    var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var hot = EventHotKeyID()
        let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hot)
        guard err == noErr, hot.signature == 0x53494D50 else { return OSStatus(eventNotHandledErr) }
        let id = hot.id
        DispatchQueue.main.async { (NSApp.delegate as? Controller)?.hotKey(id) }
        return noErr
    }, 1, &kind, nil, nil)
    var ok = status == noErr
    for (index, key) in [kVK_ANSI_M, kVK_ANSI_K, kVK_ANSI_Q].enumerated() {
        let id = EventHotKeyID(signature: 0x53494D50, id: UInt32(index))
        var ref: EventHotKeyRef?
        let modifiers = cmdKey | optionKey | (index == 2 ? shiftKey : 0)
        if RegisterEventHotKey(UInt32(key), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref) != noErr {
            ok = false
        }
    }
    return ok
}
