import CoreAudio
import Foundation
let uid = "com.jurek.statusring.master.spiketest"
let d: [String: Any] = [kAudioAggregateDeviceNameKey: "Status Ring master spike", kAudioAggregateDeviceUIDKey: uid,
 kAudioAggregateDeviceMainSubDeviceKey: "BuiltInSpeakerDevice", kAudioAggregateDeviceIsPrivateKey: true,
 kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: "BuiltInSpeakerDevice"]]]
var agg = AudioObjectID(0)
let r = AudioHardwareCreateAggregateDevice(d as CFDictionary, &agg)
print("create", r, agg)
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var s: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s)
var ids = [AudioObjectID](repeating: 0, count: Int(s)/4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s, &ids)
print("in global device list:", ids.contains(agg))
var ta = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var h = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIsHidden, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var v: UInt32 = 0; var sz: UInt32 = 4
print("hidden", AudioObjectGetPropertyData(agg, &h, 0, nil, &sz, &v), v)
var ca = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceCanBeDefaultDevice, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
sz = 4; print("canBeDefault", AudioObjectGetPropertyData(agg, &ca, 0, nil, &sz, &v), v)
var ka = AudioObjectPropertyAddress(mSelector: kAudioAggregateDevicePropertyComposition, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var comp: Unmanaged<CFDictionary>? = nil; sz = 8
print("composition", AudioObjectGetPropertyData(agg, &ka, 0, nil, &sz, &comp))
if let c = comp?.takeRetainedValue() as? [String: Any] { print("IsPrivate key:", c[kAudioAggregateDeviceIsPrivateKey] ?? "nil") }
print("destroy", AudioHardwareDestroyAggregateDevice(agg))
