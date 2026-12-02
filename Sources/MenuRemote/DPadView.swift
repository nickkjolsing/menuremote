import SwiftUI

/// Siri Remote style click pad plus Back / TV / Play-Pause buttons.
struct DPadView: View {
    @EnvironmentObject var model: RemoteModel

    var body: some View {
        HStack(spacing: 22) {
            VStack(spacing: 0) {
                RailButton(systemName: "chevron.backward", label: "Back") { model.press("menu") }
                railDivider
                RailButton(systemName: "tv", label: "TV") { model.press("home") }
                railDivider
                RailButton(systemName: "playpause.fill", label: "Play/Pause") { model.playPause() }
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
    }

    private var railDivider: some View {
        Rectangle().fill(.primary.opacity(0.09)).frame(width: 22, height: 0.5)
    }

    private var pad: some View {
        ZStack {
            Circle().fill(.primary.opacity(0.045))
            Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.7)
            VStack {
                direction("up")
                Spacer()
                direction("down")
            }
            .padding(2)
            HStack {
                direction("left")
                Spacer()
                direction("right")
            }
            .padding(2)
            Button { model.press("select") } label: {
                Circle().fill(LinearGradient(colors: [.primary.opacity(0.14), .primary.opacity(0.09)],
                                             startPoint: .top, endPoint: .bottom))
                    .frame(width: 52, height: 52)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.7))
                    .contentShape(Circle())
            }
            .buttonStyle(SelectButtonStyle { model.press("select", hold: true) })
            .accessibilityLabel("Select")
            .help("Select (Return); press and hold for the context menu")
        }
        .frame(width: 144, height: 144)
    }

    private func direction(_ key: String) -> some View {
        Button { model.press(key) } label: {
            Circle().fill(.primary.opacity(0.65))
                .frame(width: 4, height: 4)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(key.capitalized)
        .help("\(key.capitalized) (arrow key)")
    }
}

/// Track the mouse press directly: on macOS, an exclusive long-press/tap
/// gesture can swallow a short click when the long press fails on mouse-up.
struct SelectButtonStyle: PrimitiveButtonStyle {
    var onHold: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        SelectButtonBody(configuration: configuration, onHold: onHold)
    }

    private struct SelectButtonBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let onHold: () -> Void
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @GestureState private var isPressed = false
        @State private var holdTask: Task<Void, Never>?
        @State private var didHold = false
        @State private var pointerInside = false

        var body: some View {
            configuration.label
                .scaleEffect(!reduceMotion && isPressed ? 0.97 : 1)
                .opacity(isPressed ? 0.9 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.23, dampingFraction: 0.8), value: isPressed)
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
                            let shouldTap = isEnabled && contains(value.location) && !didHold
                            cancelPress()
                            if shouldTap { configuration.trigger() }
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
                .accessibilityAction(named: "Press and Hold") { if isEnabled { onHold() } }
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
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: 44, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.23, dampingFraction: 0.8),
                       value: configuration.isPressed)
    }
}
