import SwiftUI

/// Device picker that fills the whole popover panel, in the same style as the
/// Wi-Fi panel (Control Center detail view).
struct AudioDevicePanelView: View {
    let title: String
    let devices: [AudioDeviceStatus]
    let selectedUID: String?
    let emptyText: String
    let failureText: String
    let symbol: (AudioDeviceStatus) -> String
    let onSelect: (String) -> Bool
    let onBack: () -> Void
    let onOpenSettings: () -> Void
    /// Output panel only: Listening Mode under the selected AirPods row, "AirPlay…" footer button above Sound Settings.
    var showsListeningMode = false
    var onAirPlay: (() -> Void)?

    @State private var failureMessage: String?
    @StateObject private var listening = AirPodsListeningModeService()

    static let rowHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 2
    static let modeRowHeight: CGFloat = 28
    /// The list is sized for this many rows; beyond it the list scrolls.
    static let maxGrowRows = 10

    enum FooterItem: Equatable { case airPlay, soundSettings }

    /// Footer buttons top to bottom: AirPlay (output panel only) directly above Sound Settings.
    static func footerItems(hasAirPlay: Bool) -> [FooterItem] {
        hasAirPlay ? [.airPlay, .soundSettings] : [.soundSettings]
    }

    static func listHeight(rowCount: Int) -> CGFloat {
        guard rowCount > 0 else { return 0 }
        return CGFloat(rowCount) * rowHeight + CGFloat(rowCount - 1) * rowSpacing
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

                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .panelTitle()

                Spacer()
            }

            if devices.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 76)
                Spacer(minLength: 0)
            } else {
                // Rows are never hidden below the fold: the list takes all the height the panel
                // has (the popover window is fixed at show time) and shows its scroll bar when
                // more rows exist than fit.
                ScrollView {
                    VStack(spacing: Self.rowSpacing) {
                        ForEach(devices) { device in
                            deviceButton(device)
                            if showsListeningMode, device.uid == selectedUID, listening.isSupported {
                                listeningModeSection
                            }
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: Self.listHeight(rowCount: Self.maxGrowRows), alignment: .top)
            }

            if let failureMessage {
                Text(failureMessage)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Divider()

            if let onAirPlay, Self.footerItems(hasAirPlay: true).contains(.airPlay) {
                Button(action: onAirPlay) {
                    HStack(spacing: 6) {
                        Image(systemName: AirPlayMenuOpener.symbolName)
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 16)
                        Text(localized("AirPlay…"))
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localized("AirPlay…"))
            }

            Button(action: onOpenSettings) {
                Text(localized("Sound Settings…"))
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .onAppear { if showsListeningMode { listening.start() } }
        .onDisappear { listening.stop() }
    }

    private var listeningModeSection: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Text(localized("Listening Mode"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)
            ForEach(listening.supportedModes, id: \.self) { mode in
                listeningModeButton(mode)
            }
        }
        .padding(.leading, 18)
        .padding(.bottom, 4)
    }

    private func listeningModeButton(_ mode: ListeningMode) -> some View {
        let isCurrent = listening.currentMode == mode
        return Button {
            guard !isCurrent else { return }
            failureMessage = listening.select(mode) ? nil : localized("Unable to change Listening Mode")
        } label: {
            HStack(spacing: 8) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 18)
                Text(localized(mode.titleKey))
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .padding(.horizontal, 6)
            .frame(height: Self.modeRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(isCurrent ? 0.09 : 0))
        )
        .accessibilityLabel(localized(mode.titleKey))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func deviceButton(_ device: AudioDeviceStatus) -> some View {
        let isSelected = device.uid == selectedUID
        return Button {
            guard !isSelected else { return }
            failureMessage = onSelect(device.uid) ? nil : failureText
        } label: {
            HStack(spacing: 10) {
                ControlIconBadge(isActive: isSelected, size: 26) {
                    Image(systemName: symbol(device))
                }
                .font(.system(size: 11, weight: .semibold))

                Text(device.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(device.name)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .padding(.horizontal, 6)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(isSelected ? 0.09 : 0))
        )
        .accessibilityLabel(device.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
