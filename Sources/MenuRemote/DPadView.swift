import SwiftUI

private enum GlowTiming {
    static let linger = Duration.milliseconds(55)

    static func animation(isGlowing: Bool) -> Animation {
        .easeOut(duration: isGlowing ? 0.015 : 0.075)
    }
}

/// Siri Remote style click pad plus Back / TV / Play-Pause buttons.
struct DPadView: View {
    @EnvironmentObject var model: RemoteModel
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
                RailButton(systemName: "chevron.backward", label: "Back", isFlashing: flash?.control == .menu) {
                    press(.menu)
                }
                railDivider
                RailButton(systemName: "tv", label: "TV", isFlashing: flash?.control == .home) {
                    press(.home)
                }
                railDivider
                RailButton(systemName: "playpause.fill", label: "Play/Pause", isFlashing: flash?.control == .playPause) {
                    flash = Flash(control: .playPause)
                    model.playPause()
                }
            }
            .background(Capsule().fill(.primary.opacity(0.055)))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .clipShape(Capsule())
            .contentShape(Capsule())
            pad
        }
        .disabled(!model.isConnected)
        .opacity(model.isConnected ? 1 : 0.4)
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
            Button { press(.select) } label: {
                Circle().fill(LinearGradient(colors: [.primary.opacity(0.14), .primary.opacity(0.09)],
                                             startPoint: .top, endPoint: .bottom))
                    .frame(width: 52, height: 52)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.7))
                    .contentShape(Circle())
            }
            .buttonStyle(SelectButtonStyle(
                isFlashing: flash?.control == .select,
                onHold: { model.press(Control.select.rawValue, hold: true) },
                onHoldRelease: { flash = Flash(control: .select) }
            ))
            .accessibilityLabel("Select")
            .help("Select (Return); press and hold for the context menu")
        }
        .frame(width: 144, height: 144)
    }

    private func direction(_ control: Control) -> some View {
        Button { press(control) } label: {
            Circle()
                .frame(width: 4, height: 4)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(DotGlowButtonStyle(mark: .dot, isFlashing: flash?.control == control))
        .accessibilityLabel(control.rawValue.capitalized)
        .help("\(control.rawValue.capitalized) (arrow key)")
    }

    private func press(_ control: Control) {
        flash = Flash(control: control)
        model.press(control.rawValue)
    }
}

/// Track the mouse press directly: on macOS, an exclusive long-press/tap
/// gesture can swallow a short click when the long press fails on mouse-up.
struct SelectButtonStyle: PrimitiveButtonStyle {
    var isFlashing: Bool
    var onHold: () -> Void
    var onHoldRelease: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        SelectButtonBody(configuration: configuration, isFlashing: isFlashing,
                         onHold: onHold, onHoldRelease: onHoldRelease)
    }

    private struct SelectButtonBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let isFlashing: Bool
        let onHold: () -> Void
        let onHoldRelease: () -> Void
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @GestureState private var isPressed = false
        @State private var holdTask: Task<Void, Never>?
        @State private var didHold = false
        @State private var pointerInside = false

        var body: some View {
            let isGlowing = isEnabled && ((isPressed && pointerInside) || isFlashing)
            configuration.label
                .overlay {
                    Circle()
                        .fill(RadialGradient(colors: [.primary.opacity(0.24), .primary.opacity(0.04)],
                                             center: .center, startRadius: 0, endRadius: 26))
                        .overlay { Circle().strokeBorder(.primary.opacity(0.28), lineWidth: 0.7) }
                        .shadow(color: .primary.opacity(0.16), radius: 5)
                        .opacity(isGlowing ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .animation(reduceMotion ? nil : GlowTiming.animation(isGlowing: isGlowing), value: isGlowing)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isPressed) { _, pressed, _ in pressed = true }
                        .onChanged { value in
                            guard isEnabled else { return }
                            pointerInside = contains(value.location)
                            if holdTask == nil {
                                holdTask = Task { @MainActor in
                                    do { try await Task.sleep(for: .milliseconds(500)) }
                                    catch { return }
                                    guard isEnabled && pointerInside else { return }
                                    didHold = true
                                    onHold()
                                }
                            }
                        }
                        .onEnded { value in
                            let shouldActivate = isEnabled && contains(value.location)
                            let held = didHold
                            cancelPress()
                            guard shouldActivate else { return }
                            if held { onHoldRelease() }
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
                    onHold()
                    onHoldRelease()
                }
        }

        private func contains(_ point: CGPoint) -> Bool {
            hypot(point.x - 26, point.y - 26) <= 26
        }

        private func cancelPress() {
            holdTask?.cancel()
            holdTask = nil
            didHold = false
            pointerInside = false
        }
    }
}

private struct RailButton: View {
    var systemName: String
    var label: String
    var isFlashing: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 44, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(DotGlowButtonStyle(mark: .icon, isFlashing: isFlashing))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct DotGlowButtonStyle: ButtonStyle {
    enum Mark { case dot, icon }

    var mark: Mark
    var isFlashing: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isGlowing = isEnabled && (configuration.isPressed || isFlashing)
        let haloRadius: CGFloat = mark == .dot ? 13 : 19
        configuration.label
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
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : GlowTiming.animation(isGlowing: isGlowing), value: isGlowing)
    }
}
