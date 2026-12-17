import AppKit
import CoreGraphics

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

    static func capture(selection: CGRect, screen: NSScreen) -> CGImage? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let image = CGDisplayCreateImage(CGDirectDisplayID(number.uint32Value)) else {
            AppLogger.shared.error("截图失败：无法创建显示器图像，屏幕录制权限或显示器 ID 无效")
            return nil
        }
        guard let result = crop(displayImage: image, selection: selection, screenSize: screen.frame.size) else {
            AppLogger.shared.error("截图失败：选区裁剪为空，screen=\(screen.frame), selection=\(selection)")
            return nil
        }
        AppLogger.shared.info("截图完成：像素尺寸 \(result.width)x\(result.height)")
        return result
    }
}
