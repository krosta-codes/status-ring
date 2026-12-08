import Foundation
import AVFoundation
func log(_ m: String) { print(m); fflush(stdout) }
alarm(8)
let cls = NSClassFromString("AVOutputContext") as! NSObject.Type
guard let ctx = cls.perform(NSSelectorFromString("sharedSystemAudioContext"))?.takeUnretainedValue() as? NSObject,
      let dev = ctx.perform(NSSelectorFromString("outputDevice"))?.takeUnretainedValue() as? NSObject else { log("no context/device (needs interpose)"); exit(2) }
typealias SetFn = @convention(c) (AnyObject, Selector, Bool, UnsafeMutablePointer<NSError?>?) -> Bool
let setter = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "objc_msgSend"), to: SetFn.self)
func get() -> Bool { (dev.value(forKey: "conversationDetectionEnabled") as? Bool) ?? false }
let orig = get(); log("orig \(orig)")
var err: NSError?
let ok = setter(dev, NSSelectorFromString("setConversationDetectionEnabled:error:"), !orig, &err)
log("set \(!orig) ok=\(ok) err=\(String(describing: err))")
Thread.sleep(forTimeInterval: 1.5); log("readback \(get())")
var err2: NSError?
let ok2 = setter(dev, NSSelectorFromString("setConversationDetectionEnabled:error:"), orig, &err2)
log("restore ok=\(ok2) err=\(String(describing: err2))")
Thread.sleep(forTimeInterval: 1.5); log("final \(get()) (orig \(orig)) -> \(get() == orig ? "OK" : "MISMATCH")")
