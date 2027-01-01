/// What the Wi-Fi panel shows. "No networks" is only claimed after a scan that ran.
enum NearbyWiFiContent: Equatable {
    case off
    case loading
    case failure(String)
    case noLocationAccess
    case empty
    case list

    static func resolve(
        wifiKnownOff: Bool,
        hasCurrentScan: Bool,
        state: NearbyWiFiState,
        isEmpty: Bool,
        authorization: SSIDAuthorizationState
    ) -> NearbyWiFiContent {
        if wifiKnownOff { return .off }
        if !isEmpty { return .list }
        if state == .scanning { return .loading }
        if case let .failure(message) = state { return .failure(message) }
        // Without Location access macOS hides every network name, so the list comes back empty.
        if authorization != .authorized { return .noLocationAccess }
        return hasCurrentScan ? .empty : .loading
    }
}
