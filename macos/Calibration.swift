import AppKit

// Keep the bottom inset fixed as the chat window grows vertically.
struct InputPlacement {
    let values: [Double]

    init(rect: CGRect, host: CGRect) {
        values = [(rect.minX - host.minX) / host.width, rect.minY - host.minY,
                  rect.width / host.width, rect.height]
    }

    init?(key: String) {
        guard let data = UserDefaults.standard.array(forKey: key) as? [Double],
              data.count == 4, data.allSatisfy({ $0.isFinite }) else { return nil }
        values = data
    }

    func rect(in host: CGRect) -> CGRect {
        CGRect(x: host.minX + values[0] * host.width, y: host.minY + values[1],
               width: values[2] * host.width, height: values[3])
    }
}

@MainActor
final class CalibrationView: NSView {
    var finish: ((CGRect?) -> Void)?
    private var origin: CGPoint?
    private var selection = CGRect.zero
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.18).setFill()
        bounds.fill()
        NSColor.systemBlue.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        border.stroke()
        let hint = "拖动框选聊天输入框 · Esc 取消 · Delete 清除校准" as NSString
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.white, .backgroundColor: NSColor.black]
        hint.draw(at: CGPoint(x: bounds.midX - hint.size(withAttributes: style).width / 2,
                              y: bounds.maxY - 48), withAttributes: style)
    }

    override func mouseDown(with event: NSEvent) {
        origin = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = event.locationInWindow
        selection = CGRect(x: origin.x, y: origin.y, width: point.x - origin.x,
                           height: point.y - origin.y).standardized.intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard selection.width >= 150, selection.height >= 12 else { NSSound.beep(); return }
        finish?(window?.convertToScreen(selection))
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: finish?(nil)
        case 51, 117: finish?(.zero)
        default: NSSound.beep()
        }
    }
}
