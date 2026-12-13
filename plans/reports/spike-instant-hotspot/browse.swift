// Read-only spike: lists Instant Hotspot devices via the private Sharing.framework. Never enables or joins.
// Run: swiftc browse.swift -o /tmp/hs-browse && /tmp/hs-browse
import Foundation
setvbuf(stdout, nil, _IONBF, 0)
guard dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY) != nil,
      let cls = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type else { print("API missing"); exit(2) }
let t0 = Date()
final class Delegate: NSObject {
    @objc(session:updatedFoundDevices:) func session(_ s: NSObject, updatedFoundDevices devices: NSArray) {
        print(String(format: "+%.2fs main=%d count=%d", Date().timeIntervalSince(t0), Thread.isMainThread ? 1 : 0, devices.count))
        for case let d as NSObject in devices {
            for k in ["deviceName", "model", "batteryLife", "signalStrength", "networkType", "group", "hasDuplicates"]
            where d.responds(to: NSSelectorFromString(k)) {
                let v = d.value(forKey: k)
                print("  \(k) = \(v ?? "nil") (\(v.map { String(describing: type(of: $0)) } ?? "-"))")
            }
            // Only the type of the identifier is printed, never its value.
            if d.responds(to: NSSelectorFromString("deviceIdentifier")), let v = d.value(forKey: "deviceIdentifier") {
                print("  deviceIdentifier: isString=\(v is String) empty=\((v as? String)?.isEmpty ?? true)")
            } else { print("  deviceIdentifier missing") }
            // Identifier value left out on purpose; the description carries Apple's own network type label.
            let text = d.description
            if let r = text.range(of: "network type: [^,>]*", options: [.regularExpression, .caseInsensitive]) { print("  description:", text[r]) }
            else { print("  description has no network type label") }
        }
    }
}
let delegate = Delegate()
let session = cls.init()
session.perform(NSSelectorFromString("setDelegate:"), with: delegate)
session.perform(NSSelectorFromString("startBrowsing"))
RunLoop.main.run(until: Date().addingTimeInterval(12))
session.perform(NSSelectorFromString("stopBrowsing"))
session.perform(NSSelectorFromString("setDelegate:"), with: nil)
print("stopped")
