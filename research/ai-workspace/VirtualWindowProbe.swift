import AppKit
import CryptoKit
import ScreenCaptureKit

@main
struct VirtualWindowProbe {
    static func main() async throws {
        _ = NSApplication.shared
        let ids = Set(CommandLine.arguments.dropFirst().compactMap { UInt32($0) })
        guard !ids.isEmpty, CGPreflightScreenCaptureAccess() else { exit(2) }
        for sample in 0..<12 {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let windows = content.windows.filter { ids.contains($0.windowID) }
            let frames = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            for window in windows {
                let config = SCStreamConfiguration()
                config.width = Int(window.frame.width)
                config.height = Int(window.frame.height)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                do {
                    let image = try await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
                    let hash = image.dataProvider?.data.map { SHA256.hash(data: $0 as Data).description } ?? "missing"
                    let row = frames.first { $0[kCGWindowNumber as String] as? UInt32 == window.windowID }
                    guard let bounds = row?[kCGWindowBounds as String] as? [String: Any],
                          let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else {
                        print("sample=\(sample) id=\(window.windowID) missingFrame")
                        continue
                    }
                    let physical = !CGRectIsEmpty(frame.intersection(CGDisplayBounds(CGMainDisplayID())))
                    print("sample=\(sample) id=\(window.windowID) mainOverlap=\(physical) frame=\(frame) \(hash)")
                } catch {
                    print("sample=\(sample) id=\(window.windowID) captureError=\(error)")
                }
            }
            for id in ids.subtracting(windows.map(\.windowID)) {
                print("sample=\(sample) id=\(id) missing")
            }
            if sample < 11 { try await Task.sleep(for: .seconds(1)) }
        }
    }
}
