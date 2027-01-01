import Combine
import Foundation

enum NearbyWiFiSecurity: String, CaseIterable, Sendable {
    case open
    case personal
    case enterprise
    case unsupported

    var requiresPassword: Bool { self == .personal }

    var supportsDirectAssociation: Bool {
        self == .open || self == .personal
    }
}

struct NearbyWiFiScanCandidate: Equatable, Sendable {
    let id: String
    let ssid: String
    let bssid: String?
    let rssi: Int
    let channelNumber: Int?
    let security: NearbyWiFiSecurity
    let isCurrent: Bool
}

struct NearbyWiFiNetwork: Identifiable, Equatable, Sendable {
    let id: String
    let ssid: String
    let rssi: Int
    let security: NearbyWiFiSecurity
    let isCurrent: Bool

    var signalLevel: WiFiSignalLevel {
        if rssi >= -67 { return .strong }
        if rssi >= -75 { return .medium }
        return .weak
    }

    var signalSymbolName: String {
        switch signalLevel {
        case .strong: "wifi"
        case .medium: "wifi"
        case .weak: "wifi"
        case .disconnected, .disabled, .unavailable: "wifi"
        }
    }

    var signalSymbolVariableValue: Double {
        signalLevel.symbolVariableValue ?? 0.5
    }
}

enum NearbyWiFiListBuilder {
    static func makeNetworks(from candidates: [NearbyWiFiScanCandidate]) -> [NearbyWiFiNetwork] {
        var preferredByIdentity: [String: NearbyWiFiScanCandidate] = [:]

        for candidate in candidates {
            guard let ssid = SSIDValue.normalized(candidate.ssid) else { continue }
            let normalized = NearbyWiFiScanCandidate(
                id: candidate.id,
                ssid: ssid,
                bssid: candidate.bssid,
                rssi: candidate.rssi,
                channelNumber: candidate.channelNumber,
                security: candidate.security,
                isCurrent: candidate.isCurrent
            )
            let identity = "\(ssid)|\(candidate.security.rawValue)"

            if let existing = preferredByIdentity[identity] {
                if shouldPrefer(normalized, over: existing) {
                    preferredByIdentity[identity] = normalized
                }
            } else {
                preferredByIdentity[identity] = normalized
            }
        }

        return preferredByIdentity.values
            .map {
                NearbyWiFiNetwork(
                    id: $0.id,
                    ssid: $0.ssid,
                    rssi: $0.rssi,
                    security: $0.security,
                    isCurrent: $0.isCurrent
                )
            }
            .sorted(by: sortBefore)
    }

    private static func shouldPrefer(
        _ candidate: NearbyWiFiScanCandidate,
        over existing: NearbyWiFiScanCandidate
    ) -> Bool {
        if candidate.isCurrent != existing.isCurrent { return candidate.isCurrent }
        if candidate.rssi != existing.rssi { return candidate.rssi > existing.rssi }
        return candidate.id.localizedStandardCompare(existing.id) == .orderedAscending
    }

    private static func sortBefore(_ lhs: NearbyWiFiNetwork, _ rhs: NearbyWiFiNetwork) -> Bool {
        if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
        if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
        let nameOrder = lhs.ssid.localizedCaseInsensitiveCompare(rhs.ssid)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
    }
}

/// Splits the list like the macOS Wi-Fi menu: a joined Personal Hotspot gets its own section
/// above the nearby networks instead of a signal-bar row among them.
enum NearbyWiFiSections {
    static func split(
        _ networks: [NearbyWiFiNetwork],
        currentIsHotspot: Bool
    ) -> (hotspot: NearbyWiFiNetwork?, nearby: [NearbyWiFiNetwork]) {
        guard currentIsHotspot, let current = networks.first(where: \.isCurrent) else {
            return (nil, networks)
        }
        return (current, networks.filter { $0.id != current.id })
    }
}

struct NearbyWiFiScanResult: Equatable, Sendable {
    let isWiFiPoweredOn: Bool
    let networks: [NearbyWiFiScanCandidate]
}

protocol NearbyWiFiProviding: Sendable {
    func scan() async throws -> NearbyWiFiScanResult
    func associate(networkID: String, password: String?) async throws
}

/// Passwords the user typed for a join that worked. Calls may block shortly, so use them off main.
protocol WiFiPasswordStoring: Sendable {
    func password(forSSID ssid: String) -> String?
    func save(_ password: String, forSSID ssid: String)
    func forget(ssid: String)
}

/// Passwords macOS saved itself. Reading one opens a macOS approval window and blocks until it is answered.
protocol SystemWiFiPasswordReading: Sendable {
    func isKnown(ssid: String) -> Bool
    func password(forSSID ssid: String) -> String?
}

enum SavedPasswordJoinResult: Equatable, Sendable {
    /// Nothing saved, or the join with the saved password failed: ask the user.
    case needsPassword
    case joined
    /// Another request is running, nothing happened.
    case refused
}

enum NearbyWiFiState: Equatable, Sendable {
    case idle
    case scanning
    case joining(networkID: String)
    case success(networkID: String)
    case failure(message: String)
}

@MainActor
final class NearbyWiFiController: ObservableObject {
    @Published private(set) var networks: [NearbyWiFiNetwork] = []
    @Published private(set) var state: NearbyWiFiState = .idle
    @Published private(set) var isWiFiPoweredOn: Bool?
    private(set) var hasRequestedScan = false

    private let provider: any NearbyWiFiProviding
    private let passwordStore: (any WiFiPasswordStoring)?
    private let systemPasswords: (any SystemWiFiPasswordReading)?
    /// Asked once per network until the app restarts, or declining would ask again on every click.
    private var askedSystemFor: Set<String> = []
    private let cacheDuration: TimeInterval
    private let now: () -> Date
    private var lastSuccessfulScanDate: Date?
    private var requestGeneration: UInt = 0
    private var refreshIsPending = false

    init(
        provider: any NearbyWiFiProviding,
        passwordStore: (any WiFiPasswordStoring)? = nil,
        systemPasswords: (any SystemWiFiPasswordReading)? = nil,
        cacheDuration: TimeInterval = 15,
        now: @escaping () -> Date = Date.init
    ) {
        self.provider = provider
        self.passwordStore = passwordStore
        self.systemPasswords = systemPasswords
        self.cacheDuration = cacheDuration
        self.now = now
    }

    /// A scan has run with Wi-Fi on, so an empty list really means "nothing found".
    var hasCurrentScan: Bool { lastSuccessfulScanDate != nil && isWiFiPoweredOn == true }

    var isBusy: Bool {
        switch state {
        case .scanning, .joining: true
        case .idle, .success, .failure: false
        }
    }

    func scanIfNeeded() async {
        if let lastSuccessfulScanDate,
           now().timeIntervalSince(lastSuccessfulScanDate) < cacheDuration,
           !networks.isEmpty {
            return
        }
        await scan(force: false)
    }

    func refresh() async {
        refreshIsPending = false
        await scan(force: true)
    }

    func refreshAfterCurrentRequest() {
        guard isBusy else {
            Task { @MainActor in await refresh() }
            return
        }
        refreshIsPending = true
    }

    func scan(force: Bool) async {
        guard !isBusy else { return }
        if !force,
           let lastSuccessfulScanDate,
           now().timeIntervalSince(lastSuccessfulScanDate) < cacheDuration,
           !networks.isEmpty {
            return
        }

        hasRequestedScan = true
        requestGeneration &+= 1
        let generation = requestGeneration
        state = .scanning

        do {
            let result = try await provider.scan()
            guard generation == requestGeneration else { return }
            isWiFiPoweredOn = result.isWiFiPoweredOn
            networks = result.isWiFiPoweredOn
                ? NearbyWiFiListBuilder.makeNetworks(from: result.networks)
                : []
            lastSuccessfulScanDate = now()
            state = .idle
        } catch {
            guard generation == requestGeneration else { return }
            state = .failure(message: Self.userFacingMessage(for: error))
        }
        await performPendingRefreshIfNeeded()
    }

    @discardableResult
    func join(_ network: NearbyWiFiNetwork, password: String?) async -> Bool {
        guard !network.isCurrent else { return true }
        guard network.security.supportsDirectAssociation else { return false }
        guard !isBusy else { return false }

        requestGeneration &+= 1
        state = .joining(networkID: network.id)
        let joined = await associate(network, password: password, usesSavedPassword: false)
        if joined, network.security.requiresPassword, let password, let passwordStore {
            let ssid = network.ssid
            await Task.detached { passwordStore.save(password, forSSID: ssid) }.value
        }
        return joined
    }

    /// Joins with the password saved from an earlier join. The state is `joining` from the first moment,
    /// so a second click during the keychain read is refused.
    func joinWithSavedPassword(_ network: NearbyWiFiNetwork) async -> SavedPasswordJoinResult {
        guard !isBusy, !network.isCurrent else { return .refused }
        guard network.security.requiresPassword, let passwordStore else { return .needsPassword }

        requestGeneration &+= 1
        let generation = requestGeneration
        state = .joining(networkID: network.id)
        let ssid = network.ssid
        let saved = await Task.detached { passwordStore.password(forSSID: ssid) }.value
        guard generation == requestGeneration else { return .refused }
        if let saved {
            return await associate(network, password: saved, usesSavedPassword: true) ? .joined : .needsPassword
        }

        // Nothing of our own: ask macOS, which shows its approval window. Only useful with a store to keep the answer.
        if let systemPasswords, askedSystemFor.insert(ssid).inserted {
            let imported = await Task.detached {
                systemPasswords.isKnown(ssid: ssid) ? systemPasswords.password(forSSID: ssid) : nil
            }.value
            guard generation == requestGeneration else { return .refused }
            if let imported {
                guard await associate(network, password: imported, usesSavedPassword: false) else { return .needsPassword }
                await Task.detached { passwordStore.save(imported, forSSID: ssid) }.value
                askedSystemFor.remove(ssid)
                return .joined
            }
        }
        state = .idle
        return .needsPassword
    }

    /// The caller has set `joining` and a new generation.
    private func associate(_ network: NearbyWiFiNetwork, password: String?, usesSavedPassword: Bool) async -> Bool {
        let generation = requestGeneration
        do {
            try await provider.associate(
                networkID: network.id,
                password: network.security.requiresPassword ? password : nil
            )
            guard generation == requestGeneration else { return false }
            state = .success(networkID: network.id)
            return true
        } catch {
            if usesSavedPassword, Self.isPasswordError(error), let passwordStore {
                let ssid = network.ssid
                await Task.detached { passwordStore.forget(ssid: ssid) }.value
            }
            guard generation == requestGeneration else { return false }
            state = .failure(message: usesSavedPassword && Self.isPasswordError(error)
                ? localized("Saved password did not work")
                : localized("Unable to Join"))
            await performPendingRefreshIfNeeded()
            return false
        }
    }

    /// CoreWLAN: challenge failure, key rejected by the access point. A handshake timeout (-3925) is not
    /// proof of a wrong password: weak signal causes it too, so the saved password stays.
    private static func isPasswordError(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "com.apple.coreWLAN.error" && [-3912, -3924].contains(error.code)
    }

    func invalidatePendingRequests() {
        requestGeneration &+= 1
        if isBusy { state = .idle }
    }

    func clearTransientState() {
        switch state {
        case .success, .failure: state = .idle
        case .idle, .scanning, .joining: break
        }
    }

    private static func userFacingMessage(for error: Error) -> String {
        if let error = error as? NearbyWiFiProviderError {
            switch error {
            case .wifiOff: return localized("Wi-Fi is Off")
            case .interfaceUnavailable: return localized("Wi-Fi unavailable")
            case .networkUnavailable, .associationUnsupported: return localized("Open Wi-Fi Settings")
            case .scanFailed: return localized("Unable to Scan")
            }
        }
        return localized("Unable to Scan")
    }

    private func performPendingRefreshIfNeeded() async {
        guard refreshIsPending else { return }
        refreshIsPending = false
        await scan(force: true)
    }
}

enum NearbyWiFiProviderError: Error, Equatable, Sendable {
    case wifiOff
    case interfaceUnavailable
    case networkUnavailable
    case associationUnsupported
    case scanFailed
}
