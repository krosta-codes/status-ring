@preconcurrency import CoreWLAN
import Foundation

final class CoreWLANNearbyWiFiProvider: @unchecked Sendable, NearbyWiFiProviding, HotspotNetworkJoining {
    private let client: CWWiFiClient
    private let queue = DispatchQueue(label: "com.jurek.statusring.nearby-wifi", qos: .userInitiated)
    private var scannedNetworksByID: [String: CWNetwork] = [:]

    init(client: CWWiFiClient = .shared()) {
        self.client = client
    }

    func scan() async throws -> NearbyWiFiScanResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard let interface = client.interface() else {
                        throw NearbyWiFiProviderError.interfaceUnavailable
                    }
                    guard interface.powerOn() else {
                        scannedNetworksByID = [:]
                        continuation.resume(returning: NearbyWiFiScanResult(
                            isWiFiPoweredOn: false,
                            networks: []
                        ))
                        return
                    }

                    let currentSSID = SSIDValue.normalized(interface.ssid())
                    let currentBSSID = interface.bssid()?.lowercased()
                    let currentSecurity = interface.security()
                    let scanned = try interface.scanForNetworks(withName: nil)
                    var retained: [String: CWNetwork] = [:]
                    let candidates = scanned.compactMap { network -> NearbyWiFiScanCandidate? in
                        guard let ssid = SSIDValue.normalized(network.ssid) else { return nil }
                        let bssid = network.bssid?.lowercased()
                        let security = Self.security(for: network)
                        let id = Self.identifier(ssid: ssid, bssid: bssid, security: security)
                        retained[id] = network
                        return NearbyWiFiScanCandidate(
                            id: id,
                            ssid: ssid,
                            bssid: bssid,
                            rssi: network.rssiValue,
                            channelNumber: network.wlanChannel?.channelNumber,
                            security: security,
                            isCurrent: currentBSSID != nil
                                ? bssid == currentBSSID
                                : ssid == currentSSID && network.supportsSecurity(currentSecurity)
                        )
                    }
                    scannedNetworksByID = retained
                    continuation.resume(returning: NearbyWiFiScanResult(
                        isWiFiPoweredOn: true,
                        networks: candidates
                    ))
                } catch let error as NearbyWiFiProviderError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: NearbyWiFiProviderError.scanFailed)
                }
            }
        }
    }

    func associate(networkID: String, password: String?) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard let interface = client.interface() else {
                        throw NearbyWiFiProviderError.interfaceUnavailable
                    }
                    guard interface.powerOn() else {
                        throw NearbyWiFiProviderError.wifiOff
                    }
                    guard let network = scannedNetworksByID[networkID] else {
                        throw NearbyWiFiProviderError.networkUnavailable
                    }
                    let security = Self.security(for: network)
                    guard security.supportsDirectAssociation else {
                        throw NearbyWiFiProviderError.associationUnsupported
                    }
                    try interface.associate(
                        to: network,
                        password: security.requiresPassword ? password : nil
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Scans and joins on the same serial queue as `scan` and `associate`, so they never overlap.
    func join(ssid: String, password: String) async throws {
        let flag = HotspotJoinCancelFlag()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    do {
                        guard let interface = client.interface(), interface.powerOn() else {
                            throw InstantHotspotError.joinFailed
                        }
                        let attempt = HotspotJoinAttempt<CWNetwork>(
                            scan: {
                                let found = try interface.scanForNetworks(withName: ssid)
                                return found.max(by: { $0.rssiValue < $1.rssiValue })
                            },
                            associate: { try interface.associate(to: $0, password: password) },
                            wait: { flag.wait($0) },
                            isCancelled: { flag.isCancelled }
                        )
                        try attempt.run()
                        continuation.resume()
                    } catch let error as InstantHotspotError {
                        continuation.resume(throwing: error)
                    } catch {
                        continuation.resume(throwing: InstantHotspotError.joinFailed)
                    }
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    private static func identifier(
        ssid: String,
        bssid: String?,
        security: NearbyWiFiSecurity
    ) -> String {
        "\(ssid)|\(security.rawValue)|\(bssid ?? "unknown")"
    }

    private static func security(for network: CWNetwork) -> NearbyWiFiSecurity {
        if network.supportsSecurity(.none) { return .open }

        let enterprise: [CWSecurity] = [
            .dynamicWEP, .wpaEnterprise, .wpaEnterpriseMixed,
            .wpa2Enterprise, .enterprise, .wpa3Enterprise
        ]
        if enterprise.contains(where: network.supportsSecurity) { return .enterprise }

        let personal: [CWSecurity] = [
            .WEP, .wpaPersonal, .wpaPersonalMixed, .wpa2Personal,
            .personal, .wpa3Personal, .wpa3Transition
        ]
        if personal.contains(where: network.supportsSecurity) { return .personal }

        return .unsupported
    }
}

/// Cancel flag with an interruptible wait: no repeating timer, a cancel ends the wait at once.
final class HotspotJoinCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private let semaphore = DispatchSemaphore(value: 0)

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        let first = !cancelled
        cancelled = true
        lock.unlock()
        if first { semaphore.signal() }
    }

    func wait(_ seconds: TimeInterval) {
        guard !isCancelled else { return }
        _ = semaphore.wait(timeout: .now() + seconds)
    }
}

/// Retry and cancel logic of a hotspot join, free of CoreWLAN so it can be tested.
/// `scan` returns the strongest matching network, nil when none is visible; a throw counts as a failed attempt.
struct HotspotJoinAttempt<Network> {
    /// macOS answers an app's scan from its cache when the last live scan is less than 10 s old, and the
    /// panel scans when it opens. The attempts must span more than that, or no scan ever sees the new hotspot.
    var attempts = 10
    var delay: TimeInterval = 2
    let scan: () throws -> Network?
    let associate: (Network) throws -> Void
    let wait: (TimeInterval) -> Void
    let isCancelled: () -> Bool

    func run() throws {
        for index in 1...attempts {
            if isCancelled() { throw InstantHotspotError.cancelled }
            if let network = (try? scan()) ?? nil {
                if isCancelled() { throw InstantHotspotError.cancelled }
                do { try associate(network) } catch { throw InstantHotspotError.joinFailed }
                return
            }
            if index < attempts {
                wait(delay)
                if isCancelled() { throw InstantHotspotError.cancelled }
            }
        }
        throw InstantHotspotError.networkNotFound
    }
}
