// 退出 Capin 后从仓库根目录运行 swift macos/Scripts/check-settings.swift。
// 只检查安装包自己的窗口编号和尺寸，不读取画面或窗口标题。
import AppKit

let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Capin.app")
guard let id = Bundle(url: url)?.bundleIdentifier, id == "com.yangchenjie.mac-screen-translator",
      NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
    print("请先确认已安装 ~/Applications/Capin.app 并退出 Capin。")
    exit(2)
}

func openSettings() async throws -> (id: CGWindowID, visible: Bool) {
    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    try await Task.sleep(for: .seconds(2))
    let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
    let panels = (windows as? [[String: Any]] ?? []).compactMap { info -> (CGWindowID, Bool)? in
        guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
              info[kCGWindowLayer as String] as? Int == 0,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
              (bounds["Height"] ?? 0) > 100,
              let number = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
        return (number, info[kCGWindowIsOnscreen as String] as? Bool == true)
    }
    guard panels.count == 1 else {
        print("预期一扇设置窗口，实际创建 \(panels.count) 扇。")
        exit(1)
    }
    return panels[0]
}

let first = try await openSettings()
let reopened = try await openSettings()
guard reopened.id == first.id else {
    print("重新打开应用没有复用原窗口。")
    exit(1)
}
if CommandLine.arguments.contains("--identity-only") {
    print("冷启动和重新打开只创建同一扇窗口，未验证屏幕显示。")
} else if first.visible && reopened.visible {
    print("冷启动和重新打开均只显示同一扇窗口。")
} else {
    print("窗口编号一致，但系统未标记为可见。请检查是否锁屏或处于其他桌面。")
    exit(2)
}
