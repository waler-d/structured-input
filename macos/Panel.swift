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
    var pointerAnchor: CGPoint?
    var placement: InputPlacement?
    var calibrationHost: CGRect?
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
        let manual = (window ?? calibrationHost).flatMap { placement?.rect(in: $0) }
        let field = big ? nil : (target?.input ?? manual)
        let pointer = pointerAnchor ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.max { a, b in
            func area(_ s: NSScreen) -> CGFloat {
                guard let w = field ?? window else { return s.frame.contains(pointer) ? 1 : 0 }
                let r = s.frame.intersection(w)
                return r.isNull ? 0 : r.width * r.height
            }
            return area(a) < area(b)
        }
        guard let visible = screen?.visibleFrame else { return }
        let area = visible.insetBy(dx: 8, dy: 8)
        let host = window ?? area
        let h = min(area.height, big ? max(440, host.height * 0.88) : min(480, max(280, height)))
        if let field {
            let r = Self.inputFrame(field, height: h, visible: visible)
            if r != panel.frame { panel.setFrame(r, display: true) }
            return
        }
        var x = host.midX, bottom = host.minY + 35
        if let t = target, let point = UserDefaults.standard.array(forKey: t.calibrationKey) as? [Double],
           point.count == 2 {
            x = host.minX + point[0] * host.width
            bottom = host.minY + point[1] - 45
        }
        let width = min(area.width, max(480, big ? host.width * 0.93 : min(800, host.width * 0.72)))
        if big || (target == nil && pointerAnchor == nil) {
            bottom = host.midY - h / 2
        } else if let point = pointerAnchor, host.contains(point),
                  target.map({ UserDefaults.standard.array(forKey: $0.calibrationKey) == nil }) ?? true {
            x = point.x
            bottom = point.y - 36
        }
        let r = CGRect(x: max(area.minX, min(area.maxX - width, x - width / 2)),
                       y: max(area.minY, min(area.maxY - h, bottom)), width: width, height: h).integral
        if r != panel.frame { panel.setFrame(r, display: true) }
    }

    static func inputFrame(_ field: CGRect, height: CGFloat, visible: CGRect) -> CGRect {
        let width = min(field.width, visible.width)
        let height = min(max(height, field.height), visible.height)
        return CGRect(x: max(visible.minX, min(field.minX, visible.maxX - width)),
                      y: max(visible.minY, min(field.minY, visible.maxY - height)),
                      width: width, height: height)
    }

    func move(_ kind: String, changed: @escaping () -> Void) {
        drag?.invalidate()
        let start = NSEvent.mouseLocation, old = panel.frame
        drag = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard self != nil, NSEvent.pressedMouseButtons & 1 != 0 else { timer.invalidate(); return }
            DispatchQueue.main.async { [weak self] in
                guard let self, NSEvent.pressedMouseButtons & 1 != 0 else { return }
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
