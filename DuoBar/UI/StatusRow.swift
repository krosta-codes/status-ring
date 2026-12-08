import SwiftUI

struct StatusRow: View {
    enum Accessory {
        case none
        case disclosure
        case menu
    }

    let symbol: String
    let title: String
    let detail: String
    let speedText: String?
    let stateText: String
    let tint: Color
    var isIconActive = false
    var accessory: Accessory = .none
    let trailing: AnyView?
    var onActivate: (() -> Void)?
    var activationHint: String?
    /// Badge becomes its own button (sibling of the row button, never nested).
    var onIconToggle: (() -> Void)?
    var iconToggleLabel: String?
    /// The badge toggle is running (spinner on the badge).
    var isIconPending = false

    init(
        symbol: String,
        title: String,
        detail: String,
        speedText: String? = nil,
        stateText: String,
        tint: Color,
        isIconActive: Bool = false,
        accessory: Accessory = .none,
        trailing: AnyView? = nil,
        onActivate: (() -> Void)? = nil,
        activationHint: String? = nil,
        onIconToggle: (() -> Void)? = nil,
        iconToggleLabel: String? = nil,
        isIconPending: Bool = false
    ) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.speedText = speedText
        self.stateText = stateText
        self.tint = tint
        self.isIconActive = isIconActive
        self.accessory = accessory
        self.trailing = trailing
        self.onActivate = onActivate
        self.activationHint = activationHint
        self.onIconToggle = onIconToggle
        self.iconToggleLabel = iconToggleLabel
        self.isIconPending = isIconPending
    }

    var routing: RowTapRouting {
        RowTapRouting(onActivate: onActivate, onIconToggle: onIconToggle)
    }

    var body: some View {
        HStack(spacing: 8) {
            activationContent
            if let trailing {
                trailing
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .popoverCardBackground(cornerRadius: 11, fillOpacity: 0.045)
    }

    @ViewBuilder
    private var activationContent: some View {
        if routing.hasSeparateBadge {
            HStack(spacing: 11) {
                badge
                rowButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let onActivate {
            Group {
                if let activationHint {
                    Button(action: onActivate) {
                        labelContent
                    }
                    .accessibilityHint(activationHint)
                } else {
                    Button(action: onActivate) {
                        labelContent
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            labelContent
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Row region next to a separate badge button.
    @ViewBuilder
    private var rowButton: some View {
        if onActivate != nil {
            Group {
                if let activationHint {
                    Button(action: routing.tapRow) { restContent }
                        .accessibilityHint(activationHint)
                } else {
                    Button(action: routing.tapRow) { restContent }
                }
            }
            .buttonStyle(.plain)
        } else {
            restContent
        }
    }

    private var badge: some View {
        ControlIconBadge(
            isActive: isIconActive,
            onToggle: routing.hasSeparateBadge ? routing.tapBadge : nil,
            accessibilityLabel: iconToggleLabel ?? title,
            isPending: isIconPending
        ) {
            Image(systemName: symbol)
        }
    }

    private var labelContent: some View {
        HStack(spacing: 11) {
            badge
            restItems
        }
        .contentShape(Rectangle())
    }

    private var restContent: some View {
        HStack(spacing: 11) {
            restItems
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var restItems: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .cardTitle(title)
                HStack(spacing: 6) {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.72)
                    if let speedText {
                        Spacer(minLength: 0)
                        Text(speedText)
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .layoutPriority(2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 8)

            if trailing == nil {
                Text(stateText)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .layoutPriority(0)
            }

            if let accessorySymbol {
                Image(systemName: accessorySymbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
    }

    private var accessorySymbol: String? {
        switch accessory {
        case .none: nil
        case .disclosure: "chevron.right"
        case .menu: "chevron.up.chevron.down"
        }
    }
}
