import AppKit
import ScreenCaptureKit

private func emit(_ data: [String: Any]) {
    let encoded = try! JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
    print(String(decoding: encoded, as: UTF8.self))
    fflush(stdout)
}

private final class Frames: NSObject, SCStreamOutput {
    var samples = 0
    var hashes = Set<UInt64>()

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 0xCBF29CE484222325
        for row in strideRows(h) {
            for x in 0..<(w * 4) {
                hash = (hash ^ UInt64(bytes[row * stride + x])) &* 0x100000001B3
            }
        }
        samples += 1
        hashes.insert(hash)
    }

    private func strideRows(_ height: Int) -> StrideTo<Int> { stride(from: 0, to: height, by: 2) }
}

@main
struct WindowStrip {
    @MainActor static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let physical = CGDisplayBounds(CGMainDisplayID())
        if args == ["geometry"] {
            guard let main = NSScreen.screens.first else { exit(2) }
            let visible = main.visibleFrame
            emit(["display": [physical.minX, physical.minY, physical.width, physical.height],
                  "visible": [visible.minX, main.frame.maxY - visible.maxY, visible.width, visible.height],
                  "notchInset": main.safeAreaInsets.top, "scale": main.backingScaleFactor])
            return
        }
        if args.first == "drag", args.count == 5 {
            let values = args.dropFirst().compactMap(Double.init)
            guard values.count == 4, values.allSatisfy(\.isFinite), CGPreflightPostEventAccess(),
                  NSEvent.pressedMouseButtons == 0 else { exit(2) }
            let start = CGPoint(x: values[0], y: values[1]), end = CGPoint(x: values[2], y: values[3])
            guard physical.contains(start), let source = CGEventSource(stateID: .hidSystemState) else { exit(2) }
            func post(_ type: CGEventType, _ p: CGPoint) {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                if type == .leftMouseDown { event?.flags = .maskCommand }
                event?.post(tap: .cghidEventTap)
                usleep(40_000)
            }
            post(.mouseMoved, start)
            post(.leftMouseDown, start)
            for fraction in (1...12).map({ Double($0) / 12 }) {
                post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * fraction,
                                                y: start.y + (end.y - start.y) * fraction))
            }
            post(.leftMouseUp, end)
            return
        }
        if args.first == "shield", args.count == 5 {
            let values = args.dropFirst().compactMap(Double.init)
            guard values.count == 4, values.allSatisfy(\.isFinite) else { exit(2) }
            let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            guard physical.contains(rect), !rect.isEmpty, rect.height <= 8 || rect.width <= 8,
                  let main = NSScreen.screens.first else { exit(2) }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let panel = NSPanel(contentRect: CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY,
                                                    width: rect.width, height: rect.height),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.orderFrontRegardless()
            emit(["kind": "ready", "wid": panel.windowNumber, "level": panel.level.rawValue])
            try await Task.sleep(for: .seconds(9))
            withExtendedLifetime(panel) {}
            return
        }
        guard args.count == 2, args[0] == "capture", let wid = UInt32(args[1]),
              CGPreflightScreenCaptureAccess() else { exit(2) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == wid && $0.title == "Parachute Takeover B" })
        else { exit(3) }
        let config = SCStreamConfiguration()
        config.width = 320
        config.height = 240
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
        let frames = Frames()
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                              configuration: config, delegate: nil)
        try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: .main)
        try await stream.startCapture()
        emit(["kind": "ready", "wid": wid])
        try await Task.sleep(for: .seconds(3))
        try await stream.stopCapture()
        emit(["kind": "capture", "wid": wid, "complete": frames.samples, "distinctHashes": frames.hashes.count])
    }
}
