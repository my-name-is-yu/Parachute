import AppKit
import ApplicationServices
import ScreenCaptureKit

private func emit(_ data: [String: Any]) throws {
    let bytes = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
}

private final class FrameSamples: NSObject, SCStreamOutput {
    let points: [CGPoint]
    var samples = 0
    var hashes: [Set<UInt64>]

    init(_ points: [CGPoint]) {
        self.points = points
        hashes = points.isEmpty ? [Set()] : points.map { _ in Set() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let pitch = CVPixelBufferGetBytesPerRow(buffer)
        samples += 1
        for (index, point) in (points.isEmpty ? [CGPoint.zero] : points).enumerated() {
            let x = Int(point.x * CGFloat(width)), y = Int(point.y * CGFloat(height))
            guard x >= 0, x < width, y >= 0, y < height else { continue }
            var hash: UInt64 = 0xcbf29ce484222325
            for row in (points.isEmpty ? Swift.stride(from: 0, to: height, by: 4)
                        : Swift.stride(from: y, to: min(y + 16, height), by: 1)) {
                for column in (points.isEmpty ? Swift.stride(from: 0, to: width, by: 4)
                               : Swift.stride(from: x, to: x + 1, by: 1)) {
                    for channel in 0..<3 {
                        hash = (hash ^ UInt64(bytes[row * pitch + column * 4 + channel])) &* 0x100000001b3
                    }
                }
            }
            hashes[index].insert(hash)
        }
    }
}

private struct WindowGeometry {
    let id: UInt32
    let frame: CGRect
    let owner: pid_t
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
    return result
}

private func axFrame(_ window: WindowGeometry) -> CGRect? {
    typealias GetID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
    guard let raw = dlsym(dlopen(nil, RTLD_LAZY), "_AXUIElementGetWindow") else { return nil }
    let getID = unsafeBitCast(raw, to: GetID.self)
    let app = AXUIElementCreateApplication(window.owner)
    AXUIElementSetMessagingTimeout(app, 0.25)
    guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
          let element = windows.first(where: {
              var id: UInt32 = 0
              return getID($0, &id) == 0 && id == window.id
          }),
          let position = attribute(element, kAXPositionAttribute),
          let size = attribute(element, kAXSizeAttribute),
          CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
          AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
    return CGRect(origin: origin, size: dimensions)
}

private func numbers(_ rect: CGRect) -> [CGFloat] {
    [rect.minX, rect.minY, rect.width, rect.height]
}

@main private struct OverlapCapture {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments.dropFirst()
        guard (3...4).contains(args.count), let did = UInt32(args.first!),
              CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(),
              CGDisplayIsMain(did) == 0, let mode = CGDisplayCopyDisplayMode(did) else { exit(2) }
        let ids = Set(args.dropFirst().compactMap(UInt32.init))
        guard ids.count == args.count - 1 else { exit(2) }
        _ = NSApplication.shared
        let display = CGDisplayBounds(did)
        let physical = CGDisplayBounds(CGMainDisplayID())
        let scale = CGFloat(mode.pixelWidth) / display.width
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                       as? [[String: Any]] ?? []).compactMap { row -> WindowGeometry? in
            guard let id = row[kCGWindowNumber as String] as? UInt32, ids.contains(id),
                  let box = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: box),
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t else { return nil }
            return WindowGeometry(id: id, frame: rect, owner: pid)
        }
        guard windows.count == ids.count, scale.isFinite, scale >= 1 else { exit(3) }
        var points: [CGPoint] = []
        var pointIDs: [UInt32] = []
        var geometry: [[String: Any]] = []
        for (i, window) in windows.enumerated() {
            let rect = window.frame
            let ax = axFrame(window)
            let boundary = windows.prefix(i).filter { $0.frame.minY <= rect.midY && $0.frame.maxY > rect.midY }
            let edges = ([rect.minX] + boundary.map { $0.frame.maxX }).sorted()
            let x = edges.map { $0 + 0.5 / scale }.first { candidate in
                candidate >= rect.minX && candidate < rect.maxX &&
                !boundary.contains { $0.frame.minX <= candidate && $0.frame.maxX > candidate }
            }
            if let x, display.contains(rect) {
                points.append(CGPoint(x: (x - display.minX) / display.width, y: (rect.midY - display.minY) / display.height))
                pointIDs.append(window.id)
            }
            geometry.append(["wid": window.id, "cg": numbers(rect),
                             "ax": ax.map(numbers) as Any? ?? NSNull(),
                             "insideV": display.contains(rect), "intersectsPhysical": rect.intersects(physical),
                             "sampleX": x.map { $0 as Any } ?? NSNull()])
        }
        let appKitScale = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == did
        }?.backingScaleFactor
        try emit(["kind": "geometry", "display": numbers(display), "scale": scale,
                  "appKitScale": appKitScale as Any? ?? NSNull(), "frontToBack": geometry,
                  "foregroundPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0])
        guard geometry.allSatisfy({ $0["insideV"] as? Bool == true && $0["intersectsPhysical"] as? Bool == false }),
              !points.isEmpty else { exit(4) }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let screen = content.displays.first(where: { $0.displayID == did }),
              ids.allSatisfy({ id in content.windows.contains { $0.windowID == id } }) else { exit(5) }
        var streams: [(UInt32?, SCStream, FrameSamples)] = []
        func start(_ id: UInt32?, _ filter: SCContentFilter, _ output: FrameSamples) async throws {
            let config = SCStreamConfiguration()
            config.width = id == nil ? mode.pixelWidth : 320
            config.height = id == nil ? mode.pixelHeight : 240
            config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = false
            let stream = SCStream(filter: filter, configuration: config, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .main)
            try await stream.startCapture()
            streams.append((id, stream, output))
        }
        for window in content.windows where ids.contains(window.windowID) {
            try await start(window.windowID, SCContentFilter(desktopIndependentWindow: window), FrameSamples([]))
            try await Task.sleep(for: .milliseconds(350))
        }
        try await start(nil, SCContentFilter(display: screen, excludingWindows: []), FrameSamples(points))
        for (_, _, output) in streams {
            output.samples = 0
            output.hashes = output.hashes.map { _ in Set() }
        }
        try await Task.sleep(for: .seconds(3))
        for (id, stream, output) in streams {
            let hashes = output.hashes.map(\.count)
            if let id {
                try emit(["kind": "window", "wid": id, "complete": output.samples, "distinct": hashes[0]])
            } else {
                try emit(["kind": "display", "complete": output.samples,
                          "distinctByWindow": Dictionary(uniqueKeysWithValues: zip(pointIDs.map(String.init), hashes))])
            }
            try await stream.stopCapture()
        }
    }
}
