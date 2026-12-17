import AppKit
import SwiftUI

enum AppInformation {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MenuRemote"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    static let iconBackground = Bundle.main.url(forResource: "AboutLogoBackground", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
    static let bitcoinLogo = Bundle.main.url(forResource: "BitcoinMark", withExtension: "pdf")
        .flatMap { NSImage(contentsOf: $0) }

    static func releaseNotesURL(for version: String?) -> URL {
        let releases = URL(string: "https://github.com/nickkjolsing/menuremote/releases")!
        guard let version else { return releases }
        return releases.appendingPathComponent("tag").appendingPathComponent("v\(version)")
    }

    static let bitcoinAddress: String? = {
        let address = (Bundle.main.object(forInfoDictionaryKey: "MenuRemoteBitcoinAddress") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return address?.isEmpty == false ? address : nil
    }()
}

extension Color {
    /// The app's quiet purple accent, tuned for each appearance.
    static func menuRemotePurple(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.76, green: 0.59, blue: 0.89)
            : Color(red: 0.47, green: 0.25, blue: 0.65)
    }
}

/// Render the remote at the display's native resolution rather than shrinking a bitmap glyph.
struct AboutLogo: View {
    var background: NSImage
    var side: CGFloat = 76

    var body: some View {
        ZStack {
            Image(nsImage: background).resizable().interpolation(.high)
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: side * 470 / 1024, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

// MARK: - Settings

/// App identity, updates, and preferences in one calm window.
///
/// To add a preference, add a `SettingsToggleRow` (or a `SettingsRow` with any
/// accessory) to an existing `SettingsSection`, or start a new section. Rows within a
/// section are separated with `SettingsDivider`.
struct SettingsView<UpdateControl: View>: View {
    var name = AppInformation.name
    var version = AppInformation.version
    var iconBackground = AppInformation.iconBackground
    var bitcoinAddress = AppInformation.bitcoinAddress
    var bitcoinLogo = AppInformation.bitcoinLogo
    @Binding var launchAtLogin: Bool
    @Binding var mediaKeysEnabled: Bool
    @Binding var mediaKeysIncludeVolume: Bool
    var mediaKeysNeedAccess = false
    var openAccessibilitySettings: () -> Void = {}
    var updateControl: UpdateControl

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            hero
                .padding(.bottom, 24)
            VStack(spacing: 18) {
                SettingsSection("General") {
                    SettingsToggleRow(symbol: "power", title: "Open at Login", isOn: $launchAtLogin)
                }
                SettingsSection("Keyboard") {
                    SettingsToggleRow(symbol: "playpause.fill", title: "Media Keys",
                                      detail: "Play, pause, and skip on Apple TV with your keyboard's media keys while connected.",
                                      isOn: $mediaKeysEnabled)
                    if mediaKeysEnabled {
                        if mediaKeysNeedAccess {
                            AccessNotice(action: openAccessibilitySettings)
                                .padding(.horizontal, 12).padding(.bottom, 10)
                                .transition(.opacity)
                        }
                        SettingsDivider(inset: SettingsRow<EmptyView>.textInset)
                        SettingsToggleRow(title: "Include Volume Keys",
                                          detail: "Volume up and down adjust Apple TV instead of your Mac.",
                                          isOn: $mediaKeysIncludeVolume)
                            .padding(.leading, SettingsRow<EmptyView>.textInset - 12)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mediaKeysEnabled)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mediaKeysNeedAccess)
            }
            if let bitcoinAddress {
                BitcoinFooter(address: bitcoinAddress, logo: bitcoinLogo)
                    .padding(.top, 24)
            }
        }
        .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var hero: some View {
        VStack(spacing: 0) {
            if let iconBackground {
                AboutLogo(background: iconBackground, side: 64)
                    .padding(.bottom, 10)
            }
            Text(name).font(.system(size: 20, weight: .semibold, design: .rounded))
            HStack(spacing: 7) {
                Text(version.map { "Version \($0)" } ?? "Development build")
                Text("·").foregroundStyle(.tertiary)
                Link(destination: AppInformation.releaseNotesURL(for: version)) {
                    HStack(spacing: 3) {
                        Text("Release notes")
                        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .medium))
                    }
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.top, 5)
            updateControl
                .buttonStyle(InfoUpdateButtonStyle())
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A titled, rounded group of rows.
struct SettingsSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An icon, a title with optional explanation, and a trailing control.
struct SettingsRow<Accessory: View>: View {
    /// Where row text starts when the row has an icon; dependent rows indent to it.
    static var textInset: CGFloat { 12 + SettingsTile.side + 10 }

    var symbol: String?
    var tint: Color = .secondary
    var title: String
    var detail: String?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbol {
                SettingsTile(symbol: symbol, tint: tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// A switch row whose icon turns purple while the setting is on.
struct SettingsToggleRow: View {
    var symbol: String?
    var title: String
    var detail: String?
    @Binding var isOn: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsRow(symbol: symbol, tint: isOn ? .menuRemotePurple(colorScheme) : .secondary,
                    title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
    }
}

struct SettingsTile: View {
    static let side: CGFloat = 26
    var symbol: String
    var tint: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(tint.opacity(0.13))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(tint.opacity(0.10), lineWidth: 0.5))
            .overlay(Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tint))
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
    }
}

struct SettingsDivider: View {
    var inset: CGFloat = 12

    var body: some View {
        Rectangle().fill(.primary.opacity(0.07)).frame(height: 0.5)
            .padding(.leading, inset)
    }
}

private struct AccessNotice: View {
    var action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Media keys need Accessibility access.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Open Settings", action: action)
                .buttonStyle(InfoUpdateButtonStyle(compact: true))
                .fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct BitcoinFooter: View {
    var address: String
    var logo: NSImage?
    @State private var copyReceipt: UUID?

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(address, forType: .string) {
                copyReceipt = UUID()
            }
        } label: {
            HStack(spacing: 6) {
                if let logo {
                    Image(nsImage: logo).resizable().scaledToFit()
                        .frame(width: 13, height: 13)
                        .accessibilityHidden(true)
                }
                Text(address)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy Bitcoin address")
        .accessibilityLabel("Copy Bitcoin receiving address")
        .accessibilityValue(address)
        .overlay(alignment: .bottom) {
            if copyReceipt != nil {
                Label("Copied", systemImage: "checkmark")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .offset(y: 16)
                    .allowsHitTesting(false)
            }
        }
        .task(id: copyReceipt) {
            guard copyReceipt != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { copyReceipt = nil }
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            Rectangle().fill(.primary.opacity(0.07)).frame(height: 0.5)
        }
    }
}

// MARK: - Update button

struct InfoUpdateButton: View {
    var isEnabled = true
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle = 0.0

    var body: some View {
        Button {
            if !reduceMotion {
                withAnimation(.timingCurve(0.22, 0.7, 0.25, 1, duration: 0.7)) {
                    angle += 360
                }
            }
            action()
        } label: {
            InfoUpdateButtonLabel(angle: angle)
        }
        .buttonStyle(InfoUpdateButtonStyle())
        .disabled(!isEnabled)
    }
}

struct InfoUpdateButtonLabel: View {
    var angle = 0.0

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .rotationEffect(.degrees(angle))
                .accessibilityHidden(true)
            Text("Check for Updates")
        }
    }
}

/// A soft press and a small spring back, with the layout kept still.
struct InfoUpdateButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let purple = Color.menuRemotePurple(colorScheme)
        configuration.label
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(purple)
            .padding(.horizontal, compact ? 10 : 13).padding(.vertical, compact ? 5 : 9)
            .background(purple.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(purple.opacity(0.10), lineWidth: 0.5))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.975 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72),
                       value: configuration.isPressed)
    }
}

// MARK: - Window

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    private init() {}

    func show(content: @autoclosure () -> some View) {
        if window == nil {
            let hosting = NSHostingController(rootView: content())
            // The window follows the content's height as rows appear and disappear.
            hosting.sizingOptions = [.preferredContentSize]
            let window = SettingsWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable]
            window.title = "\(AppInformation.name) Settings"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
}

private struct ShowSettingsKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var showSettings: () -> Void {
        get { self[ShowSettingsKey.self] }
        set { self[ShowSettingsKey.self] = newValue }
    }
}
