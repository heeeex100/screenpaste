import AppKit
import Carbon.HIToolbox

@MainActor
final class DockCaptureDelay {
    enum Entry {
        case launch, reopen

        // Dock 的弹跳由系统进程绘制，应用完成启动时最后一次回落可能尚未结束。
        var delay: Duration {
            self == .launch ? .milliseconds(550) : .milliseconds(180)
        }
    }

    private(set) var pending: Task<Void, Never>?
    private var escapeMonitor: Any?

    func schedule(_ entry: Entry, capture: @escaping @MainActor () -> Void) {
        // 重复点击不能缩短首次启动的等待，也不应排队触发第二次截图。
        guard pending == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == kVK_Escape else { return event }
            self?.cancel()
            return nil
        }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: entry.delay) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.clear()
            capture()
        }
    }

    func cancel() {
        pending?.cancel()
        clear()
    }

    private func clear() {
        pending = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }
}
