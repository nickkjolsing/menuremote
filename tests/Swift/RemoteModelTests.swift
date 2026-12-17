import Foundation

// A standalone harness keeps these tests runnable with Command Line Tools alone.
@main
@MainActor
enum RemoteModelTests {
    static func withModel(_ test: (RemoteModel) -> Void) {
        let suite = "MenuRemoteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        test(RemoteModel(startAutomatically: false, defaults: defaults))
    }

    static let oldDevice: [String: Any] = [
        "id": "old-tv", "name": "Apple TV 4K", "paired": true,
    ]

    static func testOldConnectionEventsDoNotDismissDevicePicker() {
        withModel { model in
            model.showDevicePicker()
            let events: [[String: Any]] = [
                ["event": "connecting", "id": "old-tv"],
                ["event": "reconnecting", "seconds": 2],
                ["event": "disconnected", "reason": "Connection lost"],
                ["event": "asleep", "device": oldDevice],
                ["event": "needs_pairing", "device": oldDevice],
                ["event": "connected", "device": oldDevice],
            ]
            for event in events {
                model.handle(event)
                precondition(model.phase == .choosingDevice, "Picker dismissed by \(event)")
                precondition(model.pairing == nil, "Old TV started pairing")
            }
            model.handle(["event": "devices", "devices": [[
                "id": "new-tv", "name": "Apple TV 4K", "model": "AppleTV18,1",
            ]]])
            precondition(model.devices.map(\.id) == ["new-tv"])
            precondition(!model.scanning)
            // A successful background connection is available if the user goes back.
            model.closeDevicePicker()
            precondition(model.phase == .connected)
        }
    }

    static func testOldConnectionDoesNotCancelReplacementPairing() {
        withModel { model in
            model.showDevicePicker()
            let replacement = AppleTVDevice([
                "id": "new-tv", "name": "Apple TV 4K", "paired": false,
            ])!
            model.choose(replacement)
            model.handle(["event": "connected", "device": oldDevice])
            model.handle(["event": "needs_pairing", "device": oldDevice])
            precondition(model.pairing?.device.id == "new-tv")
            model.handle(["event": "pairing", "state": "done"])
            model.handle(["event": "connected", "device": [
                "id": "new-tv", "name": "Apple TV 4K", "paired": true,
            ]])
            precondition(model.pairing == nil)
            precondition(model.phase == .connected)
            precondition(model.hasSavedDevice)
        }
    }

    static func testScanFailureStopsSpinnerAndAllowsRetry() {
        withModel { model in
            model.showDevicePicker()
            model.handle(["event": "error", "command": "scan", "message": "Network unavailable"])
            precondition(!model.scanning)
            precondition(model.scanError == "Network unavailable")
            precondition(model.phase == .choosingDevice)
            model.scan()
            precondition(model.scanning)
            precondition(model.scanError == nil)
        }
    }

    static func testDeviceListRefreshesAndReadsHardwareAndSoftware() {
        withModel { model in
            model.showDevicePicker()
            model.handle(["event": "devices", "devices": [[
                "id": "future-tv", "name": "Living Room", "paired": false,
                "model": "Apple TV 4K (4th generation)", "software": "tvOS 27.1", "build": "24J123",
            ]]])
            precondition(model.devices.map(\.id) == ["future-tv"])
            precondition(model.devices[0].model == "Apple TV 4K (4th generation)")
            precondition(model.devices[0].software == "tvOS 27.1")
            precondition(model.devices[0].softwareBuild == "24J123")
            model.choose(model.devices[0])
            precondition(model.pairing?.device.id == "future-tv")
            model.handle(["event": "devices", "devices": []])
            precondition(model.devices.isEmpty, "Old results should clear on rescan")
        }
    }

    static func testPlayPausePredictsTheIconAndConfirmsWithoutChangingReportedState() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            precondition(!model.canTogglePlayback, "Idle playback should dim the transport button")
            model.playPause()
            precondition(model.nowPlaying.state == "idle", "A remote key should not invent playback")
            model.handle([
                "event": "now_playing", "state": "seeking", "title": "Sample",
                "position": 10.0, "total": 100.0,
            ])
            precondition(model.nowPlaying.isPlaying, "Variable speed playback should show Pause")
            precondition(model.canTogglePlayback)
            model.playPause()
            precondition(!model.playbackButtonIsPlaying && model.nowPlaying.state == "seeking",
                         "Show the Play icon immediately while retaining the reported playback state")
            let paused: [String: Any] = ["event": "now_playing", "state": "paused", "title": "Sample"]
            model.handle(paused)
            precondition(model.pendingPlayback == nil && !model.playbackButtonIsPlaying)
            model.playPause()
            model.handle(paused)
            precondition(model.playbackButtonIsPlaying && !model.nowPlaying.isPlaying,
                         "A repeated report of the original state should not undo the icon immediately")
            model.handle(["event": "now_playing", "state": "playing", "title": "Sample"])
            precondition(model.pendingPlayback == nil && model.playbackButtonIsPlaying)
            model.playPause()
            model.handle(["event": "now_playing", "state": "stopped", "title": "Sample"])
            precondition(model.pendingPlayback == nil && !model.canTogglePlayback,
                         "Retained media metadata should not enable stopped playback")
        }
    }

    static func testRapidPlayPauseKeepsTheLatestIconUntilConfirmationOrFailure() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            let paused = ["event": "now_playing", "state": "paused", "title": "Sample"]
            let playing = ["event": "now_playing", "state": "playing", "title": "Sample"]
            model.handle(paused)
            model.playPause()
            let first = model.pendingPlayback!.request
            model.playPause()
            model.playPause()
            let latest = model.pendingPlayback!.request
            model.handle(playing)
            model.handle(paused)
            model.handle(["event": "error", "command": "play_pause", "request": first, "message": "Failed"])
            precondition(model.playbackButtonIsPlaying && model.pendingPlayback?.request == latest,
                         "Earlier reports and errors should leave the latest predicted icon in place")
            model.handle(playing)
            precondition(model.pendingPlayback == nil && model.playbackButtonIsPlaying)

            model.playPause()
            let failed = model.pendingPlayback!.request
            model.handle(["event": "error", "command": "play_pause", "request": failed, "message": "Failed"])
            precondition(model.pendingPlayback == nil && model.playbackButtonIsPlaying,
                         "Revert immediately to the reported icon if the current command fails")

            model.playPause()
            model.handle(["event": "disconnected", "reason": "user"])
            precondition(model.pendingPlayback == nil, "Disconnect must clear the pending playback request")
        }
    }

    static func testUnconfirmedPlayPauseReturnsToTheReportedIcon() async {
        let model = RemoteModel(startAutomatically: false)
        model.handle(["event": "connected"])
        model.handle(["event": "now_playing", "state": "paused", "title": "Sample"])
        model.playPause()
        precondition(model.playbackButtonIsPlaying)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.pendingPlayback != nil && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(model.pendingPlayback == nil && !model.playbackButtonIsPlaying,
                     "An ignored Play on the Home Screen must return to the reported icon")
    }

    static func testSeekingDoesNotMaskPlaybackUpdates() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            let playing: [String: Any] = ["event": "now_playing", "state": "playing", "title": "Sample",
                                          "position": 10.0, "total": 100.0]
            model.handle(playing)
            model.seek(to: 45)
            model.handle(playing)
            precondition(model.nowPlaying.position == 45, "An in-flight update should not undo the seek")
            model.handle(["event": "now_playing", "state": "paused", "title": "Sample", "position": 12.0])
            precondition(!model.nowPlaying.isPlaying && model.nowPlaying.position == 12,
                         "A seek should not override confirmed changes in playback")
        }
    }

    static func testDeviceNamesSurviveRelaunchAndRefreshOnConnection() {
        let suite = "MenuRemoteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = RemoteModel(startAutomatically: false, defaults: defaults)
        model.handle(["event": "connected", "device": oldDevice])
        let restored = RemoteModel(startAutomatically: false, defaults: defaults)
        precondition(restored.deviceName == "Apple TV 4K")
        restored.handle(["event": "connected", "device": ["id": "old-tv", "name": "Living Room"]])
        let renamed = RemoteModel(startAutomatically: false, defaults: defaults)
        precondition(renamed.deviceName == "Living Room")
    }

    static func testTextNeedsCapabilityAndFocusAndOnlyClearsOnMatchingAcknowledgement() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            model.textDraft = "Café 🎬"
            precondition(!model.canSendText)
            model.handle(["event": "keyboard", "available": true, "focused": false])
            precondition(!model.canSendText)
            model.handle(["event": "keyboard", "available": true, "focused": true])
            precondition(model.canSendText)
            model.sendText()
            let request = model.textRequestID!
            precondition(model.textSending && !model.canSendText)
            precondition(model.textDraft == "Café 🎬")
            model.handle(["event": "text_sent", "request": "old-request"])
            precondition(model.textSending && !model.textDraft.isEmpty)
            model.handle(["event": "text_sent", "request": request])
            precondition(!model.textSending && model.textDraft.isEmpty && model.textSent)
        }
    }

    static func testTextFailureRetainsDraftAndDisconnectInvalidatesAcknowledgements() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            model.handle(["event": "keyboard", "available": true, "focused": true])
            model.textDraft = "Keep this draft"
            model.sendText()
            model.handle(["event": "error", "command": "text",
                          "request": model.textRequestID!, "message": "Try again"])
            precondition(!model.textSending && model.textError == "Try again")
            precondition(model.textDraft == "Keep this draft")
            model.sendText()
            let request = model.textRequestID!
            model.handle(["event": "disconnected"])
            model.handle(["event": "text_sent", "request": request])
            precondition(!model.canSendText && !model.textSending)
            precondition(model.textDraft == "Keep this draft")
        }
    }

    static func testSwitchingDevicesClearsDraftAndIgnoresOldKeyboardEvents() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            model.handle(["event": "keyboard", "available": true, "focused": true])
            model.textDraft = String(repeating: "a", count: 4097)
            precondition(!model.canSendText)
            model.textDraft = "Private draft"
            model.sendText()
            let request = model.textRequestID!
            model.showDevicePicker()
            model.handle(["event": "keyboard", "available": true, "focused": true])
            model.handle(["event": "text_sent", "request": request])
            precondition(!model.keyboardAvailable && !model.textSending)
            precondition(model.textDraft.isEmpty && !model.textSent)
        }
    }

    static func testTextEntryFollowsTVFocusAndStopsWhenConnectionIsLost() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            model.handle(["event": "keyboard", "available": true, "focused": false])
            precondition(!model.needsTextEntry)
            let initialRequest = model.textFocusRequest
            model.handle(["event": "keyboard", "available": true, "focused": true])
            precondition(model.needsTextEntry)
            precondition(model.textFocusRequest == initialRequest, "TV events must not take keyboard focus")
            model.focusTextEntry()
            precondition(model.textFocusRequest != initialRequest, "Explicit opening should allow typing")
            model.handle(["event": "keyboard", "available": true, "focused": false])
            precondition(!model.needsTextEntry)
            model.handle(["event": "keyboard", "available": false, "focused": true])
            precondition(!model.needsTextEntry, "Unsupported fields should not reveal a composer")
            model.handle(["event": "keyboard", "available": true, "focused": true])
            model.handle(["event": "disconnected"])
            precondition(!model.needsTextEntry)
        }
    }

    static func testVolumeControlsFollowCapabilitiesAndNeverInventALevel() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            precondition(model.volumeControlMode == .unavailable)
            model.handle(["event": "volume", "device_id": "old-tv", "available": true, "level": 42.0,
                          "up_available": true, "down_available": true])
            precondition(model.volumeControlMode == .slider && model.volume == 42)
            model.handle(["event": "volume", "device_id": "old-tv", "available": false,
                          "up_available": true, "down_available": true])
            precondition(model.volumeControlMode == .buttons && model.volume == nil)
            model.setVolume(50, final: true)
            model.changeVolume(up: true)
            precondition(model.volume == nil, "Step controls must not invent a volume percentage")
            model.handle(["event": "volume", "device_id": "old-tv", "available": true,
                          "level": Double.nan, "up_available": true])
            precondition(model.volumeControlMode == .buttons && model.volume == nil)
            model.handle(["event": "volume", "device_id": "old-tv", "available": true, "level": 0.0])
            precondition(model.volumeControlMode == .slider && model.volume == 0)
            model.handle(["event": "volume", "device_id": "old-tv", "available": false])
            precondition(model.volumeControlMode == .unavailable)
        }
    }

    static func testVolumeResetsOnDisconnectAndIgnoresOldDeviceUpdates() {
        withModel { model in
            model.handle(["event": "connected", "device": oldDevice])
            let volume: [String: Any] = ["event": "volume", "device_id": "old-tv",
                                        "available": true, "level": 42.0, "up_available": true]
            model.handle(volume)
            model.handle(["event": "disconnected"])
            precondition(model.volumeControlMode == .unavailable && model.volume == nil)
            model.handle(volume)
            precondition(model.volumeControlMode == .unavailable)
            model.handle(["event": "connected", "device": ["id": "new-tv", "name": "Other TV"]])
            model.handle(volume)
            precondition(model.volumeControlMode == .unavailable, "Old TV enabled the new TV's volume controls")
            model.handle(["event": "volume", "device_id": "new-tv", "up_available": true])
            precondition(model.volumeControlMode == .buttons && !model.volumeDownAvailable)
            model.showDevicePicker()
            model.handle(["event": "volume", "device_id": "new-tv", "available": true, "level": 50.0])
            precondition(model.volumeControlMode == .unavailable)
        }
    }

    static func testMediaKeyEventsDecodeOnlyKnownKeys() {
        func event(_ code: Int, state: Int, repeating: Bool = false) -> Int {
            code << 16 | state << 8 | (repeating ? 1 : 0)
        }
        let play = MediaKey.decode(data1: event(16, state: 0x0A))
        precondition(play?.key == .playPause && play?.isDown == true && play?.isRepeat == false)
        let release = MediaKey.decode(data1: event(16, state: 0x0B))
        precondition(release?.key == .playPause && release?.isDown == false)
        precondition(MediaKey.decode(data1: event(19, state: 0x0A))?.key == .next)
        precondition(MediaKey.decode(data1: event(20, state: 0x0A))?.key == .previous)
        let volume = MediaKey.decode(data1: event(0, state: 0x0A, repeating: true))
        precondition(volume?.key == .volumeUp && volume?.isRepeat == true)
        precondition(MediaKey.decode(data1: event(7, state: 0x0A)) == nil, "Mute has no Apple TV equivalent")
        precondition(MediaKey.decode(data1: event(2, state: 0x0A)) == nil, "Brightness keys must pass through")
        precondition(MediaKey.decode(data1: event(16, state: 0x00)) == nil)
    }

    static func main() async {
        testOldConnectionEventsDoNotDismissDevicePicker()
        testOldConnectionDoesNotCancelReplacementPairing()
        testScanFailureStopsSpinnerAndAllowsRetry()
        testDeviceListRefreshesAndReadsHardwareAndSoftware()
        testPlayPausePredictsTheIconAndConfirmsWithoutChangingReportedState()
        testRapidPlayPauseKeepsTheLatestIconUntilConfirmationOrFailure()
        await testUnconfirmedPlayPauseReturnsToTheReportedIcon()
        testSeekingDoesNotMaskPlaybackUpdates()
        testDeviceNamesSurviveRelaunchAndRefreshOnConnection()
        testTextNeedsCapabilityAndFocusAndOnlyClearsOnMatchingAcknowledgement()
        testTextFailureRetainsDraftAndDisconnectInvalidatesAcknowledgements()
        testSwitchingDevicesClearsDraftAndIgnoresOldKeyboardEvents()
        testTextEntryFollowsTVFocusAndStopsWhenConnectionIsLost()
        testVolumeControlsFollowCapabilitiesAndNeverInventALevel()
        testVolumeResetsOnDisconnectAndIgnoresOldDeviceUpdates()
        testMediaKeyEventsDecodeOnlyKnownKeys()
        print("All 16 remote model tests passed")
    }
}
