import AppKit
import CoreAudio
import Foundation
import os

enum AppAudioPermission: Equatable {
    case unknown
    case granted
    case suspectedDenied
}

struct AppAudioRow: Identifiable {
    var id: String
    var name: String
    var icon: NSImage?
    var isPlaying: Bool
    var setting: AppAudioSetting
    var owner: AppAudioOwner
    /// The saved volume or output is not in effect: no engine could start, or permission is missing.
    var isNotApplied = false

    /// Equality ignores the icon on purpose: the icon belongs to the bundle ID.
    func sameContent(as other: AppAudioRow) -> Bool {
        id == other.id && name == other.name && isPlaying == other.isPlaying
            && setting == other.setting && owner == other.owner && isNotApplied == other.isNotApplied
    }
}

/// Owns discovery, the per-app settings and one `AppTapEngine` per managed app.
/// Every change (apps, settings, default output, device list, wake, handoff) runs `reconcile()`.
@available(macOS 14.2, *)
@MainActor
final class AppAudioStore: ObservableObject {
    @Published private(set) var apps: [AppAudioRow] = []
    @Published private(set) var outputs: [AudioDeviceStatus] = []
    @Published private(set) var permission: AppAudioPermission = .unknown
    @Published private(set) var handoff: HandoffState = .inactive
    /// Master output device UID (nil = Off). The popover reads this and `masterConnected` directly.
    @Published private(set) var master: String?
    /// True when a master is set and its device exists right now.
    @Published private(set) var masterConnected = false
    /// "All apps" is set and its device is there, but no engine runs for it.
    @Published private(set) var masterNotApplied = false

    /// The popover sets this; while true a 2 s safety poll refreshes discovery.
    var popoverVisible = false {
        didSet {
            guard popoverVisible != oldValue else { return }
            updatePollTimer()
        }
    }

    /// Plug-in point for T8 (make before break, handoff direction): return false for a bundle ID
    /// while TascamVolume has not yet listed it in `perAppTapped`; Status Ring then keeps its own
    /// engine for that app until it returns true. Until T8 every app may be released at once.
    var handoffReleaseReady: (String) -> Bool = { _ in true }

    private static let excludedBundleIDs: Set<String> = ["com.jurek.statusring", "com.jurek.tascamvolume"]
    private static let zeroReadsForDenied = 3
    private static let log = OSLog(subsystem: "com.jurek.statusring", category: "appAudio")

    private let service = AppAudioService()
    private let outputService = AudioOutputService()
    private let settingsStore = AppAudioSettingsStore()

    private var settings: [String: AppAudioSetting] = [:]
    private var audioApps: [AudioApp] = []
    private var engines: [String: AppTapEngine] = [:] {
        didSet { updateTickTimer() }
    }
    /// Engine signature (target + processes) that failed to start; not retried until something real changes.
    private var failed: [String: String] = [:]
    /// Apps whose tap delivered only zeros while playing; no engine until their settings change or restart.
    private var denied: Set<String> = []
    private var zeroReads: [String: Int] = [:]
    private var started = false

    // Master output (D2, D9 to D12)
    private var masterExclude: [String] = AppAudioSettingsStore.defaultMasterExclude
    private var masterEngine: MasterTapEngine? {
        didSet { updateTickTimer() }
    }
    private var masterSignature: String?
    /// Signature (target + exclusion set) that failed to start or was dropped; not retried until it changes.
    private var masterFailed: String?
    private var masterZeroReads = 0
    private var masterDebounce: DispatchWorkItem?
    private var masterNoOwnLogged = false
    private var masterOwnRechecks = 0
    private var lastDebugMasterRaw: String?
    private var lastDebugExcludeRaw: NSArray?
    private static let masterDebounceSeconds = 0.3

    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }
    private var systemListeners: [Listener] = []
    private var deviceListeners: [String: [Listener]] = [:]

    private var tickTimer: Timer?
    private var pollTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var appObservers: [NSObjectProtocol] = []
    private var lastDebugSettingsRaw: NSDictionary?
    private var handoffMonitor: TascamHandoffMonitor?

    private static func isRegularApp(pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        denied = []
        failed = [:]
        zeroReads = [:]
        settings = settingsStore.load()
        master = settingsStore.loadMaster()
        masterExclude = settingsStore.loadMasterExclude()
        masterFailed = nil
        masterSignature = nil
        masterZeroReads = 0

        service.onChange = { [weak self] list in
            self?.audioApps = list
            self?.reconcile(debounceMaster: true)
        }
        service.start()
        audioApps = service.apps

        outputService.onStatusChange = { [weak self] status in
            guard let self else { return }
            self.outputs = status.selectableOutputs
            self.reconcile()
        }
        outputService.start()

        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            addListener(on: CAQuery.system, selector: selector, into: &systemListeners) { [weak self] in
                self?.reconcile()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAll() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            appObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcile() }
            })
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSettingsIfChanged() }
        }

        updateTickTimer()
        updatePollTimer()

        let monitor = TascamHandoffMonitor()
        handoffMonitor = monitor
        handoffReleaseReady = { [weak monitor] id in monitor?.tapped.contains(id) ?? false }
        monitor.onChange = { [weak self] state, _ in
            guard let self else { return }
            // updateHandoff reconciles only when the state changed; a tapped-set change needs it too.
            if state != self.handoff { self.updateHandoff(state) } else { self.reconcile() }
        }
        monitor.start()
        handoff = monitor.state
        reconcile()
    }

    func stop() {
        guard started else { return }
        started = false
        handoffMonitor?.stop()
        handoffMonitor = nil
        handoffReleaseReady = { _ in true }
        handoff = .inactive
        tickTimer?.invalidate(); tickTimer = nil
        pollTimer?.invalidate(); pollTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        for o in appObservers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        appObservers = []
        wakeObserver = nil
        defaultsObserver = nil
        for l in systemListeners { remove(l) }
        systemListeners = []
        for list in deviceListeners.values { for l in list { remove(l) } }
        deviceListeners = [:]
        service.onChange = nil
        service.stop()
        outputService.onStatusChange = nil
        for engine in engines.values { engine.stop() }
        engines = [:]
        masterDebounce?.cancel(); masterDebounce = nil
        masterEngine?.stop()
        masterEngine = nil
        masterSignature = nil
    }

    // MARK: Public API

    func setVolume(_ v: Double, for bundleID: String) {
        var s = settings[bundleID] ?? AppAudioSetting()
        s.volume = AppAudioSetting.clamp(v)
        write(s, for: bundleID)
    }

    func setMuted(_ m: Bool, for bundleID: String) {
        var s = settings[bundleID] ?? AppAudioSetting()
        s.muted = m
        write(s, for: bundleID)
    }

    /// `nil` = follow the default output.
    func setOutput(_ uid: String?, for bundleID: String) {
        var s = settings[bundleID] ?? AppAudioSetting()
        s.outputUID = uid
        write(s, for: bundleID)
    }

    /// `nil` = Off (per-app routes apply). Writes `appAudioMaster` and posts the change notification.
    func setMaster(_ uid: String?) {
        let value = (uid?.isEmpty ?? true) ? nil : uid
        settingsStore.saveMaster(value)
        guard value != master else { return }
        master = value
        masterFailed = nil
        masterZeroReads = 0
        reconcile()
    }

    func reset(_ bundleID: String) {
        settings.removeValue(forKey: bundleID)
        settingsStore.remove(bundleID)
        settingChanged(bundleID)
        reconcile()
    }

    /// Undo of `reset`: the whole saved setting in one write.
    func restore(_ setting: AppAudioSetting, for bundleID: String) {
        write(setting, for: bundleID)
    }

    /// Single input for the handoff state (T8's TascamHandoffMonitor calls this).
    func updateHandoff(_ state: HandoffState) {
        guard state != handoff else { return }
        handoff = state
        reconcile()
    }

    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Settings

    private func write(_ s: AppAudioSetting, for bundleID: String) {
        if s.isDefault { settings.removeValue(forKey: bundleID) } else { settings[bundleID] = s }
        settingsStore.set(s, for: bundleID)
        settingChanged(bundleID)
        reconcile()
    }

    private func settingChanged(_ bundleID: String) {
        denied.remove(bundleID)
        failed.removeValue(forKey: bundleID)
        zeroReads.removeValue(forKey: bundleID)
    }

    private func reloadSettingsIfChanged() {
        guard started else { return }
        updateTickTimer()
        // Master first: it must reload even when `appAudio` itself is unchanged.
        var masterChanged = false
        let freshMaster = settingsStore.loadMaster()
        if freshMaster != master {
            master = freshMaster
            masterFailed = nil
            masterZeroReads = 0
            masterChanged = true
        }
        let freshExclude = settingsStore.loadMasterExclude()
        if freshExclude != masterExclude {
            masterExclude = freshExclude
            masterChanged = true
        }
        let fresh = settingsStore.load()
        guard fresh != settings else {
            if masterChanged { reconcile() }
            return
        }
        for key in Set(fresh.keys).union(settings.keys) where fresh[key] != settings[key] { settingChanged(key) }
        settings = fresh
        reconcile()
    }

    // MARK: Reconcile

    private func defaultOutputUID() -> String? {
        let id = CAQuery.defaultOutput
        guard id != kAudioObjectUnknown else { return nil }
        return CAQuery.string(id, kAudioDevicePropertyDeviceUID)
    }

    private func deviceObject(uid: String) -> AudioObjectID? {
        CAQuery.objects(CAQuery.system, kAudioHardwarePropertyDevices).first {
            CAQuery.string($0, kAudioDevicePropertyDeviceUID) == uid
        }
    }

    /// D13: a device counts as present only when it has output streams (an input-only device cannot play).
    private func outputDeviceExists(uid: String) -> Bool {
        guard let device = deviceObject(uid: uid) else { return false }
        return !CAQuery.objects(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).isEmpty
    }

    private func reconcile(debounceMaster: Bool = false) {
        guard started else { return }
        let defaultUID = defaultOutputUID()
        let connected = master.map { outputDeviceExists(uid: $0) } ?? false
        if connected != masterConnected { masterConnected = connected }
        var rows: [AppAudioRow] = []
        var seen = Set<String>()

        for app in audioApps where !Self.excludedBundleIDs.contains(app.bundleID) {
            seen.insert(app.bundleID)
            let setting = settings[app.bundleID]
            let owner: AppAudioOwner
            if let defaultUID {
                owner = AppAudioOwnership.owner(
                    setting: setting, defaultOutputUID: defaultUID,
                    deviceExists: { self.outputDeviceExists(uid: $0) }, handoff: handoff,
                    master: master, bundleID: app.bundleID, masterExcludePrefixes: masterExclude)
            } else {
                owner = .untouched
            }
            applyEngine(for: app, owner: owner, setting: setting)
            if app.isPlaying || setting != nil || Self.isRegularApp(pid: app.pid) {
                rows.append(AppAudioRow(id: app.bundleID, name: app.name, icon: app.icon,
                                        isPlaying: app.isPlaying, setting: setting ?? AppAudioSetting(),
                                        owner: owner,
                                        isNotApplied: Self.isNotApplied(
                                            owner: owner, failed: failed[app.bundleID] != nil,
                                            denied: denied.contains(app.bundleID))))
            }
        }

        // Every other running regular app (Dock icon) is listed too, dimmed, so it can be set before it
        // plays. It gets an engine only once it has audio process objects (macOS cannot tap earlier).
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            guard let bundleID = running.bundleIdentifier, !seen.contains(bundleID),
                  !Self.excludedBundleIDs.contains(bundleID) else { continue }
            seen.insert(bundleID)
            let setting = settings[bundleID]
            rows.append(AppAudioRow(id: bundleID, name: running.localizedName ?? bundleID, icon: running.icon,
                                    isPlaying: false, setting: setting ?? AppAudioSetting(), owner: .untouched))
        }

        // Apps that left the process list: drop their engines.
        for bundleID in engines.keys where !seen.contains(bundleID) { dropEngine(bundleID) }

        rows.sort {
            if $0.isPlaying != $1.isPlaying { return $0.isPlaying }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let unchanged = rows.count == apps.count && zip(rows, apps).allSatisfy { $0.sameContent(as: $1) }
        if !unchanged { apps = rows }

        reconcileMaster(defaultUID: defaultUID, debounce: debounceMaster)
        updateMasterNotApplied()
        syncDeviceListeners()
    }

    static func isNotApplied(owner: AppAudioOwner, failed: Bool, denied: Bool) -> Bool {
        guard case .statusRing = owner else { return false }
        return failed || denied
    }

    static func isMasterNotApplied(connected: Bool, hasEngine: Bool, failed: Bool) -> Bool {
        connected && !hasEngine && failed
    }

    private func updateMasterNotApplied() {
        let value = Self.isMasterNotApplied(connected: masterConnected, hasEngine: masterEngine != nil,
                                            failed: masterFailed != nil)
        if value != masterNotApplied { masterNotApplied = value }
    }

    // MARK: Master engine

    private struct MasterPlan {
        let target: String
        let exclusion: [AudioObjectID]
        var signature: String { "\(target)|\(exclusion)" }
    }

    /// The raw CoreAudio process list with bundle IDs and the responsible app's bundle ID.
    private func rawMasterProcesses() -> [MasterProcess] {
        CAQuery.objects(CAQuery.system, kAudioHardwarePropertyProcessObjectList).compactMap { obj in
            guard let pid: pid_t = CAQuery.value(obj, kAudioProcessPropertyPID, initial: pid_t(0)), pid > 0 else { return nil }
            let own = CAQuery.string(obj, kAudioProcessPropertyBundleID).flatMap { $0.isEmpty ? nil : $0 }
            let parent = AppAudioService.responsiblePID(pid)
            let group = parent == pid ? own : NSRunningApplication(processIdentifier: parent)?.bundleIdentifier
            return MasterProcess(objectID: obj, pid: pid, bundleID: own, groupBundleID: group)
        }
    }

    private func masterExclusionList() -> [AudioObjectID] {
        var ids = Set(AppAudioOwnership.masterExclusion(
            processes: rawMasterProcesses(), ownPID: getpid(),
            tascamBundle: AppAudioGrouping.tascamBundleID, excludePrefixes: masterExclude,
            appsWithEngine: Set(engines.keys)))
        if let own = MasterTapEngine.ownProcessObject() { ids.insert(own) }
        return ids.sorted()
    }

    private func masterLog(_ line: String) {
        os_log("%{public}@", log: Self.log, type: .default, line)
    }

    private func reconcileMaster(defaultUID: String?, debounce: Bool) {
        let target = AppAudioOwnership.masterEngineTarget(
            master: master, defaultOutputUID: defaultUID ?? "",
            deviceExists: { self.outputDeviceExists(uid: $0) }, handoff: handoff)
        guard let target else {
            masterDebounce?.cancel(); masterDebounce = nil
            masterOwnRechecks = 0
            retireMaster()
            return
        }
        // D11: without our own process object the tap would capture and mute our own output.
        guard MasterTapEngine.ownProcessObject() != nil else {
            if !masterNoOwnLogged { masterLog("master dropped no-own-object"); masterNoOwnLogged = true }
            retireMaster()
            return
        }
        masterNoOwnLogged = false
        let plan = MasterPlan(target: target, exclusion: masterExclusionList())
        if plan.signature == masterSignature {
            masterDebounce?.cancel(); masterDebounce = nil
            return
        }
        if masterFailed == plan.signature { return }
        // D12: a changed exclusion set under a running engine of the same target is debounced.
        // Only removals are debounced (dead objects are harmless); an added object is captured twice
        // until the rebuild lands, so it rebuilds at once.
        if debounce, let engine = masterEngine, engine.targetUID == target,
           Set(plan.exclusion).isSubset(of: Set(engine.excludedProcessObjects)) {
            guard masterDebounce == nil else { return }
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.masterDebounce = nil
                    self.reconcileMaster(defaultUID: self.defaultOutputUID(), debounce: false)
                }
            }
            masterDebounce = item
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.masterDebounceSeconds, execute: item)
            return
        }
        masterDebounce?.cancel(); masterDebounce = nil
        startMaster(plan)
    }

    /// Fade the current master engine out and forget it (target nil, or a drop).
    private func retireMaster() {
        guard let old = masterEngine else { masterSignature = nil; return }
        masterEngine = nil
        masterSignature = nil
        masterZeroReads = 0
        old.fadeOut { old.stop() }
    }

    /// Make before break with a crossfade: new engine starts at gain 0, then both ramp over 15 ms.
    private func startMaster(_ plan: MasterPlan) {
        let fresh = MasterTapEngine(targetUID: plan.target, excludedProcessObjects: plan.exclusion)
        let old = masterEngine
        do {
            try fresh.start()
            masterEngine = fresh
            masterSignature = plan.signature
            masterFailed = nil
            masterZeroReads = 0
            fresh.fadeIn()
            old?.fadeOut { old?.stop() }
            // D11 safety net: our own object must be in the list; if it is new, rebuild (bounded).
            let rawOwn = rawMasterProcesses().filter { $0.pid == getpid() }.map(\.objectID)
            if rawOwn.contains(where: { !plan.exclusion.contains($0) }), masterOwnRechecks < 3 {
                masterOwnRechecks += 1
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.reconcile() }
                }
            } else {
                masterOwnRechecks = 0
            }
        } catch {
            fresh.stop()
            masterFailed = plan.signature
            masterEngine = nil
            masterSignature = nil
            old?.fadeOut { old?.stop() }
            masterLog("master dropped start-failed \(error)")
        }
    }

    private func dropMasterForPermission() {
        masterFailed = masterSignature
        permission = .suspectedDenied
        retireMaster()
        updateMasterNotApplied()
        masterLog("master dropped permission")
    }

    private func applyEngine(for app: AudioApp, owner: AppAudioOwner, setting: AppAudioSetting?) {
        let id = app.bundleID
        switch owner {
        case .statusRing(let target):
            guard !app.processObjects.isEmpty, !denied.contains(id) else { dropEngine(id); return }
            let procs = Set(app.processObjects)
            if let engine = engines[id], engine.targetUID == target, Set(engine.processObjects) == procs {
                apply(setting, to: engine)
                return
            }
            let signature = "\(target)|\(app.processObjects.sorted())"
            if failed[id] == signature { return }
            // Make before break: start the new engine, then stop the old one.
            let fresh = AppTapEngine(bundleID: id, processObjects: app.processObjects, targetUID: target)
            apply(setting, to: fresh)
            do {
                try fresh.start()
                failed.removeValue(forKey: id)
                engines[id]?.stop()
                engines[id] = fresh
            } catch {
                failed[id] = signature
                os_log("engine start failed for %{public}@: %{public}@", log: Self.log, type: .error,
                       id, String(describing: error))
                if engines[id]?.targetUID != target { dropEngine(id) }
            }
        case .tascam:
            // Make before break: keep our engine until TascamVolume lists the app in perAppTapped.
            if engines[id] != nil, !handoffReleaseReady(id) { return }
            dropEngine(id)
        case .untouched:
            dropEngine(id)
        }
    }

    private func apply(_ setting: AppAudioSetting?, to engine: AppTapEngine) {
        engine.gain = Float(setting?.volume ?? 1)
        engine.muted = setting?.muted ?? false
    }

    private func dropEngine(_ bundleID: String) {
        engines[bundleID]?.stop()
        engines.removeValue(forKey: bundleID)
        zeroReads.removeValue(forKey: bundleID)
    }

    private func rebuildAll() {
        guard started else { return }
        for engine in engines.values { engine.stop() }
        engines = [:]
        failed = [:]
        masterDebounce?.cancel(); masterDebounce = nil
        masterEngine?.stop()
        masterEngine = nil
        masterSignature = nil
        masterFailed = nil
        reconcile()
    }

    private func rebuildDevice(uid: String) {
        guard started else { return }
        for (id, engine) in engines where engine.targetUID == uid {
            engine.stop()
            engines.removeValue(forKey: id)
            failed.removeValue(forKey: id)
        }
        if let m = masterEngine, m.targetUID == uid {
            m.stop()
            masterEngine = nil
            masterSignature = nil
            masterFailed = nil
        }
        reconcile()
    }

    // MARK: Core Audio listeners

    private func addListener(on object: AudioObjectID, selector: AudioObjectPropertySelector,
                             into list: inout [Listener], handler: @escaping @MainActor () -> Void) {
        var address = CAQuery.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return }
        list.append(Listener(object: object, address: address, block: block))
    }

    private func remove(_ l: Listener) {
        var address = l.address
        AudioObjectRemovePropertyListenerBlock(l.object, &address, .main, l.block)
    }

    private func syncDeviceListeners() {
        var inUse = Set(engines.values.map(\.targetUID))
        if let m = masterEngine?.targetUID { inUse.insert(m) }
        if let m = master { inUse.insert(m) }
        for uid in deviceListeners.keys where !inUse.contains(uid) {
            for l in deviceListeners[uid] ?? [] { remove(l) }
            deviceListeners.removeValue(forKey: uid)
        }
        for uid in inUse where deviceListeners[uid] == nil {
            guard let device = deviceObject(uid: uid) else { continue }
            var list: [Listener] = []
            for selector in [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive] {
                addListener(on: device, selector: selector, into: &list) { [weak self] in
                    self?.rebuildDevice(uid: uid)
                }
            }
            deviceListeners[uid] = list
        }
    }

    // MARK: Timers

    private func updatePollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard started, popoverVisible else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.service.refresh() }
        }
        timer.tolerance = 0.3
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// The 1 s tick (permission check, peaks, debug line) only has work while an engine exists or debug is on.
    private func updateTickTimer() {
        let needed = started && (!engines.isEmpty || masterEngine != nil || UserDefaults.standard.bool(forKey: PreferenceKeys.appAudioDebug))
        if !needed {
            tickTimer?.invalidate()
            tickTimer = nil
            return
        }
        guard tickTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        tickTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tickMaster(debug: Bool) {
        guard let engine = masterEngine else { return }
        let p = engine.peaks   // reading resets, so once per tick
        let covered = audioApps.contains {
            $0.isPlaying && engines[$0.bundleID] == nil
                && !AppAudioOwnership.isMasterExcluded(bundleID: $0.bundleID, prefixes: masterExclude)
        }
        var drop = false
        if p.input > 0 {
            masterZeroReads = 0
            if permission != .granted { permission = .granted }
        } else if covered && permission != .granted {
            masterZeroReads += 1
            if masterZeroReads >= Self.zeroReadsForDenied { drop = true }
        } else {
            masterZeroReads = 0
        }
        if debug {
            let own = MasterTapEngine.ownProcessObject().map { String($0) } ?? "none"
            masterLog("master target=\(engine.targetUID) excluded=\(engine.excludedProcessObjects.count) own=\(own) "
                + "in=\(String(format: "%.3f", p.input)) out=\(String(format: "%.3f", p.output))")
        }
        if drop { dropMasterForPermission(); syncDeviceListeners() }
    }

    private func tick() {
        guard started else { return }
        let debug = UserDefaults.standard.bool(forKey: PreferenceKeys.appAudioDebug)
        if debug {
            // `defaults write` from outside does not reliably fire didChangeNotification.
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
            let raw = UserDefaults.standard.dictionary(forKey: PreferenceKeys.appAudio) as NSDictionary?
            let rawMaster = UserDefaults.standard.string(forKey: AppAudioSettingsStore.masterKey)
            let rawExclude = UserDefaults.standard.array(forKey: AppAudioSettingsStore.masterExcludeKey) as NSArray?
            if raw != lastDebugSettingsRaw || rawMaster != lastDebugMasterRaw || rawExclude != lastDebugExcludeRaw {
                lastDebugSettingsRaw = raw
                lastDebugMasterRaw = rawMaster
                lastDebugExcludeRaw = rawExclude
                reloadSettingsIfChanged()
            }
        }
        if debug {
            let tappedList = (handoffMonitor?.tapped ?? []).sorted().joined(separator: ",")
            let line = "taps=\(engines.count) handoff=\(handoff.active ? "active" : "inactive") "
                + "device=\(handoff.deviceUID ?? "none") "
                + "tascamTapped=\(tappedList.isEmpty ? "none" : tappedList)"
            os_log("%{public}@", log: Self.log, type: .default, line)
        }
        tickMaster(debug: debug)
        guard !engines.isEmpty else { return }

        var deniedNow: [String] = []
        for (id, engine) in engines {
            let p = engine.peaks   // reading resets, so once per tick
            let playing = audioApps.first { $0.bundleID == id }?.isPlaying ?? false
            if p.input > 0 {
                zeroReads[id] = 0
                if permission != .granted { permission = .granted }
            } else if playing && permission != .granted {
                // Once a tap has delivered audio, permission is proven: zeros are just silence
                // (a paused video can keep IsRunningOutput on), so never drop the engine for them.
                let n = (zeroReads[id] ?? 0) + 1
                zeroReads[id] = n
                if n >= Self.zeroReadsForDenied { deniedNow.append(id) }
            } else {
                zeroReads[id] = 0
            }
            if debug {
                let ratio = p.input < 0.001 ? "n/a" : String(format: "%.2f", p.output / p.input)
                let line = "\(id) target=\(engine.targetUID) gain=\(String(format: "%.3f", engine.gain)) "
                    + "muted=\(engine.muted ? 1 : 0) in=\(String(format: "%.3f", p.input)) "
                    + "out=\(String(format: "%.3f", p.output)) ratio=\(ratio)"
                os_log("%{public}@", log: Self.log, type: .default, line)
            }
        }
        for id in deniedNow {
            if let index = apps.firstIndex(where: { $0.id == id }) { apps[index].isNotApplied = true }
            denied.insert(id)
            permission = .suspectedDenied
            dropEngine(id)
        }
        if !deniedNow.isEmpty { syncDeviceListeners() }
    }
}
