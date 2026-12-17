import AppKit
import ApplicationServices
import Combine
import os

private let log = Logger(subsystem: "com.nickkjolsing.menuremote", category: "MediaKeys")

enum MediaKey: Equatable {
    case playPause, next, previous, volumeUp, volumeDown

    /// Decodes an auxiliary control button event (NX_SUBTYPE_AUX_CONTROL_BUTTONS).
    /// Returns the key, whether it went down, and whether it is an auto-repeat.
    static func decode(data1: Int) -> (key: MediaKey, isDown: Bool, isRepeat: Bool)? {
        let code = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        let state = (flags & 0xFF00) >> 8
        guard state == 0x0A || state == 0x0B else { return nil }
        let key: MediaKey
        switch code {
        case 16: key = .playPause           // NX_KEYTYPE_PLAY
        case 17, 19: key = .next            // NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST
        case 18, 20: key = .previous        // NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND
        case 0: key = .volumeUp             // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown           // NX_KEYTYPE_SOUND_DOWN
        default: return nil
        }
        return (key, state == 0x0A, flags & 0x1 != 0)
    }
}

enum MediaKeyPreferences {
    static let enabledKey = "mediaKeysEnabled"
    static let volumeKey = "mediaKeysIncludeVolume"
}

/// Intercepts the keyboard's media keys while enabled. Each key press is offered to
/// `handler`; keys it accepts are swallowed, everything else reaches macOS as usual.
/// Swallowing keys requires Accessibility access.
@MainActor
final class MediaKeyMonitor: ObservableObject {
    @Published private(set) var isTrusted = AXIsProcessTrusted()
    @Published private(set) var isActive = false

    /// Return true to consume the key. Called for presses and auto-repeats, never releases.
    var handler: (MediaKey, _ isRepeat: Bool) -> Bool = { _, _ in false }

    private var isEnabled = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var trustPoll: Timer?
    private var consumed = Set<Int>()
    private var cancellable: AnyCancellable?

    func observePreferences(_ defaults: UserDefaults = .standard) {
        cancellable = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .map { _ in defaults.bool(forKey: MediaKeyPreferences.enabledKey) }
            .prepend(defaults.bool(forKey: MediaKeyPreferences.enabledKey))
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.setEnabled($0) }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        refresh()
    }

    /// Shows the system prompt that leads to Privacy & Security → Accessibility.
    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isTrusted = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refresh() {
        isTrusted = AXIsProcessTrusted()
        log.notice("Media keys enabled=\(self.isEnabled, privacy: .public) trusted=\(self.isTrusted, privacy: .public)")
        if isEnabled && isTrusted {
            installTap()
        } else {
            removeTap()
        }
        // There is no notification for Accessibility changes, so check while waiting.
        if isEnabled && !isTrusted {
            guard trustPoll == nil else { return }
            trustPoll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
                Task { @MainActor [weak self] in
                    guard let self, AXIsProcessTrusted() else { return }
                    self.refresh()
                }
            }
        } else {
            trustPoll?.invalidate()
            trustPoll = nil
        }
    }

    private func installTap() {
        guard tap == nil else { return }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<MediaKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            // The tap's run loop source is on the main run loop.
            let consume = MainActor.assumeIsolated { monitor.shouldConsume(type: type, event: event) }
            return consume ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << Self.systemDefinedType,
            callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("Could not create the media key event tap")
            isActive = false
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        isActive = true
        log.notice("Media key event tap installed")
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        consumed.removeAll()
        isActive = false
    }

    private static let systemDefinedType: UInt32 = 14 // NX_SYSDEFINED

    private func shouldConsume(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("Media key event tap re-enabled after \(type.rawValue, privacy: .public)")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == Self.systemDefinedType,
              let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8,
              let press = MediaKey.decode(data1: nsEvent.data1) else { return false }
        let code = (nsEvent.data1 & 0xFFFF_0000) >> 16
        if press.isDown {
            let accepted = handler(press.key, press.isRepeat)
            log.debug("Media key \(code, privacy: .public) accepted=\(accepted, privacy: .public)")
            if accepted { consumed.insert(code) } else if !press.isRepeat { consumed.remove(code) }
            return accepted
        }
        // Release goes wherever its press went.
        return consumed.remove(code) != nil
    }
}
