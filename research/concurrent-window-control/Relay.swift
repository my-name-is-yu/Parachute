import AppKit

@MainActor
final class RelayControls: NSObject {
    let panel = NSPanel(contentRect: NSRect(x: 840, y: 500, width: 310, height: 170),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    let targetPID: pid_t
    let targetWindow: Int
    let status = NSTextField(labelWithString: "Only the test fixture is addressable.")

    init(pid: pid_t, wid: Int) {
        targetPID = pid
        targetWindow = wid
        super.init()
        panel.title = "B — test action relay"
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        let buttons: [(String, Selector)] = [
            ("Increment B once", #selector(click)),
            ("Scroll B to 25 percent", #selector(scroll)),
            ("Set B to known 140-character sample", #selector(text)),
        ]
        for (index, action) in buttons.enumerated() {
            let button = NSButton(title: action.0, target: self, action: action.1)
            button.frame = NSRect(x: 14, y: 122 - index * 32, width: 280, height: 28)
            panel.contentView?.addSubview(button)
        }
        status.frame = NSRect(x: 14, y: 12, width: 280, height: 24)
        panel.contentView?.addSubview(status)
        panel.orderFrontRegardless()
    }

    @objc private func click() { relay("click") }
    @objc private func scroll() { relay("scroll") }
    @objc private func text() { relay("text") }

    private func relay(_ operation: String) {
        let success = labWindow(targetPID, targetWindow) && axOperation(targetPID, operation)
        status.stringValue = success ? "Sent \(operation); verify B." : "Stopped; take over manually."
        emit("relay", ["op": operation, "sent": success])
    }
}

@main
@MainActor
struct Relay {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2, let pid = Int32(args[0]), let wid = Int(args[1]),
              labWindow(pid, wid), AXIsProcessTrusted(),
              (NSScreen.screens.first?.visibleFrame.width ?? 0) >= 1180 else { exit(3) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let relay = RelayControls(pid: pid, wid: wid)
        emit("ready", ["role": "Relay", "wid": relay.panel.windowNumber])
        let timeout = Timer(timeInterval: 90, repeats: false) { _ in exit(0) }
        RunLoop.main.add(timeout, forMode: .common)
        withExtendedLifetime(relay) { app.run() }
    }
}
