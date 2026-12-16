import AppKit
import AVFoundation
import ScreenCaptureKit

private func emit(_ row: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private final class IsolationWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class Receiver: NSObject, SCStreamOutput, SCStreamDelegate {
    let layer = AVSampleBufferDisplayLayer()
    var frames = 0

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, sample.imageBuffer != nil,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]],
              attachments.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              layer.sampleBufferRenderer.isReadyForMoreMediaData else { return }
        layer.sampleBufferRenderer.enqueue(sample)
        frames += 1
        emit(["kind": "frame", "n": frames, "t": clock_gettime_nsec_np(CLOCK_UPTIME_RAW)])
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        emit(["kind": "capture-error", "reason": String(describing: error)])
    }
}

@main
struct IsolationPanel {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "geometry", let did = UInt32(args[2]) {
            guard CGDisplayIsActive(did) != 0, CGDisplayIsInMirrorSet(did) == 0 else { exit(5) }
            let bounds = CGDisplayBounds(did)
            emit(["did": did, "x": bounds.minX, "y": bounds.minY,
                  "width": bounds.width, "height": bounds.height])
            return
        }
        if args.count == 5, args[1] == "arrange", let did = UInt32(args[2]),
           let x = Int32(args[3]), let y = Int32(args[4]) {
            guard CGDisplayIsActive(did) != 0, CGDisplayIsMain(did) == 0,
                  CGDisplayIsInMirrorSet(did) == 0, CGDisplayVendorNumber(did) == 0x5052 else { exit(5) }
            var transaction: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { exit(6) }
            guard CGConfigureDisplayOrigin(transaction, did, x, y) == .success else {
                CGCancelDisplayConfiguration(transaction)
                exit(7)
            }
            guard CGCompleteDisplayConfiguration(transaction, .forSession) == .success else { exit(8) }
            let bounds = CGDisplayBounds(did)
            emit(["did": did, "x": bounds.minX, "y": bounds.minY,
                  "width": bounds.width, "height": bounds.height])
            return
        }
        guard args.count == 3, let wid = UInt32(args[1]), let did = UInt32(args[2]),
              CGPreflightScreenCaptureAccess() else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first(where: {
            $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == did
        }), let primary = NSScreen.screens.first, did != CGMainDisplayID() else { exit(3) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let target = content.windows.first(where: { $0.windowID == wid }),
              !target.frame.intersects(CGDisplayBounds(CGMainDisplayID())),
              !target.frame.intersects(CGDisplayBounds(did)) else { exit(4) }

        let panel = IsolationWindow(contentRect: CGRect(x: screen.frame.minX + 70, y: screen.frame.minY + 60,
                                                        width: min(target.frame.width, 900),
                                                        height: min(target.frame.height, 600)),
                                    styleMask: [.titled, .nonactivatingPanel], backing: .buffered,
                                    defer: false, screen: screen)
        panel.title = "Parachute Isolation Proxy"
        let receiver = Receiver()
        let view = NSView(frame: panel.contentView!.bounds)
        view.wantsLayer = true
        receiver.layer.frame = view.bounds
        view.layer?.addSublayer(receiver.layer)
        panel.contentView = view
        panel.orderFrontRegardless()

        let config = SCStreamConfiguration()
        config.width = Int(view.bounds.width)
        config.height = Int(view.bounds.height)
        config.showsCursor = false
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target),
                              configuration: config, delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: .main)
        try await stream.startCapture()
        emit(["kind": "ready", "source": wid, "proxy": panel.windowNumber, "display": did,
              "frame": [panel.frame.minX, primary.frame.maxY - panel.frame.maxY,
                        panel.frame.width, panel.frame.height], "key": panel.isKeyWindow])
        while !Task.isCancelled { try await Task.sleep(for: .seconds(1)) }
        withExtendedLifetime((panel, receiver, stream)) {}
    }
}
