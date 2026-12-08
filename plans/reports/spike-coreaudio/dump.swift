import CoreAudio
import Foundation

func fcc(_ v: UInt32) -> String {
    let b = [UInt8((v>>24)&255),UInt8((v>>16)&255),UInt8((v>>8)&255),UInt8(v&255)]
    return String(bytes: b, encoding: .ascii) ?? String(v)
}
func u32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var v: UInt32 = 0; var s = UInt32(4)
    let r = AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v)
    return r == noErr ? String(v) : "err\(r)"
}
func str(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: Unmanaged<CFString>? = nil; var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let r = AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v)
    return r == noErr ? (v?.takeRetainedValue() as String? ?? "") : "err\(r)"
}
func streams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
    var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var s: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr else { return -1 }
    return Int(s) / 4
}
func cls(_ id: AudioObjectID) -> String {
    var a = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyClass, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: UInt32 = 0; var s = UInt32(4)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr else { return "?" }
    return fcc(v)
}
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var size: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
var ids = [AudioObjectID](repeating: 0, count: Int(size)/4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
print("ID|name|uid|transport|outStreams|inStreams|hidden|canBeDefaultOut|alive|class")
for id in ids {
    let t = u32(id, kAudioDevicePropertyTransportType)
    let tf = UInt32(t).map(fcc) ?? t
    print("\(id)|\(str(id,kAudioObjectPropertyName))|\(str(id,kAudioDevicePropertyDeviceUID))|\(tf)|\(streams(id,kAudioDevicePropertyScopeOutput))|\(streams(id,kAudioDevicePropertyScopeInput))|\(u32(id,kAudioDevicePropertyIsHidden))|\(u32(id,kAudioDevicePropertyDeviceCanBeDefaultDevice,kAudioDevicePropertyScopeOutput))|\(u32(id,kAudioDevicePropertyDeviceIsAlive))|\(cls(id))")
}
