import AppKit
import CryptoKit
import ScreenCaptureKit

@main
@MainActor
struct DisplayProbe {
    static func main() async {
        _ = NSApplication.shared
        _ = NSScreen.screens
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 3, let pid = Int32(args[1]), let wid = UInt32(args[2]), labProcess(pid) else { exit(2) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        func axWindow() -> AXUIElement {
            guard let target = (ax(app, "AXWindows") as? [AXUIElement])?.first(where: {
                ax($0, "AXTitle") as? String == "B"
            }) else { emit("refused", ["reason": "B AX window missing"]); exit(3) }
            return target
        }
        switch args[0] {
        case "move":
            guard args.count == 5, var origin = point(args[3...4]),
                  let value = AXValueCreate(.cgPoint, &origin) else { exit(2) }
            emit("move", ["status": AXUIElementSetAttributeValue(axWindow(), "AXPosition" as CFString, value).rawValue])
        case "minimize", "restore":
            let value = NSNumber(value: args[0] == "minimize")
            emit(args[0], ["status": AXUIElementSetAttributeValue(axWindow(), "AXMinimized" as CFString, value).rawValue])
        case "capture":
            guard args.count == 5, let clock = point(args[3...4]), CGPreflightScreenCaptureAccess() else { exit(3) }
            for i in 0..<3 {
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                    guard let target = content.windows.first(where: {
                        $0.windowID == wid && $0.owningApplication?.processID == pid
                    }) else {
                        emit("capture-missing", ["i": i, "wid": wid]); continue
                    }
                    let f = target.frame
                    let config = SCStreamConfiguration()
                    config.width = Int(f.width)
                    config.height = Int(f.height)
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: target)
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let area = CGRect(x: clock.x - f.minX - 105, y: clock.y - f.minY - 9, width: 150, height: 18)
                    let bytes = image.cropping(to: area).flatMap { cropped -> Data? in
                        guard let bitmap = CGContext(data: nil, width: cropped.width, height: cropped.height,
                                                     bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpaceCreateDeviceRGB(),
                                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                        bitmap.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
                        return bitmap.data.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.height) }
                    }
                    let hash = bytes.map { SHA256.hash(data: $0).description }
                    emit("capture", [
                        "i": i, "wid": wid, "x": f.minX, "y": f.minY, "w": f.width, "h": f.height,
                        "imageW": image.width, "imageH": image.height, "onScreen": target.isOnScreen,
                        "active": target.isActive, "front": front(), "clockHash": hash ?? "missing",
                        "observerZ": topAmong([Int(wid)]),
                    ])
                } catch {
                    emit("capture-error", ["i": i, "error": String(describing: error)])
                }
                try? await Task.sleep(for: .milliseconds(260))
            }
        default: exit(2)
        }
    }
}
