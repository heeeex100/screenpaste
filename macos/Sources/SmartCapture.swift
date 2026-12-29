import AppKit
import ApplicationServices

/// Freeze the z-order before the overlay appears. Quartz uses a top-left global origin.
struct SmartCapture {
    struct Window: Equatable {
        let frame: CGRect
        let pid: pid_t
    }
    let screen: CGRect
    let desktopTop: CGFloat
    let windows: [Window]

    @MainActor static func snapshot(on screen: NSScreen) -> SmartCapture {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows = info.compactMap { item -> Window? in
            guard let pid = item[kCGWindowOwnerPID as String] as? Int32, pid != ProcessInfo.processInfo.processIdentifier,
                  item[kCGWindowLayer as String] as? Int == 0,
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Window(frame: frame, pid: pid)
        }
        return SmartCapture(screen: screen.frame, desktopTop: NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY, windows: windows)
    }

    func local(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - screen.minX, y: desktopTop - frame.maxY - screen.minY,
               width: frame.width, height: frame.height).intersection(CGRect(origin: .zero, size: screen.size))
    }

    func front(at point: CGPoint) -> Window? {
        windows.first { local($0.frame).contains(point) }
    }

    // Only use an existing accessibility grant. No permission prompt or UI text access.
    func controls(at point: CGPoint, in window: Window) async -> [CGRect] {
        guard !Task.isCancelled, window.pid > 0, AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var current: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x + screen.minX),
            Float(desktopTop - point.y - screen.minY), &current) == .success else { return [] }
        var frames: [CGRect] = []
        for _ in 0..<10 {
            guard !Task.isCancelled, let element = current else { break }
            AXUIElementSetMessagingTimeout(element, 0.08)
            var position: CFTypeRef?, size: CFTypeRef?, parent: CFTypeRef?
            var origin = CGPoint.zero, extent = CGSize.zero
            if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
               AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
               let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
               AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) {
                let frame = local(CGRect(origin: origin, size: extent)).intersection(local(window.frame))
                if frame.width > 8, frame.height > 8, frame.contains(point), frame != local(window.frame),
                   frames.last.map({ frame.contains($0) && frame != $0 }) ?? true { frames.append(frame) }
            }
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = (parent as! AXUIElement)
        }
        return frames
    }
}

/// Remember only local coordinates. Two displays may share a resolution or swap positions.
struct PinCaptureHistory {
    struct Display: Equatable {
        let id: CGDirectDisplayID
        let size: CGSize
        let scale: CGFloat

        @MainActor static func current(_ screen: NSScreen) -> Self? {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return Self(id: id.uint32Value, size: screen.frame.size, scale: screen.backingScaleFactor)
        }
    }

    private var entries: [CGDirectDisplayID: (display: Display, rect: CGRect)] = [:]

    func previous(on display: Display) -> CGRect? {
        guard let entry = entries[display.id], entry.display == display else { return nil }
        return entry.rect
    }

    mutating func remember(_ rect: CGRect, on display: Display) {
        guard rect.width > 8, rect.height > 8, CGRect(origin: .zero, size: display.size).contains(rect) else { return }
        entries[display.id] = (display, rect)
    }
}
