import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2,
      let count = Int(CommandLine.arguments[1]), (1...50).contains(count) else {
    exit(2)
}
let source = CGEventSource(stateID: .hidSystemState)

func key(_ code: CGKeyCode) {
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    usleep(35_000)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
}

func mouse(_ type: CGEventType, _ x: CGFloat, _ y: CGFloat) {
    CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y),
            mouseButton: .left)?.post(tap: .cghidEventTap)
}

for i in 0..<count {
    mouse(.mouseMoved, CGFloat(330 + i * 6), 333)
    usleep(540_000)
    key(36)
    if i % 3 == 0 {
        for (x, y) in [(125.0, 243.0), (285.0, 285.0)] {
            mouse(.leftMouseDown, x, y)
            mouse(.leftMouseUp, x, y)
            usleep(80_000)
        }
    }
    key(40)
    usleep(160_000)
    key(0)
    usleep(250_000)
}
key(36)
