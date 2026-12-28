// 退出 Capin 后从仓库根目录运行 swift macos/Scripts/check-settings.swift。
// 只检查安装包自己的窗口编号和尺寸，不读取画面或窗口标题。
import AppKit

let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Capin.app")
guard let id = Bundle(url: url)?.bundleIdentifier, id == "com.yangchenjie.mac-screen-translator",
      NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
    print("请先确认已安装 ~/Applications/Capin.app 并退出 Capin。")
    exit(2)
}

func openSettings() async throws -> CGWindowID {
    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    try await Task.sleep(for: .seconds(2))
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let ids = (windows as? [[String: Any]] ?? []).compactMap { info -> CGWindowID? in
        guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
              info[kCGWindowLayer as String] as? Int == 0,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
              (bounds["Height"] ?? 0) > 100 else { return nil }
        return info[kCGWindowNumber as String] as? CGWindowID
    }
    guard ids.count == 1 else {
        print("预期一扇设置窗口，实际显示 \(ids.count) 扇。")
        exit(1)
    }
    return ids[0]
}

let first = try await openSettings()
guard try await openSettings() == first else {
    print("重新打开应用没有复用原窗口。")
    exit(1)
}
print("冷启动和重新打开均只显示同一扇窗口。")
