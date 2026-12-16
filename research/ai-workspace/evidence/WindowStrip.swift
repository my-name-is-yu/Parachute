import AppKit
import ImageIO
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

private final class MarkerFrames: NSObject, SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var count = 0
        var firstX = CVPixelBufferGetWidth(buffer)
        var lastX = -1
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            for x in 0..<CVPixelBufferGetWidth(buffer) {
                let px = bytes + y*stride + x*4
                if px[0] > 235 && px[1] < 24 && px[2] > 235 {
                    count += 1
                    firstX = min(firstX, x)
                    lastX = max(lastX, x)
                }
            }
        }
        let pts = sample.presentationTimeStamp
        let nanos = CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default).value
        emit(["kind": "physical-marker", "timestampNs": nanos, "observedNs": clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
              "pixels": count, "firstX": firstX, "lastX": lastX])
    }
}

private func rgbImage(_ path: String) -> (width: Int, height: Int, bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                              bytesPerRow: image.width * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let bytes = ctx.data else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (image.width, image.height,
            Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self),
                                      count: image.width * image.height * 4)))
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
        if args.first == "diff", args.count == 3 {
            guard let a = rgbImage(args[1]), let b = rgbImage(args[2]),
                  a.width == b.width, a.height == b.height else { exit(3) }
            var changed = 0, sum = 0, peak = 0
            for i in stride(from: 0, to: a.bytes.count, by: 4) {
                let differences = (i..<i+3).map { abs(Int(a.bytes[$0]) - Int(b.bytes[$0])) }
                let error = differences.max()!
                changed += error > 0 ? 1 : 0
                sum += differences.reduce(0, +)
                peak = max(peak, error)
            }
            let pixels = a.width * a.height
            emit(["pixels": pixels, "changed": changed, "peakChannelError": peak,
                  "meanChannelError": Double(sum) / Double(pixels * 3)])
            return
        }
        if args == ["physical-marker"], CGPreflightScreenCaptureAccess() {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { exit(3) }
            let config = SCStreamConfiguration()
            config.width = screen.width
            config.height = screen.height
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
            config.showsCursor = false
            let output = MarkerFrames()
            let stream = SCStream(filter: SCContentFilter(display: screen, excludingWindows: []),
                                  configuration: config, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .main)
            try await stream.startCapture()
            emit(["kind": "ready", "width": config.width, "height": config.height])
            try await Task.sleep(for: .seconds(5))
            try await stream.stopCapture()
            withExtendedLifetime(output) {}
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
        if (args.first == "shield" && args.count == 5) || (args.first == "shield-excluding" && args.count == 6) {
            let ownsBackdrop = args.first == "shield-excluding"
            let values = args.suffix(4).compactMap(Double.init)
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
            if ownsBackdrop {
                guard #available(macOS 14, *), CGPreflightScreenCaptureAccess(),
                      let wid = UInt32(args[1]), main.backingScaleFactor == 1 else { exit(2) }
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = shareable.displays.first(where: { $0.displayID == CGMainDisplayID() }),
                      let excluded = shareable.windows.first(where: { $0.windowID == wid && $0.title == "Parachute Takeover B" })
                else { exit(3) }
                let filter = SCContentFilter(display: display, excludingWindows: [excluded])
                let config = SCStreamConfiguration()
                config.sourceRect = rect.offsetBy(dx: -physical.minX, dy: -physical.minY)
                config.width = Int(rect.width)
                config.height = Int(rect.height)
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let view = NSImageView(frame: NSRect(origin: .zero, size: rect.size))
                view.imageScaling = .scaleAxesIndependently
                view.image = NSImage(cgImage: image, size: rect.size)
                panel.contentView = view
            }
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
