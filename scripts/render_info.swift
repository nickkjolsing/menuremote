// Render the real Settings view in light and dark, entirely offline.
// Run with: bash scripts/render_info.sh [--logo-check]
import AppKit
import SwiftUI

private let iconBackground = NSImage(contentsOfFile: "Support/AboutLogoBackground.png")!
private let bitcoinLogo = NSImage(contentsOfFile: "Support/BitcoinMark.pdf")!
private let version = (try? String(contentsOfFile: "version.txt", encoding: .utf8))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "—"
private let bitcoinAddress: String? = {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: "Support/Info.plist")),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { return nil }
    return plist["MenuRemoteBitcoinAddress"] as? String
}()

@main
private enum InfoPreviews {
    enum State: String, CaseIterable {
        case standard, needsAccess = "needs-access", mediaKeys = "media-keys"
    }

    @MainActor
    static func settings(_ state: State) -> some View {
        SettingsView(version: version, iconBackground: iconBackground, bitcoinAddress: bitcoinAddress,
                     bitcoinLogo: bitcoinLogo,
                     launchAtLogin: .constant(state != .standard),
                     mediaKeysEnabled: .constant(state != .standard),
                     mediaKeysIncludeVolume: .constant(false),
                     mediaKeysNeedAccess: state == .needsAccess,
                     updateControl: InfoUpdateButton {})
    }

    @MainActor
    static func snapshot<V: View>(_ view: V, dark: Bool = false, scale: CGFloat = 2) -> NSImage {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = scale
        return renderer.nsImage!
    }

    static func save(_ image: NSImage, to path: URL) throws {
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: path)
        print("Rendered \(path.path)")
    }

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: "build/info-previews", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("--logo-check") {
            for scale in 1...3 {
                try save(snapshot(AboutLogo(background: iconBackground), scale: CGFloat(scale)),
                         to: output.appendingPathComponent("logo-\(scale)x.png"))
            }
            return
        }
        for state in State.allCases {
            for dark in [false, true] {
                try save(snapshot(settings(state), dark: dark),
                         to: output.appendingPathComponent("settings-\(state.rawValue)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
