import AppKit
import CoreServices

@main
struct PresentationProbe {
    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2, let pid = pid_t(args[1]),
              let app = NSRunningApplication(processIdentifier: pid),
              let bundleURL = app.bundleURL, !app.isActive else { exit(64) }
        var report: [String: Any] = [:]
        switch args[0] {
        case "make":
            guard args.count == 2, let bundle = app.bundleIdentifier,
                  bundle.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
                  Bundle(url: bundleURL)?.object(forInfoDictionaryKey: "OSAScriptingDefinition") != nil
            else { exit(64) }
            let target = NSAppleEventDescriptor(processIdentifier: pid)
            guard let address = target.aeDesc else { exit(64) }
            let permission = AEDeterminePermissionToAutomateTarget(address, 0x636F7265, 0x6372656C, false)
            report["permission"] = permission
            report["dispatched"] = false
            if permission == noErr {
                var error: NSDictionary?
                let script = NSAppleScript(source: "tell application id \"\(bundle)\" to make new window")
                report["dispatched"] = true
                let reply = script?.executeAndReturnError(&error)
                report["reply"] = reply?.descriptorType
                report["error"] = error?[NSAppleScript.errorNumber]
            }
        case "workspace":
            guard args.count == 3, let url = URL(string: args[2]),
                  url.isFileURL || (url.scheme == "http" && url.host == "127.0.0.1") else { exit(64) }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            report["dispatched"] = true
            do {
                report["receiverPID"] = try await NSWorkspace.shared.open([url], withApplicationAt: bundleURL,
                                                                         configuration: configuration).processIdentifier
            } catch {
                report["error"] = (error as NSError).code
            }
        default:
            exit(64)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: report) else { exit(65) }
        print(String(decoding: data, as: UTF8.self))
    }
}
