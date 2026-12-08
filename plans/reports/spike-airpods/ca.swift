import Foundation
import AVFoundation
import ObjectiveC

func log(_ m: String) { print(m); fflush(stdout) }
guard let ctxCls = NSClassFromString("AVOutputContext") as? NSObject.Type else { log("AVOutputContext class missing"); exit(2) }
log("AVOutputContext class present")
let sel = NSSelectorFromString("sharedSystemAudioContext")
log("responds sharedSystemAudioContext: \(ctxCls.responds(to: sel))")
let r = ctxCls.perform(sel)
let ctx = r?.takeUnretainedValue() as? NSObject
log("sharedSystemAudioContext -> \(ctx.map { "\($0)" } ?? "nil")")
for c in [ctx].compactMap({ $0 }) {
    let dev = c.perform(NSSelectorFromString("outputDevice"))?.takeUnretainedValue() as? NSObject
    log("outputDevice -> \(dev.map { "\($0)" } ?? "nil")")
    guard let dev else { continue }
    for s in ["supportsConversationDetection", "isConversationDetectionEnabled", "setConversationDetectionEnabled:error:", "currentBluetoothListeningMode"] {
        log("  responds \(s): \(dev.responds(to: NSSelectorFromString(s)))")
    }
    log("  supportsConversationDetection = \(dev.value(forKey: "supportsConversationDetection") as Any)")
    log("  conversationDetectionEnabled = \(dev.value(forKey: "conversationDetectionEnabled") as Any)")
}
