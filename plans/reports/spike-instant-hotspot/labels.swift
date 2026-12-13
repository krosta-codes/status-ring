// Read-only spike: Apple's own network type labels (SFHotspotNetworkTypeString, exported by Sharing.framework).
import Foundation
let h = dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY)
guard let p = dlsym(h, "SFHotspotNetworkTypeString") else { print("symbol missing"); exit(2) }
typealias F = @convention(c) (UInt8) -> Unmanaged<NSString>?
let f = unsafeBitCast(p, to: F.self)
for i in UInt8(0)...12 { print(i, "=", f(i)?.takeUnretainedValue() ?? "nil") }
