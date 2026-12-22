import SwiftUI
import UIKit

enum AppIconVariant: String, CaseIterable, Identifiable {
    case standard
    case dark
    case tinted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "Standard"
        case .dark: "Dark (iOS 18)"
        case .tinted: "Tinted (iOS 18)"
        }
    }

    var fileName: String { "LastTrain-AppIcon-\(rawValue)-1024.png" }
}

/// The LAST TRAIN badge: two diverging elevated tracks meeting inside a glowing amber switch
/// diamond. Drawn in a 1024-unit coordinate space and scaled to whatever size it is given.
struct AppIconArtwork: View {
    let variant: AppIconVariant

    var body: some View {
        Canvas { context, size in
            AppIconPainter.paint(variant, in: &context, size: size)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

enum AppIconPainter {
    static func paint(_ variant: AppIconVariant, in ctx: inout GraphicsContext, size: CGSize) {
        let s = min(size.width, size.height) / 1024
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        let full = CGRect(origin: .zero, size: CGSize(width: 1024 * s, height: 1024 * s))

        let white: Color
        let inactive: Color
        let amber: Color
        let pip: Color
        switch variant {
        case .standard:
            white = Color(hex: 0xF5F5F7)
            inactive = Color(hex: 0xF5F5F7)
            amber = Color(hex: 0xFF9F0A)
            pip = Color(hex: 0x30D158)
        case .dark:
            white = Color(hex: 0xF5F5F7)
            inactive = Color(hex: 0xF5F5F7, opacity: 0.92)
            amber = Color(hex: 0xFFB340)
            pip = Color(hex: 0x30D158)
        case .tinted:
            white = Color(white: 1)
            inactive = Color(white: 0.62)
            amber = Color(white: 1)
            pip = Color(white: 0.85)
        }

        // Background.
        switch variant {
        case .standard:
            ctx.fill(Path(full), with: .color(Color(hex: 0x07090D)))
            // Vertical architectural ribbing.
            var x: CGFloat = 0
            var odd = false
            while x < 1024 {
                if odd {
                    ctx.fill(Path(CGRect(x: x * s, y: 0, width: 32 * s, height: 1024 * s)),
                             with: .color(Color.white.opacity(0.018)))
                }
                ctx.fill(Path(CGRect(x: x * s, y: 0, width: max(1, 1.5 * s), height: 1024 * s)),
                         with: .color(Color.black.opacity(0.35)))
                x += 32
                odd.toggle()
            }
            // ~2% grain.
            var rng = SeededRandom(seed: 0x1C0_0A7)
            for _ in 0..<9000 {
                let gx = rng.cg(0, 1024), gy = rng.cg(0, 1024)
                let light = rng.unit() > 0.5
                ctx.fill(Path(CGRect(x: gx * s, y: gy * s, width: 2 * s, height: 2 * s)),
                         with: .color((light ? Color.white : Color.black).opacity(rng.unit() * 0.04 + 0.01)))
            }
            // Soft vignette.
            ctx.fill(Path(full), with: .radialGradient(
                Gradient(colors: [Color.clear, Color.black.opacity(0.55)]),
                center: pt(512, 520), startRadius: 300 * s, endRadius: 760 * s))
        case .dark:
            break
        case .tinted:
            ctx.fill(Path(full), with: .color(.black))
        }

        // Track geometry (kept inside the central safe area).
        let split = pt(512, 600)
        var stem = Path()
        stem.move(to: pt(512, 900))
        stem.addLine(to: split)

        var leftBranch = Path()
        leftBranch.move(to: split)
        leftBranch.addCurve(to: pt(300, 160), control1: pt(512, 470), control2: pt(320, 360))

        var rightBranch = Path()
        rightBranch.move(to: split)
        rightBranch.addCurve(to: pt(724, 160), control1: pt(512, 470), control2: pt(704, 360))

        let trackStyle = StrokeStyle(lineWidth: 40 * s, lineCap: .round, lineJoin: .round)

        // Sleepers on the stem.
        for y in [860.0, 800.0, 740.0] {
            ctx.fill(Path(roundedRect: CGRect(x: (512 - 48) * s, y: (CGFloat(y) - 6) * s, width: 96 * s, height: 12 * s),
                          cornerRadius: 6 * s),
                     with: .color(white.opacity(0.35)))
        }

        ctx.stroke(stem, with: .color(white), style: trackStyle)
        ctx.stroke(leftBranch, with: .color(inactive.opacity(variant == .tinted ? 1 : 0.9)), style: trackStyle)

        // Active branch glow.
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 30 * s))
            layer.stroke(rightBranch, with: .color(amber.opacity(0.85)),
                         style: StrokeStyle(lineWidth: 70 * s, lineCap: .round))
        }
        ctx.stroke(rightBranch, with: .color(amber), style: trackStyle)

        // Switch diamond.
        var diamond = Path()
        diamond.move(to: pt(512, 445))
        diamond.addLine(to: pt(667, 600))
        diamond.addLine(to: pt(512, 755))
        diamond.addLine(to: pt(357, 600))
        diamond.closeSubpath()
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 22 * s))
            layer.stroke(diamond, with: .color(amber.opacity(0.7)), lineWidth: 26 * s)
        }
        ctx.stroke(diamond, with: .color(amber), style: StrokeStyle(lineWidth: 14 * s, lineJoin: .miter))

        // Train nose at the split.
        let noseRect = CGRect(x: (512 - 34) * s, y: (600 - 22) * s, width: 68 * s, height: 44 * s)
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 20 * s))
            layer.fill(Path(roundedRect: noseRect.insetBy(dx: -10 * s, dy: -10 * s), cornerRadius: 16 * s),
                       with: .color(white.opacity(0.9)))
        }
        ctx.fill(Path(roundedRect: noseRect, cornerRadius: 10 * s), with: .color(white))

        // Open-track signal pip.
        let pipCenter = pt(842, 182)
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 18 * s))
            layer.fill(Path(ellipseIn: CGRect(x: pipCenter.x - 34 * s, y: pipCenter.y - 34 * s,
                                              width: 68 * s, height: 68 * s)),
                       with: .color(pip.opacity(0.8)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: pipCenter.x - 22 * s, y: pipCenter.y - 22 * s,
                                        width: 44 * s, height: 44 * s)),
                 with: .color(pip))
        ctx.stroke(Path(ellipseIn: CGRect(x: pipCenter.x - 42 * s, y: pipCenter.y - 42 * s,
                                          width: 84 * s, height: 84 * s)),
                   with: .color(pip.opacity(0.4)), lineWidth: 4 * s)
    }
}

enum AppIconExporter {
    /// Renders a variant at exactly 1024×1024 pixels.
    @MainActor
    static func renderPNG(_ variant: AppIconVariant) -> Data? {
        let content = AppIconArtwork(variant: variant)
            .frame(width: 1024, height: 1024)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        renderer.isOpaque = variant != .dark
        return renderer.uiImage?.pngData()
    }
}

/// Debug utility: previews the three icon variants and exports 1024×1024 PNGs to Documents,
/// with a share sheet for AirDrop / Save to Files.
@MainActor
struct AppIconGeneratorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var exported: [AppIconVariant: URL] = [:]
    @State private var message = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    ForEach(AppIconVariant.allCases) { variant in
                        VStack(spacing: 10) {
                            ZStack {
                                if variant == .dark {
                                    CheckerboardView()
                                }
                                AppIconArtwork(variant: variant)
                            }
                            .frame(width: 220, height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 50, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 50, style: .continuous)
                                .stroke(Color.white.opacity(0.1), lineWidth: 1))

                            Text(variant.title.uppercased())
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .tracking(2)
                                .foregroundStyle(Palette.paperColor.opacity(0.8))

                            if let url = exported[variant] {
                                ShareLink(item: url) {
                                    Label("Share PNG", systemImage: "square.and.arrow.up")
                                        .font(.system(size: 13, design: .monospaced))
                                }
                                .tint(Palette.amberColor)
                            }
                        }
                    }

                    Button {
                        exportAll()
                    } label: {
                        Text("EXPORT 1024×1024 PNGS")
                    }
                    .buttonStyle(TransitButtonStyle())

                    if !message.isEmpty {
                        Text(message)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.paperColor.opacity(0.6))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.slateColor.ignoresSafeArea())
            .navigationTitle("App Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .tint(Palette.amberColor)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func exportAll() {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            message = "Documents directory unavailable."
            return
        }
        var written: [String] = []
        for variant in AppIconVariant.allCases {
            guard let data = AppIconExporter.renderPNG(variant) else { continue }
            let url = directory.appendingPathComponent(variant.fileName)
            do {
                try data.write(to: url, options: .atomic)
                exported[variant] = url
                written.append(variant.fileName)
            } catch {
                message = "Failed to write \(variant.fileName): \(error.localizedDescription)"
            }
        }
        if !written.isEmpty {
            message = "Saved to Documents:\n" + written.joined(separator: "\n")
        }
    }
}

private struct CheckerboardView: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 12
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : cell
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)),
                                 with: .color(Color.white.opacity(0.06)))
                    x += cell * 2
                }
                y += cell
                row += 1
            }
        }
        .background(Color(white: 0.12))
    }
}

#Preview {
    AppIconGeneratorView()
}
