import SwiftUI

private enum GlowTiming {
    static let linger = Duration.milliseconds(55)

    static func animation(isGlowing: Bool) -> Animation {
        .easeOut(duration: isGlowing ? 0.015 : 0.075)
    }
}

/// Siri Remote style click pad plus Back / TV / Play-Pause buttons.
struct DPadView: View {
    let isConnected: Bool
    let onPress: (String, Bool) -> Void
    let onPlayPause: () -> Void

    @State private var flash: Flash?

    private enum Control: String {
        case up, down, left, right, select, menu, home, playPause
    }

    private struct Flash: Equatable {
        let control: Control
        let id = UUID()
    }

    var body: some View {
        HStack(spacing: 22) {
            VStack(spacing: 0) {
                railButton("chevron.backward", label: "Back", control: .menu) {
                    press(.menu)
                }
                railDivider
                holdButton(.home, mark: .icon, label: "TV", help: "TV (H). Hold for Control Center.") {
                    railIcon("tv")
                }
                railDivider
                railButton("playpause.fill", label: "Play/Pause", control: .playPause) {
                    flash = Flash(control: .playPause)
                    onPlayPause()
                }
            }
            .background(Capsule().fill(.primary.opacity(0.055)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .clipShape(Capsule())
            .contentShape(Capsule())
            pad
        }
        .disabled(!isConnected)
        .opacity(isConnected ? 1 : 0.4)
        .padding(.vertical, 4)
        .task(id: flash) { [flash] in
            guard let flash else { return }
            do { try await Task.sleep(for: GlowTiming.linger) }
            catch { return }
            if self.flash == flash { self.flash = nil }
        }
    }

    private var railDivider: some View {
        Rectangle().fill(.primary.opacity(0.065)).frame(width: 22, height: 1)
    }

    private var pad: some View {
        ZStack {
            Circle().fill(.primary.opacity(0.045))
            Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.7)
            VStack {
                direction(.up)
                Spacer()
                direction(.down)
            }
            .padding(2)
            HStack {
                direction(.left)
                Spacer()
                direction(.right)
            }
            .padding(2)
            holdButton(.select, mark: .select, label: "Select", help: "Select (Return). Hold for the context menu.") {
                Circle().fill(LinearGradient(colors: [.primary.opacity(0.14), .primary.opacity(0.09)],
                                             startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.7))
            }
        }
        .frame(width: 144, height: 144)
    }

    private func direction(_ control: Control) -> some View {
        let label = control.rawValue.capitalized
        return holdButton(control, mark: .dot, label: label, help: "\(label) (arrow key). Supports press and hold.") {
            Circle().frame(width: 4, height: 4)
        }
    }

    private func holdButton<Label: View>(
        _ control: Control, mark: RemoteButtonMark, label: String, help: String, @ViewBuilder content: () -> Label
    ) -> some View {
        Button { press(control) } label: { content() }
            .buttonStyle(RemoteHoldButtonStyle(
                mark: mark,
                isFlashing: flash?.control == control,
                onHold: { onPress(control.rawValue, true) },
                onHoldRelease: { flash = Flash(control: control) }
            ))
            .accessibilityLabel(label)
            .help(help)
    }

    private func railButton(_ symbol: String, label: String, control: Control, action: @escaping () -> Void) -> some View {
        Button(action: action) { railIcon(symbol) }
            .buttonStyle(RailButtonStyle(isFlashing: flash?.control == control))
            .accessibilityLabel(label)
            .help(label)
    }

    private func railIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium))
    }

    private func press(_ control: Control) {
        flash = Flash(control: control)
        onPress(control.rawValue, false)
    }
}

private enum RemoteButtonMark {
    case select, dot, icon

    var size: CGSize {
        switch self {
        case .select: CGSize(width: 52, height: 52)
        case .dot: CGSize(width: 36, height: 36)
        case .icon: CGSize(width: 44, height: 46)
        }
    }

    var hitShape: AnyShape {
        self == .select ? AnyShape(Circle()) : AnyShape(Rectangle())
    }

    func contains(_ point: CGPoint) -> Bool {
        hitShape.path(in: CGRect(origin: .zero, size: size)).contains(point)
    }
}

/// Track the mouse press directly: on macOS, an exclusive long-press/tap
/// gesture can swallow a short click when the long press fails on mouse-up.
private struct RemoteHoldButtonStyle: PrimitiveButtonStyle {
    var mark: RemoteButtonMark
    var isFlashing: Bool
    var onHold: () -> Void
    var onHoldRelease: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        HoldButtonBody(configuration: configuration, style: self)
    }

    private struct HoldButtonBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let style: RemoteHoldButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @GestureState private var isPressed = false
        @State private var holdTask: Task<Void, Never>?
        @State private var didHold = false
        @State private var pointerInside = false

        var body: some View {
            let isGlowing = isEnabled && ((isPressed && pointerInside) || style.isFlashing)
            configuration.label
                .modifier(RemoteButtonAppearance(mark: style.mark, isGlowing: isGlowing))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isPressed) { _, pressed, _ in pressed = true }
                        .onChanged { value in
                            guard isEnabled else { return }
                            pointerInside = style.mark.contains(value.location)
                            if !pointerInside {
                                holdTask?.cancel()
                                holdTask = nil
                            } else if !didHold && holdTask == nil {
                                holdTask = Task { @MainActor in
                                    do { try await Task.sleep(for: .milliseconds(500)) }
                                    catch { return }
                                    guard !Task.isCancelled else { return }
                                    didHold = true
                                    style.onHold()
                                }
                            }
                        }
                        .onEnded { value in
                            let shouldActivate = isEnabled && style.mark.contains(value.location)
                            let held = didHold
                            cancelPress()
                            guard shouldActivate else { return }
                            if held { style.onHoldRelease() }
                            else { configuration.trigger() }
                        }
                )
                .onChange(of: isPressed) { _, pressed in
                    if !pressed { cancelPress() }
                }
                .onChange(of: isEnabled) { _, enabled in
                    if !enabled { cancelPress() }
                }
                .onDisappear { cancelPress() }
                .accessibilityAction { if isEnabled { configuration.trigger() } }
                .accessibilityAction(named: "Press and Hold") {
                    guard isEnabled else { return }
                    style.onHold()
                    style.onHoldRelease()
                }
        }

        private func cancelPress() {
            holdTask?.cancel()
            holdTask = nil
            didHold = false
            pointerInside = false
        }
    }
}

private struct RailButtonStyle: ButtonStyle {
    var isFlashing: Bool

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(RemoteButtonAppearance(mark: .icon, isGlowing: isEnabled && (configuration.isPressed || isFlashing)))
    }
}

private struct RemoteButtonAppearance: ViewModifier {
    var mark: RemoteButtonMark
    var isGlowing: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let label = content.frame(width: mark.size.width, height: mark.size.height)
        Group {
            if mark == .select {
                label.overlay {
                    Circle()
                        .fill(RadialGradient(colors: [.primary.opacity(0.24), .primary.opacity(0.04)],
                                             center: .center, startRadius: 0, endRadius: mark.size.width / 2))
                        .overlay { Circle().strokeBorder(.primary.opacity(0.28), lineWidth: 0.7) }
                        .shadow(color: .primary.opacity(0.16), radius: 5)
                        .opacity(isGlowing ? 1 : 0)
                        .allowsHitTesting(false)
                }
            } else {
                dotOrIcon(label)
            }
        }
        .contentShape(mark.hitShape)
        .animation(reduceMotion ? nil : GlowTiming.animation(isGlowing: isGlowing), value: isGlowing)
    }

    private func dotOrIcon(_ label: some View) -> some View {
        let haloRadius: CGFloat = mark == .dot ? 13 : 19
        return label
            .foregroundStyle(.primary.opacity(isGlowing ? 1 : (mark == .dot ? 0.65 : 0.85)))
            .shadow(color: .primary.opacity(isGlowing ? 0.38 : 0), radius: mark == .dot ? 2.5 : 3.5)
            .scaleEffect(!reduceMotion && isGlowing ? (mark == .dot ? 1.2 : 1.04) : 1)
            .background {
                Circle()
                    .fill(RadialGradient(stops: [
                        .init(color: .primary.opacity(mark == .dot ? 0.20 : 0.17), location: 0),
                        .init(color: .primary.opacity(0.05), location: 0.5),
                        .init(color: .primary.opacity(0), location: 1),
                    ], center: .center, startRadius: 0, endRadius: haloRadius))
                    .frame(width: 2 * haloRadius, height: 2 * haloRadius)
                    .opacity(isGlowing ? 1 : 0)
                    .allowsHitTesting(false)
            }
    }
}
