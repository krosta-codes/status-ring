// CP0 spike. Modes: "browse" (read-only) and "connect" (LEAVES the current Wi-Fi, joins the iPhone hotspot, then returns).
// Build: ./build-connect.sh   Run: open build/HotspotSpike.app --args browse|connect
// Never logs the hotspot password, the info object, NSError.userInfo or the name of the earlier Wi-Fi.
import AppKit
import CoreLocation
import CoreWLAN

let mode = CommandLine.arguments.contains("connect") ? "connect" : "browse"
let outDir = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let outURL = outDir.appendingPathComponent(mode == "connect" ? "connect-output.txt" : "bundle-browse-output.txt")
FileManager.default.createFile(atPath: outURL.path, contents: nil)
let out = try! FileHandle(forWritingTo: outURL)
let t0 = Date()
let logLock = NSLock()
func log(_ s: String) {
    logLock.lock(); defer { logLock.unlock() }
    out.write(String(format: "+%.2fs ", Date().timeIntervalSince(t0)).data(using: .utf8)! + (s + "\n").data(using: .utf8)!)
    try? out.synchronize()
}
@discardableResult func run(_ path: String, _ args: [String]) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe
    guard (try? p.run()) != nil else { return "" }
    let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func ip() -> String { run("/usr/sbin/ipconfig", ["getifaddr", "en0"]) }
func expensive() -> Bool { run("/usr/sbin/ipconfig", ["getsummary", "en0"]).range(of: "IsExpensive : TRUE") != nil }
func norm(_ s: String?) -> String? { s?.precomposedStringWithCanonicalMapping }
func describe(_ e: Error) -> String { let n = e as NSError; return "\(n.domain) \(n.code)" }
func powerCycle(_ why: String) {
    log("Wi-Fi power cycle: \(why)")
    run("/usr/sbin/networksetup", ["-setairportpower", "en0", "off"])
    Thread.sleep(forTimeInterval: 2)
    run("/usr/sbin/networksetup", ["-setairportpower", "en0", "on"])
    for _ in 0..<30 where ip().isEmpty { Thread.sleep(forTimeInterval: 1) }
    log("after power cycle: IP \(ip().isEmpty ? "none" : "present"), hotspot=\(ip().hasPrefix("172.20.10."))")
}

typealias Completion = @convention(block) (AnyObject?, AnyObject?) -> Void

final class Spike: NSObject, NSApplicationDelegate, CLLocationManagerDelegate {
    let location = CLLocationManager()
    let work = DispatchQueue(label: "spike")
    var session: NSObject?
    var device: NSObject?
    var handler: Completion?
    var attempts = 0
    var finished = false
    var browsing = false

    func applicationDidFinishLaunching(_ n: Notification) {
        log("mode \(mode), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        location.delegate = self
        log("location status \(location.authorizationStatus.rawValue) (0 = not asked, 3 = allowed)")
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        if mode == "connect" {
            let t = Thread { [self] in   // own thread: must work even when the rest hangs
                Thread.sleep(forTimeInterval: 90)
                if ip().isEmpty { powerCycle("fallback after 90 s without IP") }
                if !finished { log("gave up after 90 s") }
                exit(finished ? 0 : 1)
            }
            t.start()
            let i = CWWiFiClient.shared().interface()
            log("before: SSID readable=\(i?.ssid() != nil), IP present=\(!ip().isEmpty)")
            i?.disassociate()
            log("disassociated")
        }
        startBrowsing()
        if mode == "browse" { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.stopBrowsing(); log("done"); exit(0) } }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { log("location status now \(m.authorizationStatus.rawValue)") }

    func startBrowsing() {
        guard dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY) != nil,
              let cls = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type else { log("API missing"); return }
        let s = cls.init()
        for sel in ["setDelegate:", "startBrowsing", "stopBrowsing", "enableRemoteHotspotForDevice:withCompletionHandler:"] {
            guard s.responds(to: NSSelectorFromString(sel)) else { log("selector missing: \(sel)"); return }
        }
        session = s
        s.perform(NSSelectorFromString("setDelegate:"), with: self)
        s.perform(NSSelectorFromString("startBrowsing")); browsing = true
        log("browsing started")
    }
    func stopBrowsing() {
        guard browsing, let s = session else { return }
        browsing = false
        s.perform(NSSelectorFromString("stopBrowsing")); s.perform(NSSelectorFromString("setDelegate:"), with: nil)
        log("browsing stopped")
    }
    @objc(session:updatedFoundDevices:) func session(_ s: NSObject, updatedFoundDevices devices: NSArray) {
        log("devices: \(devices.count), main thread=\(Thread.isMainThread)")
        guard let d = devices.firstObject as? NSObject else { return }
        DispatchQueue.main.async { [self] in
            guard device == nil else { return }
            device = d
            log("first device after \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
            if mode == "connect" { enable() }
        }
    }
    func enable() {
        attempts += 1
        let n = attempts, started = Date()
        log("enable attempt \(n)")
        let h: Completion = { [self] info, error in
            log("enable \(n) answered after \(String(format: "%.2f", Date().timeIntervalSince(started))) s, main thread=\(Thread.isMainThread)")
            log("  arg1 class \(info.map { NSStringFromClass(type(of: $0)) } ?? "nil"), arg2 class \(error.map { NSStringFromClass(type(of: $0)) } ?? "nil")")
            if let e = error as? NSError { log("  error \(e.domain) \(e.code)") }
            func read(_ k: String) -> Any? {
                guard let o = info as? NSObject, o.responds(to: NSSelectorFromString(k)) else { log("  no key \(k)"); return nil }
                return o.value(forKey: k)
            }
            guard info != nil, let name = read("name") as? String, let password = read("password") as? String else {
                DispatchQueue.main.async { if n < 3 { self.enable() } else { log("enable failed 3 times"); self.finish() } }
                return
            }
            log("  password: \(password.isEmpty ? "no" : "yes"), channel \(read("channel").map { "\($0)" } ?? "nil")")
            let dn = device?.value(forKey: "deviceName") as? String
            log("  name equals deviceName: raw=\(name == dn) normalized=\(norm(name) == norm(dn))")
            work.async { self.join(name, password) }
        }
        handler = h
        session?.perform(NSSelectorFromString("enableRemoteHotspotForDevice:withCompletionHandler:"), with: device, with: unsafeBitCast(h, to: AnyObject.self))
    }
    func join(_ name: String, _ password: String) {
        guard let i = CWWiFiClient.shared().interface() else { log("no interface"); finish(); return }
        for n in 1...5 {
            do {
                let found = try i.scanForNetworks(withName: name)
                log("scan \(n): \(found.count) networks, ssid readable=\(found.first?.ssid != nil)")
                if let net = found.max(by: { $0.rssiValue < $1.rssiValue }) {
                    do { try i.associate(to: net, password: password); log("associate returned ok") }
                    catch { log("associate error \(describe(error))") }
                    for _ in 0..<15 where !ip().hasPrefix("172.20.10.") { Thread.sleep(forTimeInterval: 1) }
                    log("read back: IP 172.20.10.x=\(ip().hasPrefix("172.20.10.")), IsExpensive=\(expensive()), SSID readable=\(i.ssid() != nil), SSID equals name=\(norm(i.ssid()) == norm(name))")
                    break
                }
            } catch { log("scan \(n) error \(describe(error))") }
            Thread.sleep(forTimeInterval: 2)
        }
        finish()
    }
    func finish() {
        DispatchQueue.main.async { self.stopBrowsing()
            self.work.async {
                Thread.sleep(forTimeInterval: 5)
                log("5 s after stopBrowsing: still on hotspot=\(ip().hasPrefix("172.20.10."))")
                powerCycle("return to a known network")
                self.finished = true; log("done"); exit(0)
            } }
    }
}
let spike = Spike()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = spike
app.run()
