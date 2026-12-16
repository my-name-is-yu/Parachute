import AppKit
import CoreMedia
import ScreenCaptureKit

private func now() -> Double {
    Date().timeIntervalSince1970 * 1000
}

private func emit(_ value: String) {
    print(value)
    fflush(stdout)
}

private final class Receiver: NSObject, SCStreamOutput {
    let name: String
    let clockOffset: Double
    var last: UInt64?

    init(_ name: String) {
        self.name = name
        clockOffset = now() - CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1000
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 14695981039346656037
        for y in stride(from: 0, to: CVPixelBufferGetHeight(buffer), by: 2) {
            for x in stride(from: 0, to: CVPixelBufferGetWidth(buffer) * 4, by: 2) {
                hash = (hash ^ UInt64(bytes[y * rowBytes + x])) &* 1099511628211
            }
        }
        let time = clockOffset + sample.presentationTimeStamp.seconds * 1000
        emit("sample \(name) \(time) \(now()) \(last == hash ? 0 : 1)")
        last = hash
    }
}

@main private struct MinimizeCapture {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let chrome = UInt32(args[1]), let display = UInt32(args[2]),
              display != CGMainDisplayID(), CGPreflightScreenCaptureAccess(),
              let screen = NSScreen.screens.first(where: {
                  ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
              }) else { exit(2) }
        NSApplication.shared.setActivationPolicy(.accessory)
        let frame = NSRect(x: screen.frame.maxX - 320, y: screen.frame.minY + 40, width: 300, height: 200)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Parachute Native Capture Control"
        let label = NSTextField(labelWithString: "0")
        label.font = .monospacedDigitSystemFont(ofSize: 64, weight: .bold)
        label.frame = NSRect(x: 15, y: 45, width: 260, height: 100)
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        var n = 0
        let timer = Timer(timeInterval: 0.125, repeats: true) { _ in
            MainActor.assumeIsolated {
                n += 1
                label.stringValue = String(n)
                panel.backgroundColor = n.isMultiple(of: 2) ? .systemBlue : .systemYellow
                emit("tick native \(now()) \(n)")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let source = [(chrome, "chrome"), (UInt32(panel.windowNumber), "native")]
        var captures: [(SCStream, Receiver)] = []
        for (id, name) in source {
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
                  let row = rows.first(where: { ($0[kCGWindowNumber as String] as? UInt32) == id }),
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let actual = CGRect(dictionaryRepresentation: bounds),
                  !actual.isEmpty, CGDisplayBounds(display).contains(actual) else {
                emit("target unavailable on V: \(name) \(id)")
                exit(3)
            }
            let config = SCStreamConfiguration()
            config.width = 320
            config.height = 240
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
            config.showsCursor = false
            let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                                  configuration: config, delegate: nil)
            let receiver = Receiver(name)
            try stream.addStreamOutput(receiver, type: .screen,
                                       sampleHandlerQueue: DispatchQueue(label: "capture.\(name)"))
            try await stream.startCapture()
            captures.append((stream, receiver))
            emit("target \(name) \(id) \(actual)")
        }
        emit("ready \(now())")
        try await Task.sleep(for: .seconds(9))
        for (stream, _) in captures {
            try await stream.stopCapture()
        }
        emit("done \(now())")
        withExtendedLifetime(panel) {}
    }
}
