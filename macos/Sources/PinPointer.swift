import AppKit

/// Keep background cursor changes local to the hovered pin without activating Capin.
@MainActor
enum PinPointer {
    // AppKit only changes the process-local cursor when another app is active.
    // Optional WindowServer SPI. Do not link against a private framework at launch.
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFBoolean) -> Int32
    private static let backgroundAccess: ((Bool) -> Bool)? = {
        guard let process = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(process) }
        guard let get = dlsym(process, "CGSMainConnectionID"),
              let set = dlsym(process, "CGSSetConnectionProperty") else { return nil }
        let connection = unsafeBitCast(get, to: Connection.self)()
        guard connection > 0 else { return nil }
        let change = unsafeBitCast(set, to: SetProperty.self)
        return { enabled in
            change(connection, connection, "SetsCursorInBackground" as CFString,
                   enabled ? kCFBooleanTrue : kCFBooleanFalse) == 0
        }
    }()

    static func apply(_ cursor: NSCursor, in window: NSWindow) {
        guard !NSApp.isActive, window.isVisible, !window.ignoresMouseEvents,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber,
              let change = backgroundAccess, change(true) else {
            cursor.set()
            return
        }
        defer { _ = change(false) }
        cursor.set()
    }
}
