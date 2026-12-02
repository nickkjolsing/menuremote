// Native, offline design studies. Run: bash scripts/render_remote.sh
import AppKit
import SwiftUI

private struct RingSegment: Shape {
    let angle: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.addArc(center: center, radius: radius,
                    startAngle: .degrees(angle - 42), endAngle: .degrees(angle + 42), clockwise: false)
        path.addArc(center: center, radius: radius * 0.53,
                    startAngle: .degrees(angle + 42), endAngle: .degrees(angle - 42), clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct RemoteConcept: View {
    let variant: Int
    private var compact: Bool { variant == 3 }
    private var labeled: Bool { variant == 1 || compact }
    private var grouped: Bool { variant == 2 }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.10)).frame(height: 0.5)
                .padding(.horizontal, 16).padding(.top, 12)
            HStack(spacing: labeled ? 24 : 26) {
                VStack(spacing: grouped ? 0 : 10) {
                    action("chevron.backward", label: "Back")
                    if grouped { railDivider }
                    action("tv", label: "TV")
                    if grouped { railDivider }
                    action("playpause.fill", label: "Play")
                }
                .background {
                    if grouped {
                        Capsule().fill(.white.opacity(0.045))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    }
                }
                if compact { keys } else { pad }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 2)
        }
        .frame(width: 340, height: compact ? 180 : 200)
        .background(Color(white: 0.145))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.11), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
    }

    private var railDivider: some View {
        Rectangle().fill(.white.opacity(0.09)).frame(width: 22, height: 0.5)
    }

    private func action(_ symbol: String, label: String) -> some View {
        Button {} label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 20)
                if labeled {
                    Text(label).font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(.white.opacity(0.83))
            .padding(.horizontal, labeled ? 10 : 0)
            .frame(width: labeled ? 82 : 44, height: compact ? 34 : (grouped ? 46 : 38))
            .background {
                if !grouped {
                    RoundedRectangle(cornerRadius: labeled ? 11 : 19)
                        .fill(.white.opacity(0.055))
                        .overlay(RoundedRectangle(cornerRadius: labeled ? 11 : 19)
                            .strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label == "Play" ? "Play/Pause" : label)
    }

    private var pad: some View {
        ZStack {
            if grouped {
                ForEach(0..<4) { direction in
                    RingSegment(angle: Double(direction * 90))
                        .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.035)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(RingSegment(angle: Double(direction * 90))
                            .stroke(.white.opacity(0.10), lineWidth: 0.5))
                }
            } else if variant == 1 {
                RoundedRectangle(cornerRadius: 30).fill(.white.opacity(0.035))
                    .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(.white.opacity(0.12), lineWidth: 0.7))
            } else {
                Circle().fill(.white.opacity(0.035))
                    .overlay(Circle().strokeBorder(.white.opacity(0.13), lineWidth: 0.7))
                Circle().strokeBorder(.white.opacity(0.025), lineWidth: 1).padding(5)
            }
            center
            arrow("chevron.up").offset(y: -52)
            arrow("chevron.down").offset(y: 52)
            arrow("chevron.left").offset(x: -52)
            arrow("chevron.right").offset(x: 52)
        }
        .frame(width: 144, height: 144)
    }

    private var center: some View {
        Button {} label: {
            ZStack {
                RoundedRectangle(cornerRadius: labeled ? 15 : 27)
                    .fill(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.075)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: labeled ? 15 : 27)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
                Text(compact ? "OK" : "Select")
                    .font(.system(size: compact ? 10 : 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.80))
            }
            .frame(width: compact ? 38 : 52, height: compact ? 38 : 52)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Select; hold for context menu")
    }

    private func arrow(_ symbol: String, keycap: Bool = false) -> some View {
        Button {} label: {
            Image(systemName: symbol)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: compact ? 36 : 34, height: compact ? 36 : 34)
                .background {
                    if keycap {
                        RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.055))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private var keys: some View {
        ZStack {
            center
            arrow("chevron.up", keycap: true).offset(y: -43)
            arrow("chevron.down", keycap: true).offset(y: 43)
            arrow("chevron.left", keycap: true).offset(x: -43)
            arrow("chevron.right", keycap: true).offset(x: 43)
        }
        .frame(width: 124, height: 124)
    }
}

@main
private enum RenderRemote {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: "build/info-previews", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let model = RemoteModel(startAutomatically: false)
        model.phase = .connected
        let current = ImageRenderer(content: DPadView().environmentObject(model)
            .padding(24).frame(width: 340, height: 200)
            .background(Color(white: 0.145)).environment(\.colorScheme, .dark))
        current.scale = 3
        try save(current.nsImage!, to: output.appendingPathComponent("remote-current.png"))

        let canvas = NSSize(width: 800, height: 690)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: Int(canvas.width * 2), pixelsHigh: Int(canvas.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = canvas
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(srgbRed: 0.95, green: 0.945, blue: 0.94, alpha: 1).setFill()
        NSRect(origin: .zero, size: canvas).fill()
        text("A better remote", x: 40, y: 640, size: 25, weight: .semibold)
        text("Buttons on the left. Navigation on the right.", x: 40, y: 614, size: 12, secondary: true)
        let names = [
            ("01 / Refined wheel", "Familiar shape with a clearer Select button."),
            ("02 / Soft square", "Labeled controls and a rounded navigation pad."),
            ("03 / Segmented wheel", "Distinct arrow areas; grouped side buttons."),
            ("04 / Compact keys", "Separate buttons in a shorter section."),
        ]
        for index in 0..<4 {
            let renderer = ImageRenderer(content: RemoteConcept(variant: index))
            renderer.scale = 3
            let image = renderer.nsImage!
            try save(image, to: output.appendingPathComponent("remote-option-\(index + 1).png"))
            let x: CGFloat = index.isMultiple(of: 2) ? 40 : 420
            let top: CGFloat = index < 2 ? 588 : 316
            let height: CGFloat = index == 3 ? 180 : 200
            let rect = NSRect(x: x, y: top - height, width: 340, height: height)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.10)
            shadow.shadowBlurRadius = 14
            shadow.shadowOffset = NSSize(width: 0, height: -5)
            shadow.set()
            NSColor(white: 0.145, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            NSGraphicsContext.restoreGraphicsState()
            image.draw(in: rect)
            text(names[index].0, x: x, y: top - 228, size: 13, weight: .semibold)
            text(names[index].1, x: x, y: top - 247, size: 10.5, secondary: true)
        }
        NSGraphicsContext.restoreGraphicsState()
        let destination = output.appendingPathComponent("remote-options.png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination)
        print("Rendered \(destination.path)")
    }

    static func save(_ image: NSImage, to url: URL) throws {
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }

    static func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat,
                     weight: NSFont.Weight = .regular, secondary: Bool = false) {
        (value as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: secondary ? NSColor(white: 0.43, alpha: 1) : NSColor(white: 0.16, alpha: 1),
        ])
    }
}
