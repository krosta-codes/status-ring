import Foundation
import AVFoundation
import CoreAudio
import AppKit

let logPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/airplay-spike.log"
FileManager.default.createFile(atPath: logPath, contents: nil)
let fh = FileHandle(forWritingAtPath: logPath)!
func log(_ s: String) { fh.write((s + "\n").data(using: .utf8)!) }

func cls(_ n: String) -> NSObject.Type? { NSClassFromString(n) as? NSObject.Type }
log("start pid \(getpid())")
for n in ["AVOutputDeviceDiscoverySession","AVOutputContext","AVOutputDevice","AVRoutePickerView","AVRouteDetector"] {
  log("class \(n): \(NSClassFromString(n) != nil)")
}

// CoreAudio devices with transport
func transportStr(_ t: UInt32) -> String {
  let b = [UInt8((t>>24)&0xff),UInt8((t>>16)&0xff),UInt8((t>>8)&0xff),UInt8(t&0xff)]
  return String(bytes: b, encoding: .ascii) ?? "?"
}
func listCA() {
  var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
  var ids = [AudioObjectID](repeating: 0, count: Int(size)/4)
  AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
  var defA = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var def: AudioObjectID = 0; var s2 = UInt32(4)
  AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defA, 0, nil, &s2, &def)
  for id in ids {
    var na = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var name: CFString = "" as CFString; var ns = UInt32(MemoryLayout<CFString>.size)
    AudioObjectGetPropertyData(id, &na, 0, nil, &ns, &name)
    var ta = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var t: UInt32 = 0; var ts = UInt32(4)
    AudioObjectGetPropertyData(id, &ta, 0, nil, &ts, &t)
    log("CA device \(id) '\(name)' transport '\(transportStr(t))' default=\(id==def)")
  }
}
listCA()

// Discovery session
var session: AnyObject?
if let c = NSClassFromString("AVOutputDeviceDiscoverySession") as? NSObject.Type {
  let o = c.perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() as AnyObject
  let sel = NSSelectorFromString("initWithDeviceFeatures:")
  typealias FI = @convention(c) (AnyObject, Selector, UInt) -> AnyObject?
  for feat: UInt in [1, 3, 7, 0xFFFF] {
    let o2 = c.perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() as AnyObject
    let imp = unsafeBitCast(o2.method(for: sel), to: FI.self)
    let r = imp(o2, sel, feat)
    log("initWithDeviceFeatures:\(feat) -> \(String(describing: r))")
    if session == nil, let r = r { session = r }
  }
  _ = o
  if let s = session {
    let setMode = NSSelectorFromString("setDiscoveryMode:")
    typealias F = @convention(c) (AnyObject, Selector, Int) -> Void
    let imp = unsafeBitCast(s.method(for: setMode), to: F.self)
    if CommandLine.arguments.count > 2 { imp(s, setMode, Int(CommandLine.arguments[2])!) }
    log("discoveryMode set 2")
  }
}

func devices() {
  if let s = session, let r = s.perform(NSSelectorFromString("availableOutputDevices"))?.takeUnretainedValue() as? [AnyObject] {
    log("discovery devices count \(r.count)")
    for d in r {
      let n = d.perform(NSSelectorFromString("name"))?.takeUnretainedValue()
      let id = d.perform(NSSelectorFromString("ID"))?.takeUnretainedValue()
      log("  device name=\(String(describing: n)) id=\(String(describing: id)) \(d)")
    }
  } else { log("discovery: availableOutputDevices nil/unavailable") }
}

// Output context
func ctx() {
  if let c = NSClassFromString("AVOutputContext") as AnyObject? {
    let sel = NSSelectorFromString("sharedSystemAudioContext")
    log("AVOutputContext responds sharedSystemAudioContext: \(c.responds(to: sel))")
    let r = c.perform(sel)?.takeUnretainedValue()
    log("sharedSystemAudioContext: \(String(describing: r))")
    if let r = r {
      let od = r.perform(NSSelectorFromString("outputDevices"))?.takeUnretainedValue()
      log("outputDevices: \(String(describing: od))")
      let o1 = r.perform(NSSelectorFromString("outputDevice"))?.takeUnretainedValue()
      log("outputDevice: \(String(describing: o1))")
    }
    let sel2 = NSSelectorFromString("sharedAudioPresentationContext")
    if c.responds(to: sel2) { log("sharedAudioPresentationContext: \(String(describing: c.perform(sel2)?.takeUnretainedValue()))") }
  }
}
ctx()

NSApplication.shared.setActivationPolicy(.accessory)
var tick = 0
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in
  tick += 1
  log("--- tick \(tick)")
  devices()
  if tick == 5 { ctx(); listCA(); log("done"); exit(0) }
}
NSApplication.shared.run()
