import SwiftUI

/// Per-app volume detail panel. Same structure and styling as `AudioDevicePanelView`.
@available(macOS 14.2, *)
struct AppVolumePanelView: View {
    @ObservedObject var store: AppAudioStore
    let onBack: () -> Void

    @State private var resetUndo: AppResetUndo?

    private var outputPairs: [(uid: String, name: String)] { store.outputs.map { ($0.uid, $0.name) } }

    private func deviceExists(_ uid: String) -> Bool { store.outputs.contains { $0.uid == uid } }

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

                Text(localized("App Volume"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .panelTitle()

                Spacer()
            }

            if store.permission == .suspectedDenied {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("Status Ring needs System Audio Recording to change an app's volume."))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(localized("Then quit and reopen Status Ring."))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Button(localized("Allow System Audio Recording")) {
                        store.openPermissionSettings()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                }
                .padding(.horizontal, 4)
            }

            AllAppsHeaderView(
                master: store.master,
                masterConnected: store.masterConnected,
                outputs: store.outputs.map { ($0.uid, $0.name) },
                onSelect: { store.setMaster($0) },
                isNotApplied: store.masterNotApplied
            )

            if store.apps.isEmpty {
                Text(localized("No apps are playing audio"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 76)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.apps) { app in
                            AppVolumeRowView(
                                app: app,
                                route: AppAudioOwnership.routeLabel(
                                    setting: app.setting,
                                    master: store.master,
                                    outputs: outputPairs,
                                    deviceExists: deviceExists
                                ),
                                outputs: outputPairs,
                                onMute: { store.setMuted($0, for: app.id) },
                                onVolume: { store.setVolume($0, for: app.id) },
                                onOutput: { store.setOutput($0, for: app.id) },
                                onReset: {
                                    resetUndo = AppResetUndo.offer(for: app) ?? resetUndo
                                    store.reset(app.id)
                                }
                            )
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }

            if let undo = resetUndo {
                HStack(spacing: 8) {
                    Text(localized("%@ reset", undo.name))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(localized("Undo")) {
                        store.restore(undo.setting, for: undo.id)
                        resetUndo = nil
                    }
                    .buttonStyle(.plain)
                    .fontWeight(.medium)
                }
                .font(.system(size: 11))
                .padding(.horizontal, 4)
            }

            Divider()

            Button {
                _ = SystemSettingsOpener.open(.sound)
            } label: {
                Text(localized("Sound Settings…"))
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .onAppear { store.popoverVisible = true }
        .onDisappear { store.popoverVisible = false }
    }
}

/// What a "Reset" threw away, kept while the panel is open.
struct AppResetUndo: Equatable {
    let id: String
    let name: String
    let setting: AppAudioSetting

    static func offer(for row: AppAudioRow) -> AppResetUndo? {
        row.setting.isDefault ? nil : AppResetUndo(id: row.id, name: row.name, setting: row.setting)
    }
}

/// Section header above the list: one output for every app. Plain values, no CoreAudio.
struct AllAppsHeaderView: View {
    let master: String?
    let masterConnected: Bool
    let outputs: [(uid: String, name: String)]
    let onSelect: (String?) -> Void
    var isNotApplied = false

    private var menuText: String {
        guard let master, !master.isEmpty else { return localized("Off") }
        return outputs.first { $0.uid == master }?.name ?? master
    }

    private var menuSuffix: String? {
        guard let master, !master.isEmpty else { return nil }
        if !masterConnected { return localized("(not connected)") }
        return isNotApplied ? localized("(not working)") : nil
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(localized("All apps"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 8)

            Menu {
                Button { onSelect(nil) } label: {
                    if master == nil {
                        Label(localized("Off"), systemImage: "checkmark")
                    } else {
                        Text(localized("Off"))
                    }
                }
                ForEach(outputs, id: \.uid) { device in
                    Button { onSelect(device.uid) } label: {
                        if master == device.uid {
                            Label(device.name, systemImage: "checkmark")
                        } else {
                            Text(device.name)
                        }
                    }
                }
            } label: {
                RouteMenuLabel(text: menuText, suffix: menuSuffix, maxWidth: 160)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(localized("All apps"))
            .accessibilityValue(menuSuffix.map { "\(menuText) \($0)" } ?? menuText)
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }
}

/// Text plus a small chevron, the label of every output menu.
struct RouteMenuLabel: View {
    let text: String
    /// Never truncated: the name shrinks first so "(not connected)" always stays readable.
    var suffix: String?
    var maxWidth: CGFloat = 120

    var body: some View {
        HStack(spacing: 3) {
            HStack(spacing: 3) {
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(0)
                if let suffix {
                    Text(suffix)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }
            .font(.system(size: 11))
            .frame(maxWidth: maxWidth, alignment: .trailing)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
    }
}

@available(macOS 14.2, *)
struct AppVolumeRowView: View {
    let app: AppAudioRow
    let route: RouteLabel
    let outputs: [(uid: String, name: String)]
    let onMute: (Bool) -> Void
    let onVolume: (Double) -> Void
    let onOutput: (String?) -> Void
    let onReset: () -> Void

    /// Local value so the thumb follows the drag even before the store republishes.
    @State private var dragValue: Double?

    private var level: Double { dragValue ?? app.setting.volume }

    var body: some View {
        HStack(spacing: 8) {
            icon

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(app.name)
                    if app.isNotApplied {
                        Text(localized("Not applied"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }

                HStack(spacing: 6) {
                    Button {
                        onMute(!app.setting.muted)
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(app.setting.muted ? localized("Unmute") : localized("Mute"))
                    .accessibilityLabel("\(app.setting.muted ? localized("Unmute") : localized("Mute")) \(app.name)")

                    Slider(
                        value: Binding(
                            get: { level },
                            set: { newValue in
                                dragValue = newValue
                                onVolume(newValue)
                            }
                        ),
                        in: 0...1,
                        onEditingChanged: { editing in
                            if !editing { dragValue = nil }
                        }
                    )
                    .controlSize(.mini)
                    .frame(minWidth: 70)
                    .accessibilityLabel("\(localized("Volume")) \(app.name)")
                    .accessibilityValue(localized("%d%%", Int((level * 100).rounded())))

                    outputMenu
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .opacity(app.isPlaying ? 1 : 0.5)
        .contextMenu {
            Button(localized("Reset")) { onReset() }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let image = app.icon {
            Image(nsImage: image)
                .resizable()
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "app")
                .font(.system(size: 14))
                .frame(width: 18, height: 18)
        }
    }

    private var symbol: String {
        if app.setting.muted || level == 0 { return "speaker.slash.fill" }
        switch level {
        case ..<0.34: return "speaker.wave.1"
        case ..<0.67: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }

    private var routeText: String {
        switch route.kind {
        case .default: return localized("Default")
        case .device(let name), .missing(let name): return name
        }
    }

    private var routeSuffix: String? {
        if case .missing = route.kind { return localized("(not connected)") }
        return nil
    }

    private var outputMenu: some View {
        Menu {
            Button {
                onOutput(nil)
            } label: {
                if app.setting.outputUID == nil {
                    Label(localized("Follow default"), systemImage: "checkmark")
                } else {
                    Text(localized("Follow default"))
                }
            }
            ForEach(outputs, id: \.uid) { device in
                Button {
                    onOutput(device.uid)
                } label: {
                    if app.setting.outputUID == device.uid {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name)
                    }
                }
            }
        } label: {
            RouteMenuLabel(text: routeText, suffix: routeSuffix)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(route.overridden)
        .help(route.overridden ? localized("Set by All apps") : "")
        .accessibilityLabel(app.name)
        .accessibilityValue(routeSuffix.map { "\(routeText) \($0)" } ?? routeText)
    }
}
