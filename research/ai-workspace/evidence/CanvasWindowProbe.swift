import AppKit
import Carbon
import CoreMedia
import ScreenCaptureKit

private func emit(_ row: [String: Any]) {
    var row = row
    row["ns"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let data = try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private final class FrameOutput: NSObject, SCStreamOutput {
    var previous: UInt64?

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                           as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var hash: UInt64 = 14695981039346656037
        for y in stride(from: 0, to: CVPixelBufferGetHeight(buffer), by: 3) {
            for x in stride(from: 0, to: CVPixelBufferGetWidth(buffer) * 4, by: 4) {
                hash = (hash ^ UInt64(bytes[y * rowBytes + x])) &* 1099511628211
            }
        }
        let changed = hash != previous
        previous = hash
        let cursor = CGEvent(source: nil)?.location
        emit(["kind": "frame", "changed": changed, "cursor": cursor.map { [$0.x, $0.y] } ?? []])
    }
}

@main private struct CanvasWindowProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3, let id = UInt32(args[2]), id != 0,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let row = rows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == id }),
              let pid = row[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { exit(2) }
        switch args[1] {
        case "capture":
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let window = content.windows.first(where: { $0.windowID == id }) else { exit(3) }
            let config = SCStreamConfiguration()
            config.width = 640
            config.height = 540
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.showsCursor = false
            let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                                  configuration: config, delegate: nil)
            let output = FrameOutput()
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "canvas"))
            try await stream.startCapture()
            try await Task.sleep(for: .seconds(20))
            try await stream.stopCapture()
        case "native":
            let variant = args.count == 5 ? args[4] : "baseline"
            guard (4...5).contains(args.count),
                  ["baseline", "move-only", "drag-only", "down-only", "click-only", "scroll-only",
                   "no-handler", "pid", "psn", "command-down"].contains(variant),
                  let inset = Double(args[3]), inset >= 0, inset <= 150,
                  let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
                  let postSymbol = dlsym(library, "SLEventPostToPid"),
                  let locateSymbol = dlsym(library, "CGEventSetWindowLocation"),
                  let stampSymbol = dlsym(library, "SLEventSetIntegerValueField"),
                  let source = CGEventSource(stateID: .privateState) else { exit(4) }
            typealias Post = @convention(c) (pid_t, CGEvent) -> Void
            typealias Locate = @convention(c) (CGEvent, Double, Double) -> Void
            typealias Stamp = @convention(c) (CGEvent, UInt32, Int64) -> Void
            let post = unsafeBitCast(postSymbol, to: Post.self)
            let locate = unsafeBitCast(locateSymbol, to: Locate.self)
            let stamp = unsafeBitCast(stampSymbol, to: Stamp.self)
            var psn = ProcessSerialNumber()
            if variant == "psn" {
                typealias ProcessLookup = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
                guard let lookup = dlsym(dlopen(nil, RTLD_LAZY), "GetProcessForPID"),
                      unsafeBitCast(lookup, to: ProcessLookup.self)(pid, &psn) == noErr else { exit(4) }
            }
            func pointer() -> [Double] {
                guard let point = CGEvent(source: nil)?.location else { return [] }
                return [point.x, point.y]
            }
            let start = pointer()
            var samples = [start]
            var path: [(CGEventType, Int, Int)] = (0..<5).map { (.mouseMoved, 32 + 12 * $0, 142) }
            path.append((.leftMouseDown, 36, 165))
            path += (1...18).map { (.leftMouseDragged, 36 + 7 * $0, 165 + 2 * $0) }
            path.append((.leftMouseUp, 162, 201))
            if variant == "move-only" { path = path.filter { $0.0 == .mouseMoved } }
            if variant == "drag-only" { path = path.filter { $0.0 == .leftMouseDragged } }
            if variant == "down-only" { path = path.filter { $0.0 == .leftMouseDown } }
            if variant == "click-only" { path = [(.leftMouseDown, 36, 165), (.leftMouseUp, 36, 165)] }
            if variant == "scroll-only" { path = [(.scrollWheel, 36, 165)] }
            for (type, x, y) in path {
                let local = CGPoint(x: Double(x), y: Double(y) + inset)
                let global = CGPoint(x: frame.minX + local.x, y: frame.minY + local.y)
                guard frame.contains(global) else { exit(5) }
                let built = type == .scrollWheel
                    ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -180, wheel2: 0, wheel3: 0)
                    : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: global, mouseButton: .left)
                guard let event = built else { exit(5) }
                if type == .scrollWheel { event.location = global }
                event.flags = variant == "command-down" && type == .leftMouseDown ? .maskCommand : []
                event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(id))
                if variant != "no-handler" {
                    event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(id))
                }
                for (field, value) in [(UInt32(0), type == .leftMouseDown ? Int64(2) : 3), (1, 1), (3, 0),
                                       (7, 3), (40, Int64(pid)), (51, Int64(id)), (91, Int64(id)), (92, Int64(id))] {
                    if variant == "no-handler" && field == 92 { continue }
                    stamp(event, field, value)
                }
                locate(event, local.x, local.y)
                emit(["kind": "native-send", "type": type.rawValue, "x": x, "y": y])
                switch variant {
                case "pid": event.postToPid(pid)
                case "psn": event.postToPSN(processSerialNumber: &psn)
                default: post(pid, event)
                }
                for _ in 0..<6 {
                    try await Task.sleep(for: .milliseconds(5))
                    samples.append(pointer())
                }
            }
            emit(["kind": "cursor", "start": start, "end": pointer(),
                  "changes": samples.filter { $0 != start }.count, "samples": samples.count])
        default: exit(2)
        }
    }
}
