import AppKit
import CryptoKit
import ScreenCaptureKit

@main struct ActivationCapture {
    static func main() async throws {
        _ = NSApplication.shared
        guard let id = UInt32(CommandLine.arguments[1]) else { exit(2) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            print("not enumerated")
            return
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = 320
        config.height = 240
        config.showsCursor = false
        for _ in 0..<2 {
            do {
                let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                if let data = frame.dataProvider?.data {
                    print(SHA256.hash(data: data as Data))
                }
            } catch {
                print("capture error: \(error)")
            }
            try await Task.sleep(for: .milliseconds(350))
        }
    }
}
