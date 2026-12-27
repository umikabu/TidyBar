import AppKit
import ApplicationServices

struct MenuEntry {
    var title: String
    var enabled: Bool
    var checked: Bool
    var separator: Bool
    var children: [MenuEntry]
    var element: AXUIElement
}

/// Reads and presses other apps' status items through Accessibility. Every call here blocks on
/// another process, so it runs on `queue`, never on the main thread.
enum StatusItems {
    static let queue = DispatchQueue(label: "com.umikabu.TidyBar.items", qos: .userInitiated, attributes: .concurrent)

    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.3)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func items(pid: pid_t) -> [AXUIElement] {
        guard let bar = value(AXUIElementCreateApplication(pid), "AXExtrasMenuBar"),
            CFGetTypeID(bar) == AXUIElementGetTypeID()
        else { return [] }
        return children(bar as! AXUIElement)
    }

    static func label(_ element: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute] {
            if let text = string(element, name)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute)
        else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
            AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    // MARK: - Menus

    /// A copy of the item's closed menu, or nil if it has none that can be read in time.
    static func menu(of item: AXUIElement) -> [MenuEntry]? {
        let deadline = Date().addingTimeInterval(1)
        var count = 0

        func submenu(_ element: AXUIElement) -> AXUIElement? {
            children(element).first { string($0, kAXRoleAttribute) == kAXMenuRole }
        }
        func entries(_ menu: AXUIElement, depth: Int) -> [MenuEntry]? {
            var result: [MenuEntry] = []
            for child in children(menu) {
                guard Date() < deadline else { return nil }
                count += 1
                guard count <= 300 else { return nil }
                let title = string(child, kAXTitleAttribute) ?? ""
                let enabled = value(child, kAXEnabledAttribute) as? Bool ?? false
                let sub = depth < 4 ? submenu(child) : nil
                if title.isEmpty, sub == nil, enabled {
                    // A custom view without a title: only the app's own menu can show it.
                    return nil
                }
                var kids: [MenuEntry] = []
                if let sub {
                    guard let read = entries(sub, depth: depth + 1) else { return nil }
                    kids = read
                }
                result.append(
                    MenuEntry(
                        title: title, enabled: enabled,
                        checked: !(string(child, kAXMenuItemMarkCharAttribute) ?? "").isEmpty,
                        separator: title.isEmpty, children: kids, element: child))
            }
            return result
        }
        guard let root = submenu(item), let read = entries(root, depth: 0), read.contains(where: { !$0.separator })
        else { return nil }
        return read
    }

    // MARK: - Pressing

    /// True when the press was delivered. A press that opens a menu blocks until it closes, so
    /// a timeout also counts.
    static func press(_ element: AXUIElement, timeout: Float) -> Bool {
        AXUIElementSetMessagingTimeout(element, timeout)
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    static func windows(of pid: pid_t) -> Set<CGWindowID> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(
            list.compactMap { window in
                guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                    (window[kCGWindowAlpha as String] as? Double ?? 0) > 0
                else { return nil }
                return window[kCGWindowNumber as String] as? CGWindowID
            })
    }

    static func waitForNewWindow(of pid: pid_t, since before: Set<CGWindowID>, timeout: TimeInterval) -> Set<CGWindowID>
    {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let new = windows(of: pid).subtracting(before)
            if !new.isEmpty || Date() >= deadline { return new }
            usleep(30_000)
        }
    }

    static func waitUntilClosed(_ opened: Set<CGWindowID>, of pid: pid_t) {
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline, !windows(of: pid).isDisjoint(with: opened) { usleep(150_000) }
    }

    // MARK: - Hit testing

    static func element(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard
            AXUIElementCopyElementAtPosition(
                AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success
        else { return nil }
        return hit
    }

    static func pid(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    /// Whether the item is really drawn where its frame says: a hidden item keeps its old frame.
    static func isDrawn(_ item: AXUIElement, pid: pid_t) -> CGPoint? {
        guard let frame = frame(item), frame.width > 0, frame.width < 600, frame.height < 60 else { return nil }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard displays().contains(where: { $0.contains(point) && point.y - $0.minY < 50 }),
            let hit = element(at: point)
        else { return nil }
        if self.pid(hit) == pid { return point }
        // MenuBarAgent wraps each item in groups of its own.
        var level = [hit]
        for _ in 0..<3 {
            level = level.flatMap(children)
            if level.contains(where: { self.pid($0) == pid }) { return point }
        }
        return nil
    }

    /// The first of `pids` that publishes a menu bar item.
    static func waitForItems(pids: [pid_t], timeout: TimeInterval) -> pid_t? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let pid = pids.first(where: { !items(pid: $0).isEmpty }) { return pid }
            usleep(40_000)
        } while Date() < deadline
        return nil
    }

    static func waitUntilDrawn(pid: pid_t, index: Int, timeout: TimeInterval) -> (AXUIElement, CGPoint)? {
        let deadline = Date().addingTimeInterval(timeout)
        var last: CGPoint?
        while Date() < deadline {
            let all = items(pid: pid)
            if all.indices.contains(index), let point = isDrawn(all[index], pid: pid) {
                if last == point { return (all[index], point) }
                last = point
            } else {
                last = nil
            }
            usleep(40_000)
        }
        return nil
    }

    static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    /// A real click on a drawn item, with the pointer put back afterwards.
    static func click(_ point: CGPoint, secondary: Bool) {
        let back = CGEvent(source: nil)?.location
        let (down, up): (CGEventType, CGEventType) =
            secondary ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        let button: CGMouseButton = secondary ? .right : .left
        CGEvent(mouseEventSource: nil, mouseType: down, mouseCursorPosition: point, mouseButton: button)?
            .post(tap: .cghidEventTap)
        usleep(30_000)
        CGEvent(mouseEventSource: nil, mouseType: up, mouseCursorPosition: point, mouseButton: button)?
            .post(tap: .cghidEventTap)
        usleep(50_000)
        if let back { CGWarpMouseCursorPosition(back) }
    }
}
