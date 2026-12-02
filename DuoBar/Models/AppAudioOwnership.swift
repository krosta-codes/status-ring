import CoreAudio
import Foundation

/// State of the TascamVolume handoff (see plan, "Handoff").
struct HandoffState: Equatable {
    var active: Bool
    var deviceUID: String?

    static let inactive = HandoffState(active: false, deviceUID: nil)
}

enum AppAudioOwner: Equatable {
    case untouched
    case statusRing(targetUID: String)
    case tascam
}

/// What a row's output menu shows. No localized text: the view resolves it.
enum RouteLabelKind: Equatable {
    case `default`
    case device(name: String)
    case missing(name: String)
}

struct RouteLabel: Equatable {
    var kind: RouteLabelKind
    /// True when the master decides the output (row menu disabled, "Set by All apps").
    var overridden: Bool
}

/// One entry of the raw CoreAudio process list, for the master exclusion.
struct MasterProcess: Equatable {
    var objectID: AudioObjectID
    var pid: pid_t
    var bundleID: String?
    var groupBundleID: String?
}

enum AppAudioOwnership {
    /// Master is active when set and its device exists.
    static func masterActive(master: String?, deviceExists: (String) -> Bool) -> Bool {
        guard let master, !master.isEmpty else { return false }
        return deviceExists(master)
    }

    /// D6: master is the handoff device, handoff active and that device is the default output.
    static func masterIsHandoffDefault(master: String, defaultOutputUID: String, handoff: HandoffState) -> Bool {
        handoff.active && handoff.deviceUID == master && defaultOutputUID == master
    }

    static func isMasterExcluded(bundleID: String?, prefixes: [String]) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return prefixes.contains { !$0.isEmpty && bundleID.hasPrefix($0) }
    }

    /// `bundleID` and `masterExcludePrefixes` only matter while a master is set (D4):
    /// an excluded app gets today's no-master result.
    static func owner(setting: AppAudioSetting?,
                      defaultOutputUID: String,
                      deviceExists: (String) -> Bool,
                      handoff: HandoffState,
                      master: String? = nil,
                      bundleID: String? = nil,
                      masterExcludePrefixes: [String] = []) -> AppAudioOwner {
        guard var setting, !setting.isDefault else { return .untouched }
        if let master, masterActive(master: master, deviceExists: deviceExists),
           !isMasterExcluded(bundleID: bundleID, prefixes: masterExcludePrefixes) {
            if masterIsHandoffDefault(master: master, defaultOutputUID: defaultOutputUID, handoff: handoff) {
                // Every route is ignored; TascamVolume's tap already plays every app.
                setting.outputUID = nil
                if setting.isDefault { return .untouched }
            } else {
                if setting.volume == 1 && !setting.muted { return .untouched }
                return .statusRing(targetUID: master)
            }
        }
        var target = defaultOutputUID
        if let uid = setting.outputUID, deviceExists(uid) { target = uid }
        if handoff.active, let hUID = handoff.deviceUID, target == hUID, setting.outputUID == nil {
            return .tascam
        }
        return .statusRing(targetUID: target)
    }

    /// Device the master engine plays to; nil = no master engine (off, missing, or D6).
    static func masterEngineTarget(master: String?,
                                   defaultOutputUID: String,
                                   deviceExists: (String) -> Bool,
                                   handoff: HandoffState) -> String? {
        guard let master, masterActive(master: master, deviceExists: deviceExists) else { return nil }
        if masterIsHandoffDefault(master: master, defaultOutputUID: defaultOutputUID, handoff: handoff) { return nil }
        return master
    }

    static func routeLabel(setting: AppAudioSetting?,
                           master: String?,
                           outputs: [(uid: String, name: String)],
                           deviceExists: (String) -> Bool) -> RouteLabel {
        func name(_ uid: String) -> String { outputs.first { $0.uid == uid }?.name ?? uid }
        if let master, masterActive(master: master, deviceExists: deviceExists) {
            return RouteLabel(kind: .device(name: name(master)), overridden: true)
        }
        guard let uid = setting?.outputUID, !uid.isEmpty else {
            return RouteLabel(kind: .default, overridden: false)
        }
        return RouteLabel(kind: deviceExists(uid) ? .device(name: name(uid)) : .missing(name: name(uid)),
                          overridden: false)
    }

    /// Process objects the master tap excludes (D2, D11).
    static func masterExclusion(processes: [MasterProcess],
                                ownPID: pid_t,
                                tascamBundle: String,
                                excludePrefixes: [String],
                                appsWithEngine: Set<String>) -> [AudioObjectID] {
        var out: [AudioObjectID] = []
        for p in processes {
            let ids = [p.bundleID, p.groupBundleID].compactMap { $0 }
            if p.pid == ownPID
                || ids.contains(tascamBundle)
                || ids.contains(where: { isMasterExcluded(bundleID: $0, prefixes: excludePrefixes) })
                || ids.contains(where: { appsWithEngine.contains($0) }) {
                out.append(p.objectID)
            }
        }
        return out
    }
}
