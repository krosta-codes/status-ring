import XCTest
@testable import DuoBar

final class AudioOutputFilterTests: XCTestCase {
    private func device(
        out: Int = 1,
        hidden: Bool = false,
        canBeDefault: Bool = true,
        alive: Bool = true,
        transport: AudioDeviceTransport = .other,
        privateAggregate: Bool = false
    ) -> AudioOutputDeviceInfo {
        AudioOutputDeviceInfo(
            outputStreamCount: out, isHidden: hidden, canBeDefault: canBeDefault,
            isAlive: alive, transport: transport, isPrivateAggregate: privateAggregate
        )
    }

    func testKeepsSoundMenuOutputsFromDump() {
        let kept: [(String, AudioOutputDeviceInfo)] = [
            ("MacBook Air Speakers", device(transport: .builtIn)),
            ("External Headphones", device(transport: .builtIn)),
            ("BlackHole 2ch", device(transport: .virtual)),
            ("Multi-Output Device", device(transport: .other)),
            ("rekordbox Aggregate Device", device(transport: .other)),
            ("AirPods Pro output", device(transport: .bluetooth)),
        ]
        for (name, info) in kept {
            XCTAssertTrue(AudioOutputFilter.isSelectable(info), name)
        }
    }

    func testDropsMicsAndZeroOutputDevices() {
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(out: 0, canBeDefault: false, transport: .builtIn)))
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(out: 0, canBeDefault: false, transport: .bluetooth)))
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(out: 0, canBeDefault: false, transport: .other)))
    }

    func testDropsHiddenAndDeadAndNotDefaultable() {
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(hidden: true)))
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(alive: false)))
        XCTAssertFalse(AudioOutputFilter.isSelectable(device(canBeDefault: false)))
    }

    func testDropsPrivateAggregateEvenIfCanBeDefault() {
        let tap = device(canBeDefault: true, transport: .other, privateAggregate: true)
        XCTAssertFalse(AudioOutputFilter.isSelectable(tap))
    }
}
