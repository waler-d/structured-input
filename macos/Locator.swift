import AppKit
import ApplicationServices

// Search only geometry and control metadata. Never read AXValue or the chat text.
struct InputLocator {
    let process: AXUIElement
    let window: AXUIElement
    let host: CGRect
    let pointer: CGPoint
    private var seen = Set<AXUIElement>()
    private var best: (item: AXUIElement, score: Int, source: String)?
    private var container: AXUIElement?
    private var deadline = 0.0

    init(process: AXUIElement, window: AXUIElement, host: CGRect, pointer: CGPoint) {
        self.process = process
        self.window = window
        self.host = host
        self.pointer = pointer
    }

    static func score(role: String, editable: Bool, focused: Bool, marked: Bool,
                      rect: CGRect, host: CGRect, pointer: CGPoint) -> Int? {
        guard rect.width >= min(120, host.width * 0.35), rect.height >= 8,
              rect.height < host.height * 0.85, host.contains(CGPoint(x: rect.midX, y: rect.midY)),
              role != "AXWebArea", role != "AXWindow" else { return nil }
        let multiline = role == "AXTextArea"
        let lower = rect.midY < host.minY + host.height * 0.46
        let wide = rect.width >= min(320, host.width * 0.38)
        guard editable || marked || multiline || role == "AXTextField" else { return nil }
        guard focused || marked || (wide && lower) || (multiline && wide && rect.contains(pointer)) else { return nil }
        var score = focused ? 50 : 0
        if marked { score += 55 }
        if multiline { score += 30 }
        if lower { score += 20 }
        if wide { score += 15 }
        if rect.contains(pointer) { score += 10 }
        return score
    }

    private mutating func consider(_ item: AXUIElement, focused: Bool, source: String) {
        guard seen.insert(item).inserted, let rect = frame(item), host.intersects(rect),
              rect.width >= 60, rect.height >= 8, rect.height < host.height * 0.85,
              let role = attribute(item, kAXRoleAttribute) as? String,
              ["AXTextArea", "AXTextField", "AXGroup", "AXScrollArea", "AXUnknown"].contains(role) else { return }
        let subrole = attribute(item, kAXSubroleAttribute) as? String ?? ""
        guard !["AXSecureTextField", "AXSearchField"].contains(subrole) else { return }
        let classes = attribute(item, "AXDOMClassList") as? [String] ?? []
        let identifier = attribute(item, "AXDOMIdentifier") as? String ?? ""
        let marked = classes.contains("ProseMirror") || identifier == "prompt-textarea" ||
            classes.contains("tiptap") || classes.contains("composer-input")
        let editable = attribute(item, "AXEditable") as? Bool == true ||
            attribute(item, "AXContentEditable") as? Bool == true ||
            attribute(item, "AXARIAIsMultiline") as? Bool == true
        // A contenteditable may expose only its enclosing group. Use it only
        // when the focus or mouse is inside and no actual editor was found.
        if container == nil, role == "AXGroup", focused || rect.contains(pointer),
           rect.width >= min(340, host.width * 0.45), rect.height >= 32,
           rect.height <= min(240, host.height * 0.38), rect.midY < host.midY {
            container = item
        }
        guard let score = Self.score(role: role, editable: editable, focused: focused, marked: marked,
                                     rect: rect, host: host, pointer: pointer),
              score > (best?.score ?? -1) else { return }
        best = (item, score, source + "/" + role)
    }

    private mutating func inspectParents(_ start: AXUIElement?, source: String) {
        var item = start
        for _ in 0..<14 {
            guard let current = item, !CFEqual(current, window), !seen.contains(current),
                  ProcessInfo.processInfo.systemUptime < deadline else { break }
            consider(current, focused: source == "focus", source: source)
            item = element(current, kAXParentAttribute)
        }
    }

    mutating func locate(focus: AXUIElement?, expanded: Bool) -> AXUIElement? {
        deadline = ProcessInfo.processInfo.systemUptime + (expanded ? 0.45 : 0.10)
        inspectParents(focus, source: "focus")
        if best == nil, let top = NSScreen.screens.first?.frame.maxY {
            var points = [pointer]
            if expanded {
                for dy in [90.0, 125.0, 62.0, 165.0] {
                    points.append(CGPoint(x: host.midX + host.width * 0.10, y: host.minY + dy))
                }
            }
            for point in points where host.contains(point) {
                if ProcessInfo.processInfo.systemUptime >= deadline { break }
                var hit: AXUIElement?
                AXUIElementCopyElementAtPosition(process, Float(point.x), Float(top - point.y), &hit)
                guard let hit, let owner = element(hit, kAXWindowAttribute), CFEqual(owner, window) else { continue }
                inspectParents(hit, source: "hit")
                if best != nil { break }
            }
        }
        if expanded && best == nil {
            // Visit the trailing branches first, where the composer usually lives.
            var stack = [window]
            var visited = Set<AXUIElement>()
            while let item = stack.popLast(), visited.count < 450,
                  ProcessInfo.processInfo.systemUptime < deadline {
                guard visited.insert(item).inserted else { continue }
                consider(item, focused: false, source: "tree")
                if let best, best.score >= 65 { break }
                var count: CFIndex = 0
                guard AXUIElementGetAttributeValueCount(item, kAXChildrenAttribute as CFString, &count) == .success,
                      count > 0 else { continue }
                var children: CFArray?
                let limit = min(count, 40)
                AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, count - limit, limit, &children)
                if let children = children as? [AXUIElement] { stack.append(contentsOf: children) }
            }
        }
        if expanded, best == nil, let container {
            best = (container, 0, "estimated/group")
        }
        if expanded || best != nil {
            NSLog("InputLocator source=%@ inspected=%d", best?.source ?? "unavailable", seen.count)
        }
        return best?.item
    }
}
