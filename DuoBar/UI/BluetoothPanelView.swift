import SwiftUI

/// Paired Bluetooth devices, same layout as `AudioDevicePanelView`: connected first,
/// tap connects or disconnects, footer opens Bluetooth Settings.
struct BluetoothPanelView: View {
    let isAvailable: Bool
    let isPoweredOn: Bool
    let devices: [BluetoothDeviceSummary]
    let pendingAddresses: Set<String>
    let errorText: String?
    let onToggleDevice: (BluetoothDeviceSummary) -> Void
    /// Panel on screen: start observing connect events. Off screen: stop (nothing runs while closed).
    let onAppear: () -> Void
    let onDisappear: () -> Void
    let onBack: () -> Void
    let onOpenSettings: () -> Void
    var isAccessDenied = false
    var isLoading = false
    var onOpenPrivacy: () -> Void = {}

    static let rowHeight = AudioDevicePanelView.rowHeight
    static let rowSpacing = AudioDevicePanelView.rowSpacing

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

                Text(localized("Bluetooth"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .panelTitle()

                Spacer()
            }

            if let message = emptyMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 76)
                if isAccessDenied {
                    Button(localized("Open System Settings…"), action: onOpenPrivacy)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: Self.rowSpacing) {
                        ForEach(devices) { device in
                            deviceButton(device)
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: AudioDevicePanelView.listHeight(rowCount: AudioDevicePanelView.maxGrowRows), alignment: .top)
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button(action: onOpenSettings) {
                Text(localized("Bluetooth Settings…"))
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .onAppear(perform: onAppear)
        .onDisappear(perform: onDisappear)
    }

    /// Text shown instead of the list, nil when the list is shown.
    var emptyMessage: String? {
        if isAccessDenied { return localized("Bluetooth access is not allowed") }
        if !isAvailable { return localized("Unavailable") }
        if !isPoweredOn { return localized("Bluetooth is off") }
        if devices.isEmpty { return localized(isLoading ? "Loading…" : "No paired devices") }
        return nil
    }

    private func deviceButton(_ device: BluetoothDeviceSummary) -> some View {
        let isPending = pendingAddresses.contains(device.address)
        return Button {
            onToggleDevice(device)
        } label: {
            HStack(spacing: 10) {
                ControlIconBadge(isActive: device.isConnected, size: 26, isPending: isPending) {
                    Image(systemName: device.isAudio ? "headphones" : "dot.radiowaves.left.and.right")
                }
                .font(.system(size: 11, weight: .semibold))

                Text(device.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(device.name)

                Spacer(minLength: 8)

                if device.isConnected && !isPending {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .padding(.horizontal, 6)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isPending)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(device.isConnected ? 0.09 : 0))
        )
        .accessibilityLabel(device.name)
        .accessibilityAddTraits(device.isConnected ? .isSelected : [])
    }
}
