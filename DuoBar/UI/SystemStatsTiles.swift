import SwiftUI

/// Square Control Center style modules for CPU, Memory and Storage.
struct SystemStatTileView: View {
    let tile: SystemStatTile
    let stats: SystemStats?

    var body: some View {
        let text = Self.text(for: tile, stats: stats)
        switch tile {
        case .cpu:
            SquareStatTile(symbol: "cpu", title: localized("CPU"), value: text.value, detail: text.detail)
        case .memory:
            SquareStatTile(symbol: "memorychip", title: localized("Memory"), value: text.value, detail: text.detail)
        case .storage:
            SquareStatTile(symbol: "internaldrive", title: localized("Storage"), value: text.value, detail: text.detail)
        }
    }

    /// "…" while loading, "n/a" with "Not available" when the value cannot be read. Never a made-up 0.
    static func text(for tile: SystemStatTile, stats: SystemStats?) -> (value: String, detail: String) {
        let loading = "…"
        let missing = (localized("n/a"), localized("Not available"))
        switch tile {
        case .cpu:
            if stats?.isCPUUnreadable == true { return missing }
            return (stats?.cpuPercent.map { localized("%d%%", $0) } ?? loading, localized("Load"))
        case .memory:
            guard let stats else { return (loading, "") }
            guard let percent = stats.memoryPercent else { return missing }
            return (localized("%d%%", percent), localized("%@ used", binaryGigabytes(stats.memoryUsedBytes)))
        case .storage:
            guard let stats else { return (loading, localized("Available")) }
            guard stats.storageTotalBytes > 0 else { return missing }
            return (decimalGigabytes(stats.storageAvailableBytes), localized("Available"))
        }
    }

    private static func binaryGigabytes(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        return String(format: gigabytes >= 10 ? "%.0f GB" : "%.1f GB", gigabytes)
    }

    private static func decimalGigabytes(_ bytes: Int64) -> String {
        let gigabytes = Double(bytes) / 1_000_000_000
        return String(format: gigabytes >= 100 ? "%.0f GB" : "%.1f GB", gigabytes)
    }
}

private struct SquareStatTile: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                ControlIconBadge(isActive: false, size: 20) {
                    Image(systemName: symbol)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(1, contentMode: .fit)
        .popoverCardBackground(cornerRadius: 22, fillOpacity: 0.045)
        .accessibilityElement(children: .combine)
    }
}
