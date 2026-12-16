import AppKit
import CoreGraphics

private typealias Connection = @convention(c) () -> UInt32
private typealias Move = @convention(c) (UInt32, UInt32, UnsafePointer<CGPoint>) -> Int32

private func report(_ row: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: row)
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private final class ClockView: NSView {
    let channel: Int
    var tick = 0

    init(channel: Int) {
        self.channel = channel
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        var rgb = [CGFloat](repeating: 0.08, count: 3)
        rgb[channel] = CGFloat(90 + tick * (channel + 3) % 155) / 255
        NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1).setFill()
        bounds.fill()
        ("Clock \(channel): \(tick)" as NSString).draw(at: NSPoint(x: 16, y: 24),
            withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .regular)])
    }
}

@main private struct OwnedOverlap {
    @MainActor static func main() {
        let args = CommandLine.arguments.dropFirst().compactMap(UInt32.init)
        guard args.count == 1, let did = args.first, CGDisplayIsActive(did) != 0, CGDisplayIsMain(did) == 0,
              let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(sky, "CGSMainConnectionID"),
              let move = dlsym(sky, "SLSMoveWindow"),
              let space = CGDisplayCopyDisplayMode(did) else { exit(2) }
        let cid = unsafeBitCast(connection, to: Connection.self)()
        let moveWindow = unsafeBitCast(move, to: Move.self)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let v = CGDisplayBounds(did)
        let p = CGDisplayBounds(CGMainDisplayID())
        let scale = CGFloat(space.pixelWidth) / v.width
        let windows = (0..<3).map { i in
            let rect = CGRect(x: v.minX + 24 + CGFloat(i * 290), y: p.height - v.minY - 340,
                              width: 260, height: 280)
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.title = "Parachute Owned Clock \(i)"
            w.hasShadow = false
            w.contentView = ClockView(channel: i)
            w.orderFrontRegardless()
            return w
        }
        let ids = windows.map(\.windowNumber)
        let clock = Timer.scheduledTimer(withTimeInterval: 0.125, repeats: true) { _ in
            for w in windows {
                if let view = w.contentView as? ClockView {
                    view.tick += 1
                    view.needsDisplay = true
                }
            }
        }
        let oracle = Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { _ in
            let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
            let visible = list.compactMap { row -> [String: Any]? in
                guard let id = row[kCGWindowNumber as String] as? Int, ids.contains(id),
                      let raw = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: raw) else { return nil }
                return ["wid": id, "frame": [rect.minX, rect.minY, rect.width, rect.height],
                        "insideV": v.contains(rect), "physical": p.intersects(rect)]
            }
            if visible.count != ids.count || visible.contains(where: { $0["insideV"] as? Bool != true }) {
                report(["kind": "placement-exception", "windows": visible])
            }
        }
        report(["kind": "ready", "ids": ids, "scale": scale])
        let input = FileHandle.standardInput
        input.readabilityHandler = { handle in
            let bytes = handle.availableData
            let commands = String(decoding: bytes, as: UTF8.self).split(separator: "\n")
            DispatchQueue.main.async {
                if bytes.isEmpty || commands.contains("stop") {
                    input.readabilityHandler = nil
                    app.terminate(nil)
                    return
                }
                for command in commands {
                    guard let delta = Double(command), (0...1).contains(delta) else { continue }
                    for (i, id) in ids.enumerated() {
                        var point = CGPoint(x: v.minX + 24 + CGFloat(i) * delta, y: v.minY + 60)
                        let status = moveWindow(cid, UInt32(id), &point)
                        report(["kind": "move", "wid": id, "requested": [point.x, point.y], "status": status])
                    }
                }
            }
        }
        app.run()
        withExtendedLifetime((clock, oracle)) {}
    }
}
