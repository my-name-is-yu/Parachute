import AppKit
import CoreGraphics

let probeMarker: Int64 = 0x50435200

final class ProbeApplication: NSApplication {
    static var activeProbe: Int?

    override func sendEvent(_ event: NSEvent) {
        if let arm = Self.activeProbe,
           [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown, .keyUp].contains(event.type) {
            emit("pid-receipt", ["arm": arm, "kind": event.type.rawValue, "wid": event.windowNumber,
                                 "globalHeld": NSEvent.pressedMouseButtons & 1 != 0,
                                 "tagged": event.cgEvent?.getIntegerValueField(.eventSourceUserData)
                                     == probeMarker + Int64(arm)])
        }
        super.sendEvent(event)
    }
}

@MainActor
extension Fixture {
    func scopedText() {
        guard let target, let probeEditor, !target.isKeyWindow, human?.isKeyWindow == true else { return }
        let before = probeEditor.string
        let cursor = CGEvent(source: nil)?.location
        probeEditor.insertText("雪😀", replacementRange: NSRange(location: 0, length: before.utf16.count))
        emit("scoped-text", ["before": before, "after": probeEditor.string, "wid": target.windowNumber,
                             "targetIsKey": target.isKeyWindow, "cursorChanged": CGEvent(source: nil)?.location != cursor])
    }

    func pidEvents(_ arm: Int) {
        let postPermission = CGPreflightPostEventAccess()
        emit("pid-begin", ["arm": arm, "postPermission": postPermission])
        guard postPermission else { emit("pid-refused", ["reason": "post access unavailable"]); return }
        guard let target, let counter, !target.isKeyWindow, human?.isKeyWindow == true else {
            emit("pid-refused", ["reason": "wrong fixture key state"])
            return
        }
        let initialCursor = CGEvent(source: nil)?.location
        let monitorID = CGMainDisplayID()
        let mainBottom = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == monitorID }?.frame.maxY
        let stateID: CGEventSourceStateID = arm == 1 ? .combinedSessionState : .privateState
        guard let mainBottom else { emit("pid-refused", ["reason": "main screen missing"]); return }
        emit("pid-source-start", ["arm": arm, "state": stateID.rawValue])
        guard let source = CGEventSource(stateID: stateID) else {
            emit("pid-refused", ["reason": "event source unavailable"])
            return
        }
        emit("pid-source-ready", ["arm": arm])
        ProbeApplication.activeProbe = arm
        if arm == 3 {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 17, keyDown: down) else { return }
                event.setIntegerValueField(.eventSourceUserData, value: probeMarker + Int64(arm))
                event.postToPid(getpid())
            }
        } else {
            for (type, x) in [(CGEventType.leftMouseDown, 45), (.leftMouseDragged, 82), (.leftMouseUp, 110)] {
                let nsPoint = target.convertPoint(toScreen: CGPoint(x: x, y: 31))
                let point = CGPoint(x: nsPoint.x, y: mainBottom - nsPoint.y)
                guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                          mouseCursorPosition: point, mouseButton: .left) else { return }
                event.setIntegerValueField(.eventSourceUserData, value: probeMarker + Int64(arm))
                event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(target.windowNumber))
                event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                                           value: Int64(target.windowNumber))
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.setDoubleValueField(.mouseEventPressure, value: type == .leftMouseUp ? 0 : 1)
                event.postToPid(getpid())
            }
        }
        emit("pid-sent", ["arm": arm, "target": target.windowNumber])
        emit("pid-post", ["arm": arm, "target": target.windowNumber,
                          "sessionHeld": CGEventSource.buttonState(.combinedSessionState, button: .left),
                          "count": counter.stringValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            emit("pid-readback", ["arm": arm, "targetIsKey": target.isKeyWindow,
                                  "targetText": self.probeEditor?.string ?? "",
                                  "cursorChanged": CGEvent(source: nil)?.location != initialCursor])
            ProbeApplication.activeProbe = nil
        }
    }
}
