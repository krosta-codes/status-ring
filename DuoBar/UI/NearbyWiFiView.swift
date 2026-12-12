import SwiftUI

/// Fills the whole popover panel, like the Wi-Fi detail view in Control Center.
struct NearbyWiFiPanelView: View {
    let statusStore: SystemStatusStore
    let wifiPowerToggle: AnyView?
    let onBack: () -> Void
    let onOpenSettings: () -> Void

    @ObservedObject private var controller: NearbyWiFiController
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
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                .disabled(controller.isBusy || controller.isWiFiPoweredOn == false)
                .accessibilityLabel(localized("Refresh"))

                if let wifiPowerToggle { wifiPowerToggle }
            }

            if let hotspot = sections.hotspot {
                sectionHeader(localized("Personal Hotspot"))
                networkButton(hotspot, isHotspot: true)
            }

            sectionHeader(localized("Nearby Networks"))

            content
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
    private var content: some View {
        if controller.isWiFiPoweredOn == false {
            message(localized("Wi-Fi is Off"), symbol: "wifi.slash")
        } else if controller.state == .scanning && controller.networks.isEmpty {
            message(localized("Scanning…"), symbol: "wifi")
        } else if case let .failure(error) = controller.state, controller.networks.isEmpty {
            message(error, symbol: "exclamationmark.triangle")
        } else if controller.networks.isEmpty {
            VStack(spacing: 8) {
                if locationAccessIsRestricted {
                    message(
                        localized("Location access is needed to show Wi-Fi network names."),
                        symbol: "location.slash"
                    )
                    Button(localized("Open System Settings…")) {
                        _ = SystemSettingsOpener.open(.privacy)
                    }
                    .controlSize(.small)
                } else {
                    message(localized("No Networks Found"), symbol: "wifi.slash")
                }
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(sections.nearby) { network in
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

    private var sections: (hotspot: NearbyWiFiNetwork?, nearby: [NearbyWiFiNetwork]) {
        NearbyWiFiSections.split(
            controller.networks,
            currentIsHotspot: statusStore.status.network.hotspot == .wifi
        )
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
        .disabled(controller.isBusy)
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
            passwordNetwork = network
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

    private var locationAccessIsRestricted: Bool {
        let authorization = statusStore.wifiSSIDAuthorization
        return authorization == .denied || authorization == .restricted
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
