import Carbon
import Foundation

guard CommandLine.arguments.count == 2 else { exit(64) }
let bundleID = "org.parachute.research.IMKCanary"
let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
guard Bundle(url: bundle)?.bundleIdentifier == bundleID else { exit(64) }
let selected = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
let registered = TISRegisterInputSource(bundle as CFURL)
let matching = TISCreateInputSourceList([kTISPropertyBundleID: bundleID] as CFDictionary, true)?
    .takeRetainedValue() as NSArray?
let all = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as NSArray?
let identifiers = (all as? [TISInputSource])?.filter { source in
    [kTISPropertyBundleID, kTISPropertyInputSourceID].contains { key in
        guard let value = TISGetInputSourceProperty(source, key) else { return false }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String == bundleID
    }
}
print("IMK registration status: \(registered); matching input sources: \(matching.map { String($0.count) } ?? "list unavailable")")
print("Unfiltered input sources: \(all.map { String($0.count) } ?? "list unavailable")")
print("Canaries in unfiltered list: \(identifiers.map { String($0.count) } ?? "list unavailable")")
if let selected, let after = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() {
    print("Selected keyboard source unchanged: \(CFEqual(selected, after))")
} else {
    print("Selected keyboard source could not be observed before and after registration")
}
