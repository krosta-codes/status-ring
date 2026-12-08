import CoreAudio
import Foundation

let LSTM: UInt32 = 0x6C73746D, LSMS: UInt32 = 0x6C736D73
func addr(_ s: UInt32) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
func read(_ id: AudioObjectID, _ s: UInt32) -> (OSStatus, UInt32) {
    var a = addr(s); var v: UInt32 = 0; var sz: UInt32 = 4
    let r = AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v); return (r, v)
}
func uidOf(_ id: AudioObjectID) -> String {
    var a = addr(kAudioDevicePropertyDeviceUID); var v: Unmanaged<CFString>? = nil; var sz = UInt32(8)
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v); return v?.takeRetainedValue() as String? ?? ""
}
func devices() -> [AudioObjectID] {
    var a = addr(kAudioHardwarePropertyDevices); var s: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s)
    var ids = [AudioObjectID](repeating: 0, count: Int(s)/4)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s, &ids); return ids
}
func transport(_ id: AudioObjectID) -> UInt32 { read(id, kAudioDevicePropertyTransportType).1 }
let t0 = Date()
func log(_ m: String) { print(String(format: "[%5.2fs] ", Date().timeIntervalSince(t0)) + m); fflush(stdout) }

let mode = CommandLine.arguments.dropFirst().first ?? "read"
guard let dev = devices().first(where: { uidOf($0).hasSuffix(":output") && transport($0) == kAudioDeviceTransportTypeBluetooth }) else { log("no BT output device"); exit(2) }
log("device \(dev) uid \(uidOf(dev))")
var a = addr(LSTM)
var settable: DarwinBoolean = false
log("lstm hasProperty \(AudioObjectHasProperty(dev, &a)) settableStatus \(AudioObjectIsPropertySettable(dev, &a, &settable)) settable \(settable.boolValue)")
let (rs, mask) = read(dev, LSMS); log("lsms status \(rs) mask 0x\(String(mask, radix: 16)) (bit0 ANC \(mask&1 != 0), bit1 Transp \(mask&2 != 0), bit2 Adaptive \(mask&4 != 0))")
let (rl, orig) = read(dev, LSTM); log("lstm status \(rl) value \(orig) (1 Off,2 ANC,3 Transp,4 Adaptive)")
if mode == "read" { exit(0) }

let q = DispatchQueue(label: "lstm")
let blk: AudioObjectPropertyListenerBlock = { n, addrs in
    let (st, v) = read(dev, LSTM); log("LISTENER fired (\(n) addrs) lstm now \(v) status \(st)")
}
var la = addr(LSTM)
log("addListener \(AudioObjectAddPropertyListenerBlock(dev, &la, q, blk))")

func set(_ v: UInt32) {
    var a = addr(LSTM); var x = v
    let r = AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &x)
    log("SET \(v) status \(r)")
    for i in 1...6 { Thread.sleep(forTimeInterval: 0.5); let (_, c) = read(dev, LSTM); if i == 6 || c == v { log("readback after \(Double(i)*0.5)s: \(c)"); if c == v { break } } }
    Thread.sleep(forTimeInterval: 2)
    log("final readback \(read(dev, LSTM).1)")
}
for m: UInt32 in [3, 4] where m != orig && (m == 3 ? mask & 2 != 0 : mask & 4 != 0) { set(m) }
set(orig)
Thread.sleep(forTimeInterval: 1)
let (_, fin) = read(dev, LSTM)
log("RESTORED check: original \(orig) final \(fin) -> \(fin == orig ? "OK" : "MISMATCH")")
