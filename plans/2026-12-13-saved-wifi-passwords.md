# Remember Wi-Fi passwords typed in the panel

Status Ring 2.4.0 -> 2.4.1. Jurek's yes in the chat, 2026-12-13.

## Goal and done

Joining a secured network from the panel asks for the password once; later clicks join directly.

- A1 After a successful join with a typed password, the next click on that network joins without the window.
- A2 The saved password no longer works, or the join fails: the password window opens with the error line. A clear password error also forgets the saved one; a successful new one replaces it.
- A3 Passwords live only in Status Ring's own login keychain entries (service `com.jurek.statusring.wifi`, account = network name), never in defaults, logs or published state. The Instant Hotspot password is not saved.
- A4 A keychain access never opens a macOS permission window; a refused access counts as "nothing saved".
- A5 Still works after an app update (new build).
- A6 Builds without an Apple team certificate behave as in 2.4.0.

## Decisions

- Measured with dummy entries (two builds, system windows blocked): a self-signed certificate ties an entry to the exact build (`cdhash` partition). The next build can neither read (-25293), delete (-25244) nor replace (-25299) it. Signed with an Apple Development certificate (team ID) a newer build reads and updates silently; only delete fails. Another app cannot read it.
- So: the store is on only when the running app has a team ID, saves by update first and add second, and forgets by delete, else by emptying the entry.
- `build-local.sh` prefers a valid "Apple Development" certificate. Changing the signature makes macOS ask once more for Location, Bluetooth, Accessibility and System Audio Recording: needs Jurek's go before the install.
- `associate(password: nil)` for known networks is not used: Apple's header requires the password.

## Proof

Unit tests with a fake store (tests never touch the real keychain); red change: skip the save after a successful join. Live, with Jurek: type once, switch away, click again (A1); reinstall a new build and click again (A5).

## Progress

- Built on branch `instant-hotspot`: store, controller, view, signing order, README. Full suite 480 tests, 6 skipped, 0 failures; the save test is red without the save. Build 2.4.1 is signed with a team ID. Not tested yet: the real store inside the app, and which error code a wrong password gives on this macOS.
- OPEN, needs Jurek: go for the install (new signature, macOS asks for the permissions again), then A1 and A5 live. Release after that.

- Live with Jurek: A1 PASS (typed once, then joined without the window). A5 PASS: a new build from the repo folder (different CDHash) joined with the password saved by the earlier build. A2 with a really wrong password was not provoked live, it is covered by unit tests only.
- Released as v2.4.1.

## Import from macOS, tried 2026-12-13 (not built)

- `CWKeychainFindWiFiPassword(.system, ssid)` from an app signed with a team certificate returns the saved password (status 0) after one approval. macOS 27.2.1 asks for an administrator's user name AND password, no Touch ID field in the window; 30 s from request to answer. One network tested, the value was never shown or saved.
- All 212 saved networks at once: not useful, every entry is its own request (only one was tested).
- Idea if wanted: a button in the password window, "Use password saved in macOS", never automatic on a click.

## 2.5.0: ask macOS automatically (Jurek's decision, 2026-12-13)

- B1 Click on a secured network without an own entry, but known to macOS: macOS asks for its approval, then Status Ring joins and saves the password after the join worked. The next click joins directly.
- B2 Declined, failed or wrong: the password window. Asked once per network until Status Ring restarts, so declining never ends in a loop (the approval window closes the popover, so the password window can only open on the next click).
- B3 Network unknown to macOS, or a build without a team certificate: the password window at once, as in 2.4.1.
- B4 The password is never logged or shown. The join runs on while the popover is closed.

Progress 2.5.0:
- Built: 484 tests, 6 skipped, 0 failures; the loop test is red without the "asked once" guard. Installed for the live check. OPEN: B1 live with Jurek, then release.
- Released as v2.5.0 after Jurek's "yes worked".
- CORRECTION after the release: B1 is NOT proven live. The test network already had an own entry from the 2.4.1 test (created 19:26), so the join used that. The `securityd` log shows an approval window only for the separate test app (20:34), none for Status Ring. The lead had told Jurek that no entry existed, without checking.
- Proven so far: the same macOS call in a test app with the same certificate (status 0 after the approval), the controller logic in unit tests, and A1 again in 2.5.0.
- OPEN: B1 live with a network that macOS knows and Status Ring has no entry for. Check the entry list BEFORE the test and the `securityd` log ("displaying keychain prompt for ... StatusRing") after it.
