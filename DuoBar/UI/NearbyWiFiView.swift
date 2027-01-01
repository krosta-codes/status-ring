import SwiftUI

/// Fills the whole popover panel, like the Wi-Fi detail view in Control Center.
struct NearbyWiFiPanelView: View {
    let statusStore: SystemStatusStore
    let wifiPowerToggle: AnyView?
    let onBack: () -> Void
    let onOpenSettings: () -> Void

    @ObservedObject private var controller: NearbyWiFiController
    @ObservedObject private var hotspotController: InstantHotspotController
    @State private var passwordNetwork: NearbyWiFiNetwork?
    @State private var password = ""

    init(
        statusStore: SystemStatusStore,
        wifiPowerToggle: AnyView?,
        onBack: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.statusStore = statusStore
        self.wifiPowerToggle = wifiPowerToggle
        self.onBack = onBack
        self.onOpenSettings = onOpenSettings
        controller = statusStore.nearbyWiFiController
        hotspotController = statusStore.instantHotspotController
    }

    var body: some View {
        let split = sections
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(localized("Back"))

                Text(localized("Wi-Fi"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .panelTitle()

                if controller.state == .scanning {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Scanning…"))
                }

                Spacer()

                Button {
                    Task { await statusStore.refreshNearbyWiFi() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controller.isBusy || hotspotController.isJoining || statusStore.isWiFiKnownOff)
                .accessibilityLabel(localized("Refresh"))

                if let wifiPowerToggle { wifiPowerToggle }
            }

            if !split.hotspots.isEmpty || hotspotFailure != nil {
                sectionHeader(localized("Personal Hotspot"))
                hotspotRows(split.hotspots)
            }

            if statusStore.wifiPowerControlError != nil {
                Text(localized("Unable to change Wi-Fi power"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }

            sectionHeader(localized("Nearby Networks"))

            content(nearby: split.nearby)
                .frame(maxHeight: .infinity, alignment: .top)

            Divider()

            Button(action: onOpenSettings) {
                Text(localized("Network Settings…"))
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .task {
            await statusStore.scanNearbyWiFiIfNeeded()
        }
        .onAppear { statusStore.startHotspotBrowsing() }
        .onDisappear { statusStore.stopHotspotBrowsing() }
        .sheet(item: $passwordNetwork, onDismiss: clearPassword) { network in
            WiFiPasswordView(
                network: network,
                isJoining: controller.isBusy,
                errorMessage: joinError,
                password: $password,
                onCancel: {
                    passwordNetwork = nil
                },
                onJoin: {
                    let submittedPassword = password
                    password = ""
                    Task {
                        let joined = await statusStore.joinNearbyWiFi(network, password: submittedPassword)
                        if joined {
                            passwordNetwork = nil
                        }
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func content(nearby: [NearbyWiFiNetwork]) -> some View {
        switch NearbyWiFiContent.resolve(
            wifiKnownOff: statusStore.isWiFiKnownOff,
            hasCurrentScan: controller.hasCurrentScan,
            state: controller.state,
            isEmpty: controller.networks.isEmpty,
            authorization: statusStore.wifiSSIDAuthorization
        ) {
        case .off:
            message(localized("Wi-Fi is Off"), symbol: "wifi.slash")
        case .loading:
            message(localized("Scanning…"), symbol: "wifi")
        case .failure(let error):
            message(error, symbol: "exclamationmark.triangle")
        case .noLocationAccess:
            VStack(spacing: 8) {
                message(
                    localized("Location access is needed to show Wi-Fi network names."),
                    symbol: "location.slash"
                )
                Button(localized("Open System Settings…")) {
                    _ = SystemSettingsOpener.open(.locationServices)
                }
                .controlSize(.small)
            }
        case .empty:
            message(localized("No Networks Found"), symbol: "wifi.slash")
        case .list:
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(nearby) { network in
                        networkButton(network)
                    }
                }
            }

            if case let .failure(error) = controller.state {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 76)
    }

    private var sections: (hotspots: [HotspotRow], nearby: [NearbyWiFiNetwork]) {
        let network = statusStore.status.network
        if statusStore.isWiFiKnownOff { return ([], controller.networks) }
        return HotspotSections.build(
            networks: controller.networks,
            devices: hotspotController.devices,
            currentIsHotspot: network.hotspot == .wifi,
            currentSSID: network.ssid
        )
    }

    private var hotspotFailure: String? {
        guard !statusStore.isWiFiKnownOff, case let .failure(message) = hotspotController.state else { return nil }
        return message
    }

    /// Outside the scroll view of the nearby list, so the popover height stays fixed. From the fourth
    /// row on a short scroll area of three rows keeps the nearby list and the bottom button visible.
    @ViewBuilder
    private func hotspotRows(_ rows: [HotspotRow]) -> some View {
        let list = VStack(spacing: 2) {
            ForEach(rows) { row in
                hotspotRow(row)
            }
        }
        if rows.count > 3 {
            ScrollView { list }
                .frame(maxHeight: 3 * 30 + 2 * 2)
        } else {
            list
        }
        if let hotspotFailure {
            Text(hotspotFailure)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
        }
    }

    @ViewBuilder
    private func hotspotRow(_ row: HotspotRow) -> some View {
        if let device = row.device {
            hotspotDeviceButton(row, device: device)
        } else if let network = row.network {
            // Joined hotspot without a listed phone: the 2.3.1 look.
            networkButton(network, isHotspot: true)
        }
    }

    private func hotspotDeviceButton(_ row: HotspotRow, device: InstantHotspotDevice) -> some View {
        let state = hotspotController.state
        let isJoining = state == .joining(deviceID: device.id)
        let showsCheckmark = row.isCurrent || state == .success(deviceID: device.id)
        return Button {
            guard !row.isCurrent else { return }
            hotspotController.clearTransientState()
            Task { await statusStore.joinHotspot(device) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "personalhotspot")
                    .foregroundStyle(row.isCurrent ? Color.accentColor : Color.primary)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                Text(device.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(device.name)

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    if let bars = device.bars {
                        Image(systemName: "cellularbars", variableValue: Double(bars) / 4)
                    }
                    if let label = device.networkLabel {
                        Text(label)
                    }
                    if let battery = device.battery {
                        Image(systemName: Self.batterySymbolName(for: battery))
                        Text(localized("%d%%", battery))
                    }
                }
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)

                if showsCheckmark {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                } else if isJoining {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Joining…"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.primary.opacity(row.isCurrent ? 0.09 : 0))
        )
        .disabled(hotspotController.isJoining || controller.isBusy)
        .accessibilityLabel(device.name)
        .accessibilityValue(Self.hotspotAccessibilityValue(device, isCurrent: row.isCurrent))
        .accessibilityHint(row.isCurrent ? localized("Current Network") : localized("Join network"))
    }

    /// Names that exist on macOS 13 (the "percent" variants need macOS 14).
    static func batterySymbolName(for percent: Int) -> String {
        switch percent {
        case ..<13: "battery.0"
        case ..<38: "battery.25"
        case ..<63: "battery.50"
        case ..<88: "battery.75"
        default: "battery.100"
        }
    }

    static func hotspotAccessibilityValue(_ device: InstantHotspotDevice, isCurrent: Bool) -> String {
        var parts: [String] = []
        if isCurrent { parts.append(localized("Current Network")) }
        if let label = device.networkLabel { parts.append(label) }
        if let bars = device.bars { parts.append(localized("%d of 4 bars", bars)) }
        if let battery = device.battery { parts.append(localized("battery %d percent", battery)) }
        return parts.joined(separator: ", ")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }

    private func networkButton(_ network: NearbyWiFiNetwork, isHotspot: Bool = false) -> some View {
        Button {
            select(network)
        } label: {
            HStack(spacing: 8) {
                Group {
                    if isHotspot {
                        // System Settings and the Wi-Fi menu show the chain link, not signal bars.
                        Image(systemName: "personalhotspot")
                    } else {
                        Image(systemName: network.signalSymbolName, variableValue: network.signalSymbolVariableValue)
                    }
                }
                    .foregroundStyle(network.isCurrent ? Color.accentColor : Color.primary)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                Text(network.ssid)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(network.ssid)

                Spacer(minLength: 8)

                if network.security != .open {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(localized("Secured network"))
                }

                if network.isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityLabel(localized("Current Network"))
                } else if isJoining(network) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Joining…"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.primary.opacity(network.isCurrent ? 0.09 : 0))
        )
        .disabled(controller.isBusy || hotspotController.isJoining)
        .accessibilityLabel(network.ssid)
        .accessibilityValue(accessibilityValue(for: network))
        .accessibilityHint(network.isCurrent ? localized("Current Network") : localized("Join network"))
    }

    private func select(_ network: NearbyWiFiNetwork) {
        guard !network.isCurrent else { return }
        controller.clearTransientState()

        switch network.security {
        case .open:
            Task { _ = await statusStore.joinNearbyWiFi(network, password: nil) }
        case .personal:
            password = ""
            Task {
                if await statusStore.joinNearbyWiFiWithSavedPassword(network) == .needsPassword {
                    passwordNetwork = network
                }
            }
        case .enterprise, .unsupported:
            onOpenSettings()
        }
    }

    private func isJoining(_ network: NearbyWiFiNetwork) -> Bool {
        controller.state == .joining(networkID: network.id)
    }

    private var joinError: String? {
        guard case let .failure(message) = controller.state else { return nil }
        return message
    }

    private func accessibilityValue(for network: NearbyWiFiNetwork) -> String {
        let strength: String
        switch network.signalLevel {
        case .strong: strength = localized("Strong signal")
        case .medium: strength = localized("Medium signal")
        case .weak: strength = localized("Weak signal")
        case .disconnected, .disabled, .unavailable: strength = localized("Signal unavailable")
        }
        return network.isCurrent
            ? "\(localized("Current Network")), \(strength)"
            : strength
    }

    private func clearPassword() {
        password = ""
        controller.clearTransientState()
    }
}

private struct WiFiPasswordView: View {
    let network: NearbyWiFiNetwork
    let isJoining: Bool
    let errorMessage: String?
    @Binding var password: String
    let onCancel: () -> Void
    let onJoin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(network.ssid)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .lineLimit(1)

            SecureField(localized("Password"), text: $password)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(localized("Password"))
                .onSubmit {
                    if canJoin { onJoin() }
                }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Button(localized("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isJoining)
                Spacer()
                Button(localized("Join"), action: onJoin)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canJoin)
                if isJoining {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(localized("Joining…"))
                }
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var canJoin: Bool {
        !isJoining && !password.isEmpty
    }
}
