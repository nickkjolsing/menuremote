import SwiftUI

private let controlColumnWidth: CGFloat = 44

struct PlayerView: View {
    @EnvironmentObject var model: RemoteModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showRemote") private var showRemote = false
    @State private var scrubFraction: Double?
    @State private var hideText = false
    @FocusState private var focused: Bool
    @FocusState private var textFocused: Bool

    private var np: NowPlaying { model.nowPlaying }
    private var connected: Bool { model.isConnected }
    private var showKeyboard: Bool { model.needsTextEntry }

    var body: some View {
        VStack(spacing: 14) {
            header
            if let banner = statusBanner {
                banner
            }
            progress
            transport
            volume
            if showKeyboard {
                textEntry
            }
            if showRemote {
                Divider().opacity(0.5)
                DPadView(isConnected: connected, onPress: model.press, onPlayPause: model.playPause)
            }
            if let error = model.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(phases: .down, action: handleKey)
        .onChange(of: showKeyboard) { _, shown in
            // An incoming TV focus event reveals the field without redirecting
            // navigation keys. Focus it only after the user opens the panel or clicks it.
            if !shown && textFocused {
                textFocused = false
                focused = true
            }
        }
        .onChange(of: model.textFocusRequest) { _, _ in
            if showKeyboard {
                focused = false
                textFocused = true
            }
        }
        .onChange(of: model.textSending) { _, sending in
            if !sending && showKeyboard && connected && model.keyboardAvailable {
                textFocused = true
            }
        }
        .onChange(of: model.textDraft) { _, draft in
            if !draft.isEmpty {
                model.textSent = false
                model.textError = nil
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Artwork(image: model.artwork)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.deviceName)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(np.isIdle ? "Not Playing" : (np.title ?? ""))
                    .font(.headline).lineLimit(1)
                if let subtitle = np.isIdle ? np.app : np.subtitle {
                    Text(subtitle)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsMenu()
        }
    }

    private var statusBanner: AnyView? {
        switch model.phase {
        case .connecting(let name):
            return AnyView(Banner(text: "Connecting to \(name)…", spinner: true))
        case .disconnected(let reason):
            return AnyView(Banner(text: reason, spinner: reason.hasPrefix("Reconnecting")) {
                Button("Retry") { model.reconnect() }.buttonStyle(.link).font(.caption)
            })
        case .asleep:
            return AnyView(Banner(text: "\(model.deviceName) is asleep", spinner: false) {
                Button("Wake") { model.togglePower() }.buttonStyle(.link).font(.caption)
            })
        default:
            return nil
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = np.total ?? 0
            let live = np.position(at: context.date) ?? 0
            let position = scrubFraction.map { $0 * total } ?? live
            let referenceTime = "−" + format(max(total, position))
            HStack(spacing: 10) {
                timeLabel(format(position), reserving: referenceTime, alignment: .leading)
                ScrubBar(
                    value: total > 0 ? position / total : 0,
                    enabled: connected && total > 0 && np.supports("set_position"),
                    onChanged: { scrubFraction = $0 },
                    onCommit: { fraction in
                        model.seek(to: fraction * total)
                        scrubFraction = nil
                    }
                )
                timeLabel(total > 0 ? "−" + format(max(0, total - position)) : "--:--",
                          reserving: referenceTime, alignment: .trailing)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func timeLabel(_ value: String, reserving reference: String, alignment: Alignment) -> some View {
        ZStack(alignment: alignment) {
            Text(reference).hidden().accessibilityHidden(true)
            Text(value)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: controlColumnWidth, alignment: alignment)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            IconButton(systemName: "appletvremote.gen4", size: 17, hitSize: controlColumnWidth,
                       active: showRemote, help: "Remote") {
                showRemote.toggle()
            }
            Spacer(minLength: 0)
            skipButton(.backward)
            Spacer(minLength: 0)
            let isPlaying = model.playbackButtonIsPlaying
            let playbackLabel = isPlaying ? "Pause" : "Play"
            IconButton(systemName: isPlaying ? "pause.fill" : "play.fill", size: 32, hitSize: controlColumnWidth,
                       help: model.canTogglePlayback ? playbackLabel : "No playback controls available") {
                model.playPause()
            }
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace, options: .speed(2.5)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPlaying)
            .disabled(!model.canTogglePlayback)
            .accessibilityLabel(playbackLabel)
            Spacer(minLength: 0)
            skipButton(.forward)
            Spacer(minLength: 0)
            IconButton(systemName: "power", size: 17, hitSize: controlColumnWidth,
                       tint: model.powerOn == true ? .green : nil,
                       help: model.powerOn == true ? "Put to sleep" : "Turn on") {
                model.togglePower()
            }
            .disabled(!(connected || model.phase == .asleep))
        }
    }

    private func skipButton(_ direction: SkipButton.Direction) -> some View {
        SkipButton(direction: direction) { model.skip(direction.rawValue) }
            .disabled(!connected || np.isIdle)
    }

    private var volume: some View {
        Group {
            switch model.volumeControlMode {
            case .slider:
                HStack(spacing: 10) {
                    Button { model.changeVolume(up: false) } label: {
                        Image(systemName: "speaker.fill")
                            .frame(width: controlColumnWidth, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!connected || !model.volumeDownAvailable)
                    .help("Volume Down")
                    .accessibilityLabel("Volume Down")
                    ScrubBar(
                        value: (model.volume ?? 0) / 100,
                        enabled: connected,
                        onChanged: { model.setVolume($0 * 100, final: false) },
                        onCommit: { model.setVolume($0 * 100, final: true) }
                    )
                    .accessibilityLabel("Volume")
                    Button { model.changeVolume(up: true) } label: {
                        Image(systemName: "speaker.wave.3.fill")
                            .frame(width: controlColumnWidth, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!connected || !model.volumeUpAvailable)
                    .help("Volume Up")
                    .accessibilityLabel("Volume Up")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            case .buttons:
                VolumeStepButtons(
                    canDecrease: connected && model.volumeDownAvailable,
                    canIncrease: connected && model.volumeUpAvailable,
                    decrease: { model.changeVolume(up: false) },
                    increase: { model.changeVolume(up: true) }
                )
            case .unavailable:
                Label("Volume unavailable", systemImage: "speaker.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("This Apple TV isn't reporting volume controls.")
            }
        }
        .frame(height: 32)
    }

    // MARK: - Keyboard

    private var textEntry: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    Group {
                        if hideText {
                            SecureField("Type on Apple TV", text: $model.textDraft)
                        } else {
                            TextField("Type on Apple TV", text: $model.textDraft)
                        }
                    }
                    .textFieldStyle(.plain)
                    .focused($textFocused)
                    .onSubmit { model.sendText() }
                    .disabled(!connected || !model.keyboardAvailable || model.textSending)
                    .accessibilityLabel("Text to send to Apple TV")
                    // Keep the editor alive so typing can dismiss the receipt immediately.
                    .opacity(model.textSent ? 0 : 1)
                    .offset(y: !reduceMotion && model.textSent ? -4 : 0)

                    if model.textSent {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color(nsColor: .systemGreen).opacity(0.8))
                                .accessibilityHidden(true)
                            Text("Sent to Apple TV")
                        }
                        .allowsHitTesting(false)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
                    }
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: model.textSent)

                Button {
                    hideText.toggle()
                    textFocused = true
                } label: {
                    Image(systemName: hideText ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(hideText ? "Show text" : "Hide text")
                .accessibilityLabel(hideText ? "Show text" : "Hide text")

                Button { model.sendText() } label: {
                    ZStack {
                        Circle().fill(Color.accentColor.opacity(model.canSendText ? 1 : 0.12))
                        if model.textSending {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(model.canSendText ? .white : .secondary)
                        }
                    }
                    .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!model.canSendText)
                .help("Send text to Apple TV")
                .accessibilityLabel("Send text to Apple TV")
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.09), lineWidth: 0.5))

            if let error = textEntryError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var textEntryError: String? {
        if let error = model.textError { return error }
        if model.textDraft.unicodeScalars.count > 4096 { return "Use 4,096 characters or fewer." }
        return nil
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard connected && !textFocused else { return .ignored }
        switch press.key {
        case .upArrow: model.press("up")
        case .downArrow: model.press("down")
        case .leftArrow: model.press("left")
        case .rightArrow: model.press("right")
        case .return: model.press("select")
        case .delete: model.press("menu")
        case .space: model.playPause()
        default:
            switch press.characters {
            case "h": model.press("home")
            case "[": model.skip(-10)
            case "]": model.skip(10)
            default: return .ignored
            }
        }
        return .handled
    }

    private func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Components

struct Artwork: View {
    var image: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.quaternary.opacity(image == nil ? 1 : 0))
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "tv").font(.title2).foregroundStyle(.tertiary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(width: 60, height: 60)
    }
}

struct IconButton<Mark: View>: View {
    var size: CGFloat
    var hitSize: CGFloat? = nil
    var active = false
    var tint: Color?
    var help: String
    var action: () -> Void
    @ViewBuilder var mark: () -> Mark
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let diameter = hitSize ?? size + 16
        Button(action: action) {
            mark()
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(tint ?? (active ? Color.accentColor : Color.primary))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(.primary.opacity(hovering && isEnabled ? 0.1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .help(help)
    }
}

extension IconButton where Mark == Image {
    init(systemName: String, size: CGFloat, hitSize: CGFloat? = nil, active: Bool = false, tint: Color? = nil,
         help: String, action: @escaping () -> Void) {
        self.init(size: size, hitSize: hitSize, active: active, tint: tint, help: help, action: action) {
            Image(systemName: systemName)
        }
    }
}

private struct SkipButton: View {
    enum Direction: Double {
        case backward = -10
        case forward = 10
    }

    let direction: Direction
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweepCount = 0

    var body: some View {
        let backward = direction == .backward
        let shouldAnimate = !reduceMotion
        let help = backward ? "Back 10 seconds" : "Forward 10 seconds"
        let symbolSize: CGFloat = 32
        let ringCenterOffset: CGFloat = 1.5
        let rotationAnchor = UnitPoint(x: 0.5, y: 0.5 + ringCenterOffset / symbolSize)
        let symbol = Rectangle().fill(Color.primary)
            .frame(width: symbolSize, height: symbolSize)
            .mask {
                Image(systemName: backward ? "gobackward.10" : "goforward.10")
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.white)
            }
        let numeralMask = Rectangle().fill(.white).frame(width: 14, height: 11).offset(y: ringCenterOffset)
        IconButton(size: 24, hitSize: controlColumnWidth, help: help, action: {
            if shouldAnimate { sweepCount += 1 }
            action()
        }) {
            ZStack {
                // Keep the native numeral's placement on a stationary layer.
                symbol
                    .mask {
                        Rectangle().fill(.white)
                            .overlay { numeralMask.blendMode(.destinationOut) }
                            .compositingGroup()
                    }
                    .keyframeAnimator(initialValue: 0.0, trigger: sweepCount) { image, angle in
                        image.rotationEffect(.degrees(shouldAnimate ? angle : 0), anchor: rotationAnchor)
                    } keyframes: { _ in
                        KeyframeTrack(\.self) {
                            CubicKeyframe(backward ? -32.0 : 32.0, duration: 0.10)
                            CubicKeyframe(0.0, duration: 0.13)
                        }
                    }
                symbol.mask { numeralMask }
            }
            .accessibilityHidden(true)
        }
        .accessibilityLabel(help)
    }
}

struct VolumeStepButtons: View {
    var canDecrease: Bool
    var canIncrease: Bool
    var decrease: () -> Void
    var increase: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            IconButton(systemName: "minus", size: 14, help: "Volume Down", action: decrease)
                .disabled(!canDecrease)
                .accessibilityLabel("Volume Down")
                .frame(width: controlColumnWidth)
            Label("Volume", systemImage: "speaker.wave.2")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            IconButton(systemName: "plus", size: 14, help: "Volume Up", action: increase)
                .disabled(!canIncrease)
                .accessibilityLabel("Volume Up")
                .frame(width: controlColumnWidth)
        }
    }
}

struct Banner<Trailing: View>: View {
    var text: String
    var spinner: Bool
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            if spinner { ProgressView().controlSize(.mini) }
            Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension Banner where Trailing == EmptyView {
    init(text: String, spinner: Bool) {
        self.init(text: text, spinner: spinner) { EmptyView() }
    }
}

/// A thin capsule slider like the iOS Now Playing scrubber.
struct ScrubBar: View {
    var value: Double
    var enabled: Bool
    var onChanged: (Double) -> Void
    var onCommit: (Double) -> Void

    @State private var dragValue: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geo in
            let fraction = min(max(dragValue ?? value, 0), 1)
            let expanded = enabled && (hovering || dragValue != nil)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15))
                Capsule().fill(.primary.opacity(expanded ? 0.85 : 0.55))
                    .frame(width: geo.size.width * fraction)
            }
            .frame(height: expanded ? 9 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard enabled else { return }
                        let v = min(max(g.location.x / geo.size.width, 0), 1)
                        dragValue = v
                        onChanged(v)
                    }
                    .onEnded { g in
                        guard enabled else { return }
                        onCommit(min(max(g.location.x / geo.size.width, 0), 1))
                        dragValue = nil
                    }
            )
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: expanded)
        }
        .frame(height: 16)
    }
}

struct SettingsMenu: View {
    @EnvironmentObject var model: RemoteModel
    @Environment(\.showAbout) private var showAbout

    var body: some View {
        Menu {
            Button("About MenuRemote", action: showAbout)
            CheckForUpdatesButton()
            Divider()
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            Divider()
            Button("Reconnect") { model.reconnect() }
            Button("Switch Apple TV…") { model.showDevicePicker() }
            Divider()
            Button("Quit") { model.quit() }.keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
    }
}
