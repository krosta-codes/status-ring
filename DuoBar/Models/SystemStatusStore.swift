import Combine
import Foundation

@MainActor
final class SystemStatusStore: ObservableObject {
    @Published private(set) var status: SystemStatus = .unavailable
    @Published private(set) var laptopRingModeState: LaptopRingModeState
    @Published private(set) var wifiPowerControlError: String?
    @Published private(set) var wifiSSIDAuthorization: SSIDAuthorizationState = .notDetermined
    @Published private(set) var networkSpeed: NetworkSpeed?
    @Published private(set) var systemStats: SystemStats?
    @Published private(set) var batteryTimeEstimate: BatteryTimeEstimate = .unavailable
    @Published private(set) var bluetoothPowerPending = false
    @Published private(set) var bluetoothError: String?
    /// Paired devices, connected first. Filled on popover open and while the Bluetooth panel is open.
    @Published private(set) var bluetoothDevices: [BluetoothDeviceSummary] = []
    /// False until the paired devices were read once, so "none" is never claimed too early.
    @Published private(set) var bluetoothDevicesLoaded = false
    @Published private(set) var bluetoothDevicePending: Set<String> = []
    @Published private(set) var lowPowerPending = false
    /// Hint line for the Battery row; cleared on the next popover open (`refresh`).
    @Published private(set) var lowPowerHint: String?

    let priorityController = StatusPriorityController()
    let deviceContext: DeviceContext
    let laptopRingModeController: LaptopRingModeController
    let nearbyWiFiController: NearbyWiFiController
    let instantHotspotController: InstantHotspotController

    private let batteryService: BatteryService
    private let networkService: NetworkService
    private let audioOutputService: AudioOutputService
    private let externalVolume = ExternalVolumeMonitor()
    private var latestAudio: AudioStatus?
    private let volumeKeyInterceptor = VolumeKeyInterceptor()
    private let bluetoothService: BluetoothService
    private let bluetoothDeviceService = BluetoothDeviceService()
    private let bluetoothPowerCoordinator = BluetoothPowerControlCoordinator(
        controller: IOBluetoothPreferencePowerController()
    )
    private let lowPowerController = LowPowerModeController()
    /// Pending flags never stay stuck (R12: a TCC prompt can swallow the outcome).
    private static let pendingWatchdog: UInt64 = 15_000_000_000
    private var bluetoothPowerToken = 0
    private let networkSpeedService = NetworkSpeedService()
    private let systemStatsService = SystemStatsService()
    private var batteryTimeTimer: Timer?
    /// The Wi-Fi panel is open: browsing for phones may run (restarts when Wi-Fi comes back).
    private var hotspotPanelOpen = false

    #if DEBUG
    private var debugBatteryOverride: BatteryStatus?
    private var debugNetworkOverride: NetworkStatus?
    private var debugAudioOverride: AudioStatus?
    private var debugBluetoothOverride: BluetoothStatus?
    #endif

    init(
        startServices: Bool = true,
        deviceContext: DeviceContext? = nil,
        laptopRingModeController: LaptopRingModeController? = nil,
        nearbyWiFiProvider: (any NearbyWiFiProviding)? = nil,
        hotspotProvider: (any InstantHotspotProviding)? = nil,
        hotspotJoiner: (any HotspotNetworkJoining)? = nil
    ) {
        batteryService = BatteryService()
        networkService = NetworkService()
        audioOutputService = AudioOutputService()
        bluetoothService = BluetoothService()
        let resolvedDeviceContext = deviceContext ?? DeviceContextService().current()
        self.deviceContext = resolvedDeviceContext
        let resolvedLaptopRingModeController = laptopRingModeController ?? LaptopRingModeController(
            hasInternalBattery: resolvedDeviceContext.hasInternalBattery,
            fullChargeDelay: Self.developmentFullChargeDelay,
            allowsAdaptiveOnExternalPower: false
        )
        self.laptopRingModeController = resolvedLaptopRingModeController
        // One CoreWLAN provider serves scan and join (D10): both run on its queue and never overlap.
        let coreWLAN = CoreWLANNearbyWiFiProvider()
        nearbyWiFiController = NearbyWiFiController(
            provider: nearbyWiFiProvider ?? coreWLAN,
            // An injected provider means a test: never touch the real keychain then.
            passwordStore: nearbyWiFiProvider == nil ? KeychainWiFiPasswordStore.ifSupported() : nil,
            systemPasswords: nearbyWiFiProvider == nil ? SystemWiFiPasswordReader() : nil
        )
        // Creating the service does not load the private framework, `start` does.
        instantHotspotController = InstantHotspotController(
            provider: hotspotProvider ?? InstantHotspotService(),
            joiner: hotspotJoiner ?? (nearbyWiFiProvider as? any HotspotNetworkJoining) ?? coreWLAN
        )
        wifiSSIDAuthorization = networkService.currentSSIDAuthorization
        laptopRingModeState = resolvedLaptopRingModeController.state

        resolvedLaptopRingModeController.onStateChange = { [weak self] state in
            guard let self else { return }
            let previous = self.laptopRingModeState
            #if DEBUG
            NSLog(
                "%@",
                "[DuoBar Adaptive QA] LaptopRingMode \(previous.mode) -> \(state.mode); "
                    + "session=\(state.sessionStartPercentage.map(String.init) ?? "nil") "
                    + "target=\(state.targetPercentage.map(String.init) ?? "nil") "
                    + "waiting=\(state.isWaitingForFullChargeDelay)"
            )
            #endif
            self.laptopRingModeState = state
        }

        // The controller reports a finished join, also a late one (D3): refresh the truth and rescan.
        instantHotspotController.onNetworkChanged = { [weak self] in
            guard let self else { return }
            self.networkService.refresh()
            self.nearbyWiFiController.refreshAfterCurrentRequest()
        }

        batteryService.onStatusChange = { [weak self] value in
            #if DEBUG
            let percentage = value.percentage.map { "\($0)%" } ?? "unavailable"
            NSLog("%@", "[SystemStatusStore] received battery = \(percentage), charging = \(value.isCharging), pluggedIn = \(value.isPluggedIn)")
            guard self?.debugBatteryOverride == nil else { return }
            #endif
            self?.acceptBatteryStatus(value)
            if self?.batteryTimeTimer != nil { self?.updateBatteryTimeEstimate() }
        }
        networkService.onStatusChange = { [weak self] value in
            #if DEBUG
            guard self?.debugNetworkOverride == nil else { return }
            #endif
            self?.acceptNetworkStatus(value)
            self?.networkSpeedService.setInterface(value.isConnected ? value.interfaceName : nil)
        }
        systemStatsService.onStatsChange = { [weak self] stats in
            self?.systemStats = stats
        }
        networkSpeedService.onSpeedChange = { [weak self] speed in
            self?.networkSpeed = speed
        }
        networkService.onSSIDAuthorizationChange = { [weak self] authorization in
            guard let self else { return }
            self.wifiSSIDAuthorization = authorization
            if authorization == .authorized, self.nearbyWiFiController.hasRequestedScan {
                self.nearbyWiFiController.refreshAfterCurrentRequest()
            }
        }
        audioOutputService.onStatusChange = { [weak self] value in
            #if DEBUG
            guard self?.debugAudioOverride == nil else { return }
            #endif
            self?.latestAudio = value
            self?.applyAudio()
        }
        externalVolume.onChange = { [weak self] in self?.applyAudio() }
        bluetoothService.onStatusChange = { [weak self] value in
            #if DEBUG
            guard self?.debugBluetoothOverride == nil else { return }
            #endif
            guard let self else { return }
            var next = value
            next.connectedDevices = value.isPoweredOn ? self.status.bluetooth.connectedDevices : []
            self.mutate { $0.bluetooth = next }
            if !value.isPoweredOn { self.bluetoothDevices = [] }
        }

        if startServices {
            batteryService.start()
            networkService.start()
            audioOutputService.start()
            externalVolume.start()
            bluetoothService.start()
        }
    }

    /// Publishes the audio status, with the level of an app that controls the default
    /// output (for example TascamVolume) when the device has no volume of its own.
    private func applyAudio() {
        #if DEBUG
        guard debugAudioOverride == nil else { return }
        #endif
        guard var audio = latestAudio else { return }
        if !audio.volume.isSettable, let ext = externalVolume.state(for: audio.defaultOutput?.uid) {
            audio.volume.level = ext.level
            audio.volume.isMuted = ext.muted
        }
        mutate { $0.audio = audio }
    }

    private static let developmentFullChargeDelay: LaptopAdaptiveFullChargeDelay = {
        #if DEBUG
        // TEMPORARY: real-hardware MacBook Adaptive Ring QA. Restore `.default`
        // after the physical full-charge-delay path has been validated.
        return .oneMinute
        #else
        return .default
        #endif
    }()

    private func acceptNetworkStatus(_ value: NetworkStatus) {
        let wasOff = status.network.isWiFiPoweredOn == false
        mutate { $0.network = value }
        if value.isWiFiPoweredOn == false {
            if !wasOff { instantHotspotController.abort() }
        } else if wasOff, value.isWiFiPoweredOn == true, hotspotPanelOpen {
            instantHotspotController.start()
            nearbyWiFiController.refreshAfterCurrentRequest()
        }
        instantHotspotController.networkStatusChanged(isOnHotspot: isOnJoinedHotspot(value))
    }

    /// On the hotspot that was just joined? Another hotspot the Mac was on before must not end the
    /// success mark early, so with a known phone name the SSID has to match too (hidden SSID: 2.3.1 rule).
    private func isOnJoinedHotspot(_ value: NetworkStatus) -> Bool {
        guard value.hotspot == .wifi else { return false }
        guard case let .success(deviceID) = instantHotspotController.state,
              let device = instantHotspotController.devices.first(where: { $0.id == deviceID }),
              let ssid = SSIDValue.normalized(value.ssid) else { return true }
        func key(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        }
        return key(ssid) == key(device.name)
    }

    /// Live details (network speed, battery time estimate) are only sampled while the popover is open.
    func setPopoverActive(_ active: Bool) {
        if active {
            networkSpeedService.start()
            systemStatsService.start()
            startBatteryTimeUpdates()
            volumeKeyInterceptor.onKey = { [weak self] key, isFineStep in
                self?.handleVolumeKey(key, isFineStep: isFineStep) ?? false
            }
            volumeKeyInterceptor.start()
            // Popover opened: fresh Bluetooth row detail, and the Low Power hint lasts one opening.
            lowPowerHint = nil
            bluetoothError = nil
            wifiPowerControlError = nil
            refreshBluetoothDevices()
        } else {
            networkSpeedService.stop()
            systemStatsService.stop()
            stopBatteryTimeUpdates()
            volumeKeyInterceptor.stop()
        }
    }

    /// Applies a hardware volume key while the popover is open, using the
    /// system's 16 steps (64 with Option+Shift). Returns false when the output
    /// cannot be controlled, so the key falls through to macOS.
    private func handleVolumeKey(_ key: VolumeKey, isFineStep: Bool) -> Bool {
        let volume = status.audio.volume
        switch key {
        case .mute:
            guard volume.isMuteSettable else { return false }
            return setMuted(!volume.isMuted)
        case .up, .down:
            guard volume.isSettable, let level = volume.level else { return false }
            let step = isFineStep ? 1.0 / 64 : 1.0 / 16
            let raw = level + (key == .up ? step : -step)
            let target = min(max((raw / step).rounded() * step, 0), 1)
            if key == .up, volume.isMuted, volume.isMuteSettable {
                _ = setMuted(false)
            }
            return setVolume(target)
        }
    }

    private func startBatteryTimeUpdates() {
        guard batteryTimeTimer == nil else { return }
        updateBatteryTimeEstimate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateBatteryTimeEstimate() }
        }
        timer.tolerance = 1
        batteryTimeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopBatteryTimeUpdates() {
        batteryTimeTimer?.invalidate()
        batteryTimeTimer = nil
        batteryTimeEstimate = .unavailable
    }

    private func updateBatteryTimeEstimate() {
        let estimate = batteryService.timeEstimate()
        if estimate != batteryTimeEstimate {
            batteryTimeEstimate = estimate
        }
    }

    func refresh() {
        batteryService.refresh()
        networkService.refresh()
        audioOutputService.refresh()
        bluetoothService.refresh()
        lowPowerHint = nil
        refreshBluetoothDevices()
    }

    func requestWiFiSSIDAccess(trigger: LocationRequestTrigger) {
        networkService.requestSSIDAccess(trigger: trigger)
    }

    func setWiFiPower(_ enabled: Bool) {
        #if DEBUG
        guard debugNetworkOverride == nil else { return }
        #endif

        let result = networkService.setWiFiPower(enabled)
        switch result {
        case .success:
            wifiPowerControlError = nil
            if enabled {
                if hotspotPanelOpen { startHotspotBrowsing() }
            } else {
                instantHotspotController.abort()
            }
        case let .failure(_, message):
            wifiPowerControlError = message
            #if DEBUG
            NSLog("%@", "[NetworkService] Wi-Fi power change failed: \(message)")
            #endif
        case .unavailable:
            wifiPowerControlError = localized("Wi-Fi control unavailable")
        }
    }

    // MARK: Bluetooth

    private var isBluetoothDebugOverridden: Bool {
        #if DEBUG
        return debugBluetoothOverride != nil
        #else
        return false
        #endif
    }

    /// Badge tap: power on or off. IOBluetooth runs off main (it can block on the TCC prompt).
    func toggleBluetoothPower() {
        guard status.bluetooth.isAvailable, !bluetoothPowerPending else { return }
        let target = !status.bluetooth.isPoweredOn
        #if DEBUG
        if var override = debugBluetoothOverride {
            override.isPoweredOn = target
            debugBluetoothOverride = override
            mutate { $0.bluetooth = override }
            return
        }
        #endif
        bluetoothError = nil
        bluetoothPowerPending = true
        bluetoothPowerToken += 1
        let token = bluetoothPowerToken
        let coordinator = bluetoothPowerCoordinator
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = coordinator.setPower(target)
            await self?.finishBluetoothPower(result, token: token)
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.pendingWatchdog)
            self?.finishBluetoothPower(nil, token: token)
        }
    }

    private func finishBluetoothPower(_ result: BluetoothPowerControlResult?, token: Int) {
        guard token == bluetoothPowerToken, bluetoothPowerPending else { return }
        bluetoothPowerPending = false
        bluetoothError = Self.bluetoothPowerError(result)
        bluetoothService.refresh()
        refreshBluetoothDevices()
    }

    /// `nil` result: the watchdog gave up, so the outcome is unknown.
    static func bluetoothPowerError(_ result: BluetoothPowerControlResult?) -> String? {
        switch result {
        case .success: nil
        case .failure: localized("Unable to change Bluetooth power")
        case .unavailable: localized("Bluetooth control unavailable")
        case nil: localized("No answer from Bluetooth")
        }
    }

    /// `ok` is nil when the watchdog gave up.
    static func bluetoothDeviceError(ok: Bool?, wasConnected: Bool) -> String? {
        switch ok {
        case true?: nil
        case false?: localized(wasConnected ? "Unable to Disconnect" : "Unable to Connect")
        case nil: localized("No answer from Bluetooth")
        }
    }

    /// Re-reads the paired devices off main. Skipped while Bluetooth is off or a debug override is set.
    func refreshBluetoothDevices() {
        guard !isBluetoothDebugOverridden else { return }
        guard status.bluetooth.isAvailable, status.bluetooth.isPoweredOn else {
            bluetoothDevices = []
            bluetoothDevicesLoaded = false
            mutate { $0.bluetooth.connectedDevices = [] }
            return
        }
        bluetoothDeviceService.listDevices { [weak self] devices in
            guard let self, self.status.bluetooth.isPoweredOn else { return }
            self.bluetoothDevices = devices
            self.bluetoothDevicesLoaded = true
            let connected = devices.filter(\.isConnected)
            self.mutate { $0.bluetooth.connectedDevices = connected }
        }
    }

    /// Panel opened: observe connect and disconnect events until `stopBluetoothPanel` (D9).
    func startBluetoothPanel() {
        guard !isBluetoothDebugOverridden else { return }
        bluetoothDeviceService.start { [weak self] in
            MainActor.assumeIsolated { self?.refreshBluetoothDevices() }
        }
        refreshBluetoothDevices()
    }

    func stopBluetoothPanel() {
        bluetoothDeviceService.stop()
    }

    /// Row tap in the panel: connect a disconnected device, disconnect a connected one.
    func toggleBluetoothDevice(_ device: BluetoothDeviceSummary) {
        guard !bluetoothDevicePending.contains(device.address), !isBluetoothDebugOverridden else { return }
        bluetoothError = nil
        bluetoothDevicePending.insert(device.address)
        let address = device.address
        let finish: @MainActor (Bool?) -> Void = { [weak self] ok in
            guard let self, self.bluetoothDevicePending.contains(address) else { return }
            self.bluetoothDevicePending.remove(address)
            if let error = Self.bluetoothDeviceError(ok: ok, wasConnected: device.isConnected) { self.bluetoothError = error }
            self.refreshBluetoothDevices()
        }
        if device.isConnected {
            bluetoothDeviceService.disconnect(address: address, completion: finish)
        } else {
            bluetoothDeviceService.connect(address: address, completion: finish)
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.pendingWatchdog)
            if self?.bluetoothDevicePending.contains(address) == true { finish(nil) }
        }
    }

    // MARK: Low Power Mode

    /// Badge tap on the Battery row. The result arrives through the power-state notification
    /// (BatteryService), the controller's own timeout ends the pending state otherwise.
    func toggleLowPowerMode() {
        guard !lowPowerPending else { return }
        #if DEBUG
        if var battery = debugBatteryOverride {
            battery.isLowPowerModeEnabled.toggle()
            debugBatteryOverride = battery
            acceptBatteryStatus(battery)
            return
        }
        #endif
        lowPowerHint = nil
        lowPowerPending = true
        lowPowerController.toggle { [weak self] outcome in
            guard let self else { return }
            self.lowPowerPending = false
            switch outcome {
            case .confirmed:
                break
            case .needsSetup:
                self.lowPowerHint = localized("Set up the Low Power toggle: see README")
            case .timeout, .failure:
                self.lowPowerHint = localized("Unable to change Low Power Mode")
            }
        }
    }

    func scanNearbyWiFiIfNeeded() async {
        requestWiFiSSIDAccess(trigger: .popoverOpened)
        guard !instantHotspotController.isJoining else { return }
        await nearbyWiFiController.scanIfNeeded()
    }

    func refreshNearbyWiFi() async {
        requestWiFiSSIDAccess(trigger: .popoverOpened)
        guard !instantHotspotController.isJoining else { return }
        await nearbyWiFiController.refresh()
    }

    @discardableResult
    func joinNearbyWiFi(_ network: NearbyWiFiNetwork, password: String?) async -> Bool {
        guard !instantHotspotController.isJoining else { return false }
        let joined = await nearbyWiFiController.join(network, password: password)
        guard joined else { return false }
        networkService.refresh()
        await nearbyWiFiController.refresh()
        return true
    }

    /// Click on a secured network: use the password saved from an earlier join, if there is one.
    func joinNearbyWiFiWithSavedPassword(_ network: NearbyWiFiNetwork) async -> SavedPasswordJoinResult {
        guard !instantHotspotController.isJoining else { return .refused }
        let result = await nearbyWiFiController.joinWithSavedPassword(network)
        guard result == .joined else { return result }
        networkService.refresh()
        await nearbyWiFiController.refresh()
        return result
    }

    // MARK: Instant Hotspot

    /// Wi-Fi is known to be off: no phone rows, no browsing.
    var isWiFiKnownOff: Bool {
        (status.network.isWiFiPoweredOn ?? nearbyWiFiController.isWiFiPoweredOn) == false
    }

    private var isNetworkDebugOverridden: Bool {
        #if DEBUG
        return debugNetworkOverride != nil
        #else
        return false
        #endif
    }

    /// Wi-Fi panel opened (AC5): browse for phones until `stopHotspotBrowsing`.
    func startHotspotBrowsing() {
        hotspotPanelOpen = true
        instantHotspotController.clearTransientState()   // an old error line lasts one opening
        guard !isNetworkDebugOverridden, !isWiFiKnownOff else { return }
        instantHotspotController.start()
    }

    func stopHotspotBrowsing() {
        hotspotPanelOpen = false
        instantHotspotController.stop()
    }

    /// Row click: enable the phone's hotspot and join it. One connection change at a time (D10).
    @discardableResult
    func joinHotspot(_ device: InstantHotspotDevice) async -> Bool {
        guard !nearbyWiFiController.isBusy, !isNetworkDebugOverridden else { return false }
        return await instantHotspotController.join(deviceID: device.id)
    }

    var usesAdaptiveRing: Bool {
        deviceContext.ringBehavior == .adaptiveRing || laptopRingModeState.mode == .adaptive
    }

    /// The authoritative 1.3 production presentation policy. Desktop systems
    /// are Adaptive by device policy; MacBooks become Adaptive only when the
    /// existing laptop controller has transitioned out of Battery mode.
    var usesReleasedAdaptiveRing: Bool {
        deviceContext.ringBehavior == .adaptiveRing || laptopRingModeState.mode == .adaptive
    }

    var usesLaptopAdaptiveRing: Bool {
        deviceContext.hasInternalBattery && laptopRingModeState.mode == .adaptive
    }

    @discardableResult
    func setVolume(_ level: Double) -> Bool {
        #if DEBUG
        if var audio = debugAudioOverride {
            guard audio.volume.isSettable else { return false }
            audio.volume.level = min(max(level, 0), 1)
            audio.volume.isMuted = level == 0
            debugAudioOverride = audio
            mutate { $0.audio = audio }
            return true
        }
        #endif
        return audioOutputService.setVolume(level)
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        #if DEBUG
        if var audio = debugAudioOverride {
            guard audio.volume.isMuteSettable else { return false }
            audio.volume.isMuted = muted
            debugAudioOverride = audio
            mutate { $0.audio = audio }
            return true
        }
        #endif
        return audioOutputService.setMuted(muted)
    }

    @discardableResult
    func setDefaultOutput(uid: String) -> Bool {
        #if DEBUG
        if var audio = debugAudioOverride {
            guard let device = audio.selectableOutputs.first(where: { $0.uid == uid }) else {
                return false
            }
            audio.defaultOutput = device
            audio.connectedBluetoothOutputs = audio.selectableOutputs.filter(\.transport.isBluetooth)
            debugAudioOverride = audio
            mutate { $0.audio = audio }
            return true
        }
        #endif
        return audioOutputService.setDefaultOutput(uid: uid)
    }

    @discardableResult
    func setDefaultInput(uid: String) -> Bool {
        audioOutputService.setDefaultInput(uid: uid)
    }

    private func mutate(_ update: (inout SystemStatus) -> Void) {
        let previous = status
        var next = status
        update(&next)
        guard next != previous else { return }

        status = next
        StatusEventDetector.events(from: previous, to: next).forEach(priorityController.present)
    }

    private func acceptBatteryStatus(_ battery: BatteryStatus) {
        laptopRingModeController.update(with: battery)
        mutate { $0.battery = battery }
    }

    #if DEBUG
    func applyDebugBatteryLevel(_ level: DebugBatteryLevel) {
        var battery = debugBatteryOverride ?? status.battery
        battery.percentage = level.rawValue
        battery.isAvailable = true
        battery.isFullyCharged = level.rawValue == 100 && battery.isPluggedIn && !battery.isCharging
        debugBatteryOverride = battery
        acceptBatteryStatus(battery)
    }

    func applyDebugPowerState(_ powerState: DebugPowerState) {
        var battery = debugBatteryOverride ?? status.battery
        if !battery.isAvailable {
            battery = BatteryStatus(
                percentage: 75,
                isCharging: false,
                isPluggedIn: false,
                isFullyCharged: false,
                isAvailable: true
            )
        }
        battery.isCharging = powerState.isCharging
        battery.isPluggedIn = powerState.isPluggedIn
        battery.isFullyCharged = powerState.isFullyCharged
        if powerState.isFullyCharged {
            battery.percentage = 100
        }
        debugBatteryOverride = battery
        acceptBatteryStatus(battery)
    }

    func applyDebugLowPowerMode(_ lowPowerMode: DebugLowPowerMode) {
        var battery = debugBatteryOverride ?? status.battery
        if !battery.isAvailable {
            battery = BatteryStatus(
                percentage: 50,
                isCharging: false,
                isPluggedIn: false,
                isFullyCharged: false,
                isAvailable: true
            )
        }
        battery.isLowPowerModeEnabled = lowPowerMode.isEnabled
        debugBatteryOverride = battery
        acceptBatteryStatus(battery)
    }

    func applyDebugBatteryStatus(_ battery: BatteryStatus) {
        debugBatteryOverride = battery
        acceptBatteryStatus(battery)
    }

    /// Resets the real controller with its synthetic 50% unplugged baseline
    /// while preserving the battery percentage currently visible in the glyph.
    func applyDebugAdaptiveBatteryBaseline() {
        let controllerBattery = BatteryStatus(
            percentage: DebugBatteryLevel.half.rawValue,
            isCharging: false,
            isPluggedIn: false,
            isFullyCharged: false,
            isAvailable: true
        )
        var visibleBattery = debugVisibleAdaptiveBattery()
        visibleBattery.isCharging = false
        visibleBattery.isPluggedIn = false
        visibleBattery.isFullyCharged = false

        debugBatteryOverride = visibleBattery
        mutate { $0.battery = visibleBattery }
        laptopRingModeController.update(with: controllerBattery)
    }

    /// Prepares the real controller's hidden 50% -> 80% session while only
    /// publishing Charging semantics at the glyph's current visible percentage.
    func applyDebugAdaptiveChargingBaseline() {
        let controllerUnplugged = BatteryStatus(
            percentage: DebugBatteryLevel.half.rawValue,
            isCharging: false,
            isPluggedIn: false,
            isFullyCharged: false,
            isAvailable: true
        )
        let controllerCharging = BatteryStatus(
            percentage: DebugBatteryLevel.half.rawValue,
            isCharging: true,
            isPluggedIn: true,
            isFullyCharged: false,
            isAvailable: true
        )
        var visibleCharging = debugVisibleAdaptiveBattery()
        visibleCharging.isCharging = true
        visibleCharging.isPluggedIn = true
        visibleCharging.isFullyCharged = false

        laptopRingModeController.update(with: controllerUnplugged)
        laptopRingModeController.update(with: controllerCharging)
        debugBatteryOverride = visibleCharging
        mutate { $0.battery = visibleCharging }
    }

    /// Crosses the prepared session target in the real controller while the
    /// menu-bar glyph keeps its stable Charging baseline until mode changes.
    func reachDebugAdaptiveTarget() {
        guard var battery = debugBatteryOverride,
              battery.isCharging,
              battery.isPluggedIn,
              let target = laptopRingModeState.targetPercentage
        else { return }
        battery.percentage = target
        laptopRingModeController.update(with: battery)
    }

    private func debugVisibleAdaptiveBattery() -> BatteryStatus {
        var battery = debugBatteryOverride ?? status.battery
        if !battery.isAvailable || battery.percentage == nil {
            battery.percentage = DebugBatteryLevel.half.rawValue
            battery.isAvailable = true
        }
        return battery
    }

    func applyDebugNetworkState(_ networkState: DebugNetworkState) {
        debugNetworkOverride = networkState.status
        mutate { $0.network = networkState.status }
    }

    func applyDebugVolumeState(_ volumeState: DebugVolumeState) {
        var audio = debugAudioOverride ?? status.audio
        audio.isAvailable = true
        audio.volume = volumeState.status
        if audio.defaultOutput == nil {
            audio.defaultOutput = DebugAudioDeviceState.builtIn.status.defaultOutput
        }
        debugAudioOverride = audio
        mutate { $0.audio = audio }
    }

    func applyDebugAudioDeviceState(_ deviceState: DebugAudioDeviceState) {
        let audio = deviceState.status
        if deviceState != .builtIn {
            let baseline = DebugAudioDeviceState.builtIn.status
            debugAudioOverride = baseline
            mutate { $0.audio = baseline }
        }
        debugAudioOverride = audio
        mutate { $0.audio = audio }
    }

    func applyDebugBluetoothState(_ bluetoothState: DebugBluetoothState) {
        debugBluetoothOverride = bluetoothState.status
        mutate { $0.bluetooth = bluetoothState.status }
    }

    func restoreLiveStatus() {
        debugBatteryOverride = nil
        debugNetworkOverride = nil
        debugAudioOverride = nil
        debugBluetoothOverride = nil
        priorityController.returnToNormal()
        refresh()
    }

    func applyMarketingCaptureState(_ identifier: String) {
        var battery = BatteryStatus(
            percentage: 75,
            isCharging: false,
            isPluggedIn: false,
            isFullyCharged: false,
            isAvailable: true
        )
        var network = NetworkStatus(
            isAvailable: true,
            isConnected: true,
            transport: .wifi,
            interfaceName: "en0",
            isWiFiPoweredOn: true,
            ssid: "Wi-Fi Network",
            rssi: -42
        )
        let outputDevice = AudioDeviceStatus(
            uid: "marketing-built-in-output",
            name: "MacBook Speakers",
            transport: .builtIn,
            isAlive: true
        )
        var audio = AudioStatus(
            isAvailable: true,
            defaultOutput: outputDevice,
            volume: OutputVolumeStatus(level: 0.75, isMuted: false, isSettable: true, isMuteSettable: true),
            connectedBluetoothOutputs: [],
            availableOutputs: [outputDevice]
        )
        var bluetooth = BluetoothStatus(isAvailable: true, isPoweredOn: true)

        switch identifier {
        case "battery100":
            battery.percentage = 100
        case "battery50":
            battery.percentage = 50
        case "lowBattery":
            battery.percentage = 8
        case "charging":
            battery.percentage = 60
            battery.isCharging = true
            battery.isPluggedIn = true
        case "wifiDisconnected":
            network.isConnected = false
            network.ssid = nil
            network.rssi = nil
        case "ethernet":
            network = DebugNetworkState.ethernet.status
        case "bluetoothOff":
            bluetooth.isPoweredOn = false
        case "volumeMuted":
            audio.volume = OutputVolumeStatus(level: 0, isMuted: true, isSettable: true)
        case "airpodsConnected":
            let airPods = DebugAudioDeviceState.airPods.status.defaultOutput!
            audio.connectedBluetoothOutputs = [airPods]
            audio.availableOutputs = [outputDevice, airPods]
        case "hero", "bluetoothOn":
            break
        default:
            return
        }

        debugBatteryOverride = battery
        debugNetworkOverride = network
        debugAudioOverride = audio
        debugBluetoothOverride = bluetooth
        priorityController.returnToNormal()
        laptopRingModeController.update(with: battery)
        mutate {
            $0.battery = battery
            $0.network = network
            $0.audio = audio
            $0.bluetooth = bluetooth
        }

        if identifier == "airpodsConnected" {
            if let airPods = audio.connectedBluetoothOutputs.first {
                priorityController.present(
                    StatusEvent(kind: .audioDeviceConnected(airPods), priority: .informational, duration: 30)
                )
            }
        }
    }
    #endif
}
