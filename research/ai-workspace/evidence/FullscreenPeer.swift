import AppKit

private func emit(_ kind: String, _ fields: [String: Any] = [:]) {
    let row = fields.merging(["kind": kind, "ns": clock_gettime_nsec_np(CLOCK_UPTIME_RAW)]) { first, _ in first }
    guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private func rect(_ frame: CGRect) -> [CGFloat] {
    [frame.minX, frame.minY, frame.width, frame.height]
}

private final class Peer: NSWindow {
    override func constrainFrameRect(_ requested: NSRect, to screen: NSScreen?) -> NSRect {
        let constrained = super.constrainFrameRect(requested, to: screen)
        emit("constraint", ["wid": windowNumber, "requested": rect(requested), "result": rect(constrained)])
        return constrained
    }

    override func setFrame(_ requested: NSRect, display: Bool, animate: Bool) {
        super.setFrame(requested, display: display, animate: animate)
        emit("set-frame", ["wid": windowNumber, "requested": rect(requested), "result": rect(frame)])
    }
}

@main struct FullscreenPeer {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let command = CommandLine.arguments[1]
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
        let content = NSWindow.contentRect(forFrameRect: CGRect(x: 830, y: 550, width: 640, height: 540),
                                           styleMask: style)
        let peer = Peer(contentRect: content, styleMask: style,
                        backing: .buffered, defer: false)
        peer.title = "Parachute AppKit Peer"
        peer.orderBack(nil)
        let fullscreen = NSWindow(contentRect: CGRect(x: 700, y: 750, width: 600, height: 340),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
        fullscreen.title = "Parachute AppKit Fullscreen"
        fullscreen.collectionBehavior = [.fullScreenPrimary]
        fullscreen.orderBack(nil)
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let action = try? String(contentsOfFile: command, encoding: .utf8),
                      !action.isEmpty else { return }
                try? FileManager.default.removeItem(atPath: command)
                emit("toggle", ["action": action])
                fullscreen.toggleFullScreen(nil)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        var observers: [NSObjectProtocol] = []
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: fullscreen, queue: .main) { _ in
                emit(name.rawValue)
            })
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: peer, queue: .main) { _ in
                MainActor.assumeIsolated {
                    emit(name.rawValue, ["wid": peer.windowNumber, "frame": rect(peer.frame)])
                }
            })
        }
        emit("ready", ["wid": peer.windowNumber, "fullscreenWID": fullscreen.windowNumber])
        app.run()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
