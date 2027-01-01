import SwiftUI

/// Routes the two tap regions of a row whose icon badge is its own button.
/// With `onIconToggle` set the badge calls it and the row calls `onActivate`;
/// without it the badge has no action of its own (the row button covers it).
struct RowTapRouting {
    var onActivate: (() -> Void)?
    var onIconToggle: (() -> Void)?

    var hasSeparateBadge: Bool { onIconToggle != nil }

    func tapBadge() { onIconToggle?() }
    func tapRow() { onActivate?() }
}

struct BatteryStatusRow: View {
    let battery: BatteryStatus
    let showPercentage: Bool
    var showsDisclosure = false
    var timeEstimate: BatteryTimeEstimate = .unavailable
    /// Low Power Mode switch on the icon badge. Nil keeps the badge passive.
    var onToggle: (() -> Void)? = nil
    var isIconActive = false
    /// Row action next to the badge button (Battery Settings). Only used when
    /// `onToggle` is set; otherwise the caller wraps the whole row in a Button.
    var onActivate: (() -> Void)? = nil
    /// Low Power toggle running (spinner on the badge).
    var isTogglePending = false
    /// One-line hint that replaces the detail text (for example the setup hint).
    var hintText: String? = nil

    var body: some View {
        HStack(spacing: 11) {
            ControlIconBadge(
                isActive: isIconActive,
                onToggle: onToggle,
                accessibilityLabel: onToggle == nil ? nil : localized("Low Power Mode"),
                isPending: isTogglePending
            ) {
                Image(systemName: symbol)
            }
            if onToggle != nil, let onActivate {
                Button(action: onActivate) {
                    HStack(spacing: 11) { textContent }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                textContent
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .popoverCardBackground(cornerRadius: 11, fillOpacity: 0.045)
    }

    @ViewBuilder
    private var textContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(localized("Battery"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                if let trailingValue {
                    Text(trailingValue)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            HStack(spacing: 6) {
                Text(hintText ?? detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if hintText == nil, let secondaryDetail {
                    Spacer(minLength: 0)
                    Text(secondaryDetail)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
        }

        if showsDisclosure {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
    }

    var trailingValue: String? {
        guard showPercentage, battery.isAvailable || battery.percentage != nil else { return nil }
        guard let percentage = battery.percentage else { return localized("n/a") }
        return localized("%d%%", percentage)
    }

    var detail: String {
        guard battery.isAvailable else { return localized("No internal battery") }
        if battery.isLowPowerModeEnabled { return localized("Low Power Mode") }
        if battery.isFullyCharged { return localized("Fully charged") }
        if battery.isCharging { return localized("Charging") }
        if battery.isPluggedIn { return localized("Charging On Hold") }
        return localized("Using battery power")
    }

    var secondaryDetail: String? {
        guard battery.isAvailable else { return nil }
        switch timeEstimate {
        case .toFull(let minutes):
            return localized("%@ to full", BatteryTimeFormatter.duration(minutes: minutes))
        case .toEmpty(let minutes):
            return localized("%@ left", BatteryTimeFormatter.duration(minutes: minutes))
        case .calculating:
            return localized("Calculating…")
        case .unavailable:
            break
        }
        return battery.isPluggedIn ? localized("Using Adapter") : nil
    }

    var symbol: String {
        if battery.isFullyCharged { return "battery.100percent" }
        if battery.isCharging { return "battery.100percent.bolt" }
        switch battery.percentage ?? 0 {
        case 76...100: return "battery.100percent"
        case 51...75: return "battery.75percent"
        case 26...50: return "battery.50percent"
        default: return "battery.25percent"
        }
    }
}
