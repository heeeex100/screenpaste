import AppKit
import CoreGraphics
import ScreenCaptureKit

/// 把遮罩上的选区裁成一张图。选区是屏幕本地左下角坐标，和 `ScreenshotGeometry` 一致。
enum ScreenCapture {
    static func crop(displayImage: CGImage, selection: CGRect, screenSize: CGSize) -> CGImage? {
        guard let crop = ScreenshotGeometry.cropRect(
            selection: selection,
            screenSize: screenSize,
            imageSize: CGSize(width: displayImage.width, height: displayImage.height)
        ) else { return nil }
        return displayImage.cropping(to: crop)
    }

    // 排除本进程的工作台、贴图和译文窗，避免隐藏窗口后靠固定延时猜测合成时机。
    @MainActor
    static func freeze(_ screen: NSScreen, selection: CGRect? = nil) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
            throw TranslationError.message("显示器已断开，请重新框选。")
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int(screen.frame.width * screen.backingScaleFactor)
        config.height = Int(screen.frame.height * screen.backingScaleFactor)
        if let selection {
            let scale = screen.backingScaleFactor
            guard let rect = ScreenshotGeometry.cropRect(selection: selection, screenSize: screen.frame.size,
                imageSize: CGSize(width: config.width, height: config.height)) else { throw PinContentError.copyFailed }
            config.sourceRect = rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            config.width = Int(rect.width)
            config.height = Int(rect.height)
        }
        try Task.checkCancellation()
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
