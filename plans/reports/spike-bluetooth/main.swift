import Foundation
import IOBluetooth
import AppKit

let logPath = CommandLine.arguments[1]
let mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "read"
FileManager.default.createFile(atPath: logPath, contents: nil)
let fh = FileHandle(forWritingAtPath: logPath)!
let t0 = Date()
func log(_ s: String) { fh.write(String(format: "[%5.1f] ", Date().timeIntervalSince(t0)).appending(s + "\n").data(using: .utf8)!) }

let hd = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)
typealias GetF = @convention(c) () -> Int32
typealias SetF = @convention(c) (Int32) -> Int32
let getP = dlsym(hd, "IOBluetoothPreferenceGetControllerPowerState")
let setP = dlsym(hd, "IOBluetoothPreferenceSetControllerPowerState")
log("dlsym get=\(getP != nil) set=\(setP != nil)")
func power() -> Int32 { getP.map { unsafeBitCast($0, to: GetF.self)() } ?? -99 }
func setPower(_ v: Int32) { if let p = setP { let r = unsafeBitCast(p, to: SetF.self)(v); log("SetPower(\(v)) returned \(r)") } }
func sp() -> String {
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
  p.arguments = ["-c", "system_profiler SPBluetoothDataType | grep -E 'State:|Discoverable'"]
  let pipe = Pipe(); p.standardOutput = pipe; try? p.run(); p.waitUntilExit()
  return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!.replacingOccurrences(of: "\n", with: " | ")
}
func audio() -> String {
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
  p.arguments = ["-c", "system_profiler SPAudioDataType | grep -c 'AirPods'"]
  let pipe = Pipe(); p.standardOutput = pipe; try? p.run(); p.waitUntilExit()
  return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines)
}

final class Obs: NSObject {
  @objc func connected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    log("NOTIFY connect: \(device.name ?? "?") \(device.addressString ?? "")")
    device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
  }
  @objc func disconnected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    log("NOTIFY disconnect: \(device.name ?? "?")")
  }
}
let obs = Obs()

func run() {
  log("power state (private get) = \(power())  system_profiler: \(sp())")
  guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { log("pairedDevices nil"); return }
  log("paired count \(paired.count)")
  for d in paired { log("  \(d.name ?? "?") \(d.addressString ?? "") connected=\(d.isConnected())") }
  if mode == "read" { return }
  // register notifications
  let n = IOBluetoothDevice.register(forConnectNotifications: obs, selector: #selector(Obs.connected(_:device:)))
  log("registered connect notification: \(n != nil)")
  let air = paired.first { ($0.name ?? "").contains("AirPods Pro") }
  var disNote: IOBluetoothUserNotification?
  if let a = air { disNote = a.register(forDisconnectNotification: obs, selector: #selector(Obs.disconnected(_:device:))); log("registered disconnect: \(disNote != nil)") }
  _ = disNote
  if mode == "power" || mode == "all" {
    DispatchQueue.global().async {
      defer { setPower(1); Thread.sleep(forTimeInterval: 6); log("FINAL power=\(power()) sp: \(sp())") }
      setPower(0); Thread.sleep(forTimeInterval: 5)
      log("after off: power=\(power()) sp: \(sp())")
      setPower(1)
      for i in 1...20 { Thread.sleep(forTimeInterval: 1); let p = power(); if p == 1 { log("on after \(i)s"); break } }
      log("after on: power=\(power()) sp: \(sp())")
      if mode == "power" { log("done"); exit(0) }
      // wait for airpods reconnect
      for i in 1...30 { Thread.sleep(forTimeInterval: 1); if air?.isConnected() == true { log("AirPods auto-reconnected after \(i)s"); break } }
      log("airpods connected=\(String(describing: air?.isConnected())) audio lines=\(audio())")
      if mode == "power" { exit(0) }
    }
  }
  if mode == "conn" || mode == "all" {
    guard let a = air else { log("no AirPods Pro paired"); return }
    DispatchQueue.global().async {
      if mode == "all" { Thread.sleep(forTimeInterval: 40) }
      log("before: connected=\(a.isConnected()) audio=\(audio())")
      let r = a.closeConnection(); log("closeConnection -> \(r)")
      for i in 1...10 { Thread.sleep(forTimeInterval: 1); if !a.isConnected() { log("disconnected after \(i)s"); break } }
      log("after close: connected=\(a.isConnected()) audio=\(audio())")
      Thread.sleep(forTimeInterval: 3)
      let r2 = a.openConnection(); log("openConnection -> \(r2)")
      for i in 1...15 { Thread.sleep(forTimeInterval: 1); if a.isConnected() { log("connected after \(i)s"); break } }
      Thread.sleep(forTimeInterval: 3)
      log("after open: connected=\(a.isConnected()) audio=\(audio()) power=\(power())")
      log("done"); exit(0)
    }
  }
}
NSApplication.shared.setActivationPolicy(.accessory)
DispatchQueue.main.async { run(); if mode == "read" { log("done"); exit(0) } }
NSApplication.shared.run()
