import AppKit
import CoreServices

enum Target: String {
    case chrome, safari, textedit, finder

    var bundleID: String {
        switch self {
        case .chrome: "com.google.Chrome"
        case .safari: "com.apple.Safari"
        case .textedit: "com.apple.TextEdit"
        case .finder: "com.apple.finder"
        }
    }

    var event: (UInt32, UInt32) {
        switch self {
        case .chrome: (0x43725375, 0x45784A61)
        case .safari: (0x73667269, 0x646F6A73)
        case .textedit, .finder: (0x636F7265, 0x67657464)
        }
    }

    func script(_ canary: String) -> String {
        let quoted = "\"" + canary.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let js = "\"document.querySelector('#count').click(); 'parachute-canary'\""
        let body: String
        switch self {
        case .chrome, .safari:
            let action = self == .chrome ? "execute (item 1 of matchingTabs) javascript \(js)"
                : "do JavaScript \(js) in (item 1 of matchingTabs)"
            body = """
            repeat with w in windows
                set matchingTabs to every tab of w whose URL is \(quoted)
                if (count of matchingTabs) is 1 then
                    return \(action)
                end if
            end repeat
            error "Exact fixture URL not found"
            """
        case .textedit:
            body = """
            set doc to document \(quoted)
            if not ((text of doc as text) starts with "Synthetic Apple Event canary") then error "Canary seed missing"
            set text of doc to "Synthetic Apple Event edit"
            return text of doc as text
            """
        case .finder:
            body = """
            set folderRef to folder ((POSIX file \(quoted)) as alias)
            set name of file "Synthetic.txt" of folderRef to "Renamed.txt"
            return name of file "Renamed.txt" of folderRef
            """
        }
        return "tell application id \"\(bundleID)\"\n\(body)\nend tell"
    }
}

@main
struct Entry {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4, let target = Target(rawValue: args[1]), let pid = pid_t(args[2]),
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == target.bundleID else {
            exit(64)
        }
        let canary = args[3]
        if target == .chrome || target == .safari {
            guard let url = URL(string: canary), url.scheme == "http", url.host == "127.0.0.1" else { exit(64) }
        } else {
            guard canary.contains("Parachute AE ") else { exit(64) }
        }
        let descriptor = NSAppleEventDescriptor(processIdentifier: pid)
        guard let address = descriptor.aeDesc else { exit(65) }
        let (eventClass, eventID) = target.event
        let permission = AEDeterminePermissionToAutomateTarget(address, eventClass, eventID, false)
        let needsSet = target == .finder || target == .textedit
        let writePermission = needsSet ? AEDeterminePermissionToAutomateTarget(address, 0x636F7265, 0x73657464, false) : noErr
        let script = NSAppleScript(source: target.script(canary))
        var errors: NSDictionary?
        let compiled = script?.compileAndReturnError(&errors) ?? false
        var result: [String: Any] = ["permission": permission, "compiled": compiled, "dispatched": false]
        if needsSet { result["writePermission"] = writePermission }
        if compiled && permission == noErr && writePermission == noErr, let script,
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == target.bundleID {
            result["dispatched"] = true
            let reply = script.executeAndReturnError(&errors)
            result["reply"] = reply.stringValue
        }
        if let errors {
            result["errorCode"] = errors[NSAppleScript.errorNumber]
            result["errorMessage"] = errors[NSAppleScript.errorMessage]
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }
}
