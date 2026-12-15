import AppKit
import SwiftUI

@MainActor
final class IMEFixture: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        for (title, x) in [("B", 760.0), ("A", 80.0)] {
            let window = NSWindow(contentRect: NSRect(x: x, y: 440, width: 460, height: 280),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Parachute IME " + title
            window.contentView = NSHostingView(rootView: IMEView(role: title))
            window.orderFrontRegardless()
            windows.append(window)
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

    private func sample() {
        let editor = windows.last?.firstResponder as? NSTextView
        let marked = editor?.markedRange()
        emit("editor", ["marked": editor?.hasMarkedText() ?? false, "markedLength": marked?.length ?? 0,
                        "key": NSApp.keyWindow?.windowNumber ?? -1, "text": editor?.string ?? ""])
    }
}

private struct IMEView: View {
    let role: String
    @State private var text = ""
    @State private var color = Color.red
    var body: some View {
        VStack {
            TextField("Fixture edit", text: $text)
                .onChange(of: text) { _, value in emit("swiftui-edit", ["role": role, "value": value]) }
            Button("Fixture action") {
                color = color == .red ? .blue : .red
                emit("swiftui-action", ["role": role])
            }
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in emit("swiftui-canvas", ["role": role]) })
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
