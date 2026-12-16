import AppKit
import SwiftUI

@MainActor
final class IMEFixture: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var timer: Timer?
    private var created: NSWindow?
    private var keyObserver: NSObjectProtocol?
    private var placementObservers: [NSObjectProtocol] = []
    private weak var markedEditor: NSTextView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        for (title, x) in [("B", 760.0), ("A", 80.0)] {
            let window = NSWindow(contentRect: NSRect(x: x, y: 440, width: 460, height: 280),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Parachute IME " + title
            window.contentView = NSHostingView(rootView: IMEView(role: title) { [weak self] in
                if title == "B", let index = CommandLine.arguments.firstIndex(of: "--new-window"),
                   CommandLine.arguments.indices.contains(index + 1) {
                    self?.create(CommandLine.arguments[index + 1])
                }
            })
            window.orderFrontRegardless()
            windows.append(window)
        }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                              object: windows[1], queue: nil) { _ in
            MainActor.assumeIsolated { self.sample(kind: "a-resigned-key") }
        }
        for (notice, kind) in [(NSWindow.didBecomeKeyNotification, "b-became-key"),
                               (NSWindow.didChangeScreenNotification, "b-changed-screen"),
                               (NSWindow.didChangeOcclusionStateNotification, "b-changed-occlusion")] {
            placementObservers.append(NotificationCenter.default.addObserver(forName: notice, object: windows[0], queue: nil) { _ in
                MainActor.assumeIsolated { self.sample(kind: kind) }
            })
        }
        if !CommandLine.arguments.contains("--background") {
            NSApp.activate(ignoringOtherApps: true)
            windows.last?.makeKeyAndOrderFront(nil)
        }
        emit("ready", ["a": windows[1].windowNumber, "b": windows[0].windowNumber])
        timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    private func sample(kind: String = "editor") {
        let responder = windows.last?.firstResponder as? NSTextView
        if responder?.hasMarkedText() == true { markedEditor = responder }
        let editor = markedEditor ?? responder
        let marked = editor?.markedRange()
        let pointer = CGEvent(source: nil)?.location ?? .zero
        emit(kind, ["marked": editor?.hasMarkedText() ?? false, "markedLength": marked?.length ?? 0,
                    "key": NSApp.keyWindow?.windowNumber ?? -1, "text": editor?.string ?? "",
                    "firstResponder": editor != nil && responder === editor,
                    "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1,
                    "pointer": [pointer.x, pointer.y]])
    }

    private func create(_ mode: String) {
        guard created == nil, let a = windows.last else { return }
        sample(kind: "before-create")
        if ["screen", "occlusion", "space-only", "sticky"].contains(mode) {
            let b = windows[0]
            if mode == "occlusion" {
                b.orderOut(nil)
            } else {
                guard let display = NSScreen.screens.first(where: { $0 != a.screen }) else { return }
                let id = (display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                let spaces = skyWindowSpaces(UInt32(b.windowNumber)) ?? []
                let frame = b.frame
                var called = false
                if mode == "space-only", let id,
                   let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                   let destination = skyDisplaySpaces()?.first(where: {
                       ($0["display"] as? String)?.caseInsensitiveCompare(CFUUIDCreateString(nil, uuid) as String) == .orderedSame
                   })?["current"] as? UInt64, !spaces.contains(destination) {
                    called = skyMoveToSpace(UInt32(b.windowNumber), destination)
                } else if mode != "space-only" {
                    if mode == "sticky" { b.collectionBehavior.insert(.canJoinAllSpaces) }
                    b.setFrameOrigin(NSPoint(x: display.frame.minX + 40, y: display.frame.minY + 60))
                }
                let spaceCall = called
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) {
                    emit("placement", ["beforeSpaces": spaces, "spaces": skyWindowSpaces(UInt32(b.windowNumber)) ?? [],
                                       "spaceCall": spaceCall, "frameUnchanged": b.frame == frame,
                                       "onVirtual": b.screen == display])
                }
            }
            sample(kind: "after-create")
            return
        }
        let bornVirtual = mode == "born-virtual"
        guard !bornVirtual || NSScreen.screens.contains(where: { $0 != a.screen }) else { return }
        let screen = bornVirtual ? NSScreen.screens.first(where: { $0 != a.screen }) : nil
        let rect = screen.map { _ in NSRect(x: 40, y: 60, width: 420, height: 250) }
            ?? NSRect(x: 620, y: 380, width: 420, height: 250)
        let window: NSWindow
        if mode == "panel" {
            window = NSPanel(contentRect: rect, styleMask: [.titled, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        } else {
            window = NSWindow(contentRect: rect, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false, screen: screen)
        }
        window.title = "Parachute IME Created"
        created = window
        switch mode {
        case "key": window.makeKeyAndOrderFront(nil)
        case "front", "panel", "born-virtual": window.orderFront(nil)
        case "back": window.orderBack(nil)
        case "below": window.order(.below, relativeTo: a.windowNumber)
        default: return
        }
        emit("created", ["mode": mode, "wid": window.windowNumber, "visible": window.isVisible,
                         "onVirtual": screen != nil && window.screen == screen, "key": NSApp.keyWindow?.windowNumber ?? -1])
        sample(kind: "after-create")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            emit("created-order", ["order": self.windowsOnScreen([a.windowNumber, window.windowNumber])])
        }
    }

    private func windowsOnScreen(_ ids: [Int]) -> [Int] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { $0[kCGWindowNumber as String] as? Int }.filter { ids.contains($0) }
    }
}

private struct IMEView: View {
    let role: String
    let action: () -> Void
    @State private var text = ""
    @State private var color = Color.red
    private var relayProbe: Bool { CommandLine.arguments.contains("--relay-probe") }
    var body: some View {
        VStack {
            TextField("Fixture edit", text: $text)
                .accessibilityIdentifier("parachute-relay-editor")
                .onChange(of: text) { _, value in emit("swiftui-edit", ["role": role, "value": value]) }
            Button("Fixture action") {
                color = color == .red ? .blue : .red
                emit("swiftui-action", ["role": role])
                action()
            }
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in emit("swiftui-canvas", ["role": role]) })
            if relayProbe && role == "B" {
                ScrollView {
                    VStack {
                        ForEach(0..<30) { row in Text("Synthetic row \(row)") }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { y in
                        emit("swiftui-scroll", ["role": role, "y": y])
                    }
                }
                .frame(height: 100)
            }
        }.padding()
    }
}

@main
struct FixtureMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = IMEFixture()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
