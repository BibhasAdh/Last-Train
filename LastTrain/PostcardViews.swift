import SwiftUI

// MARK: - Procedural illustrations

/// Minimal architectural silhouette for a postcard, drawn entirely with `Canvas`.
struct PostcardArtwork: View {
    let card: Postcard
    var locked: Bool = false

    var body: some View {
        Canvas { context, size in
            PostcardPainter.paint(card: card, locked: locked, in: &context, size: size)
        }
    }
}

enum PostcardPainter {
    private static let concrete = Color(hex: 0x1B1F27)
    private static let concreteLight = Color(hex: 0x2A2F39)
    private static let concreteEdge = Color(hex: 0x3A404C)
    private static let unlitWindow = Color(hex: 0x12151B)

    static func paint(card: Postcard, locked: Bool, in ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        let accent = locked ? Color.white.opacity(0.14) : card.route.color
        var rng = SeededRandom(seed: card.seed &* 0x9E37_79B9 &+ 17)

        // Night sky.
        let sky = Path(CGRect(origin: .zero, size: size))
        ctx.fill(sky, with: .linearGradient(Gradient(colors: [Color(hex: 0x0E121A), Color(hex: 0x06080C)]),
                                            startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        if !locked {
            for _ in 0..<14 {
                let r = rng.cg(0.5, 1.1)
                let p = CGPoint(x: rng.cg(0, w), y: rng.cg(0, h * 0.45))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: r, height: r)),
                         with: .color(.white.opacity(rng.unit() * 0.4 + 0.1)))
            }
        }

        switch card.art {
        case .bridge: bridge(&ctx, w, h, accent, &rng)
        case .windowGrid: windowGrid(&ctx, w, h, accent, &rng, locked)
        case .viaduct: viaduct(&ctx, w, h, accent, &rng)
        case .stairwell: stairwell(&ctx, w, h, accent, &rng)
        case .tower: tower(&ctx, w, h, accent, &rng)
        case .platform: platform(&ctx, w, h, accent, &rng)
        case .tunnel: tunnel(&ctx, w, h, accent, &rng)
        case .river: river(&ctx, w, h, accent, &rng)
        }

        // Low fog band.
        let fogRect = CGRect(x: 0, y: h * 0.78, width: w, height: h * 0.22)
        ctx.fill(Path(fogRect), with: .linearGradient(
            Gradient(colors: [Color(hex: 0x080A0F, opacity: 0), Color(hex: 0x080A0F, opacity: 0.85)]),
            startPoint: CGPoint(x: 0, y: fogRect.minY), endPoint: CGPoint(x: 0, y: fogRect.maxY)))
    }

    private static func glow(_ ctx: inout GraphicsContext, at center: CGPoint, radius: CGFloat, color: Color, strength: Double) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(
            Gradient(colors: [color.opacity(strength), color.opacity(0)]),
            center: center, startRadius: 0, endRadius: radius))
    }

    private static func miniTrain(_ ctx: inout GraphicsContext, x: CGFloat, y: CGFloat, length: CGFloat,
                                  height: CGFloat, accent: Color) {
        let body = Path(roundedRect: CGRect(x: x, y: y - height, width: length, height: height), cornerRadius: height * 0.3)
        ctx.fill(body, with: .color(concreteLight))
        let count = max(3, Int(length / (height * 1.2)))
        let step = length / CGFloat(count)
        for i in 0..<count {
            let win = CGRect(x: x + CGFloat(i) * step + step * 0.2, y: y - height * 0.72,
                             width: step * 0.6, height: height * 0.36)
            ctx.fill(Path(win), with: .color(Color(hex: 0xFFD59A).opacity(0.85)))
        }
        ctx.fill(Path(CGRect(x: x + length - height * 0.25, y: y - height * 0.8, width: height * 0.25, height: height * 0.6)),
                 with: .color(accent))
        glow(&ctx, at: CGPoint(x: x + length + height, y: y - height * 0.5), radius: height * 2.2, color: accent, strength: 0.35)
    }

    private static func bridge(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                               _ rng: inout SeededRandom) {
        let deckY = h * rng.cg(0.58, 0.64)
        var arch = Path()
        arch.move(to: CGPoint(x: w * 0.08, y: deckY))
        arch.addQuadCurve(to: CGPoint(x: w * 0.92, y: deckY), control: CGPoint(x: w * 0.5, y: h * rng.cg(0.08, 0.2)))
        ctx.stroke(arch, with: .color(concreteEdge), lineWidth: 2)
        for i in 1..<10 {
            let x = w * (0.08 + 0.084 * CGFloat(i))
            let t = (x - w * 0.08) / (w * 0.84)
            let archY = deckY - (deckY - h * 0.14) * 4 * t * (1 - t) * 0.92
            var hanger = Path()
            hanger.move(to: CGPoint(x: x, y: archY))
            hanger.addLine(to: CGPoint(x: x, y: deckY))
            ctx.stroke(hanger, with: .color(concreteLight), lineWidth: 0.7)
        }
        ctx.fill(Path(CGRect(x: 0, y: deckY, width: w, height: h * 0.035)), with: .color(concreteLight))
        for px in [0.2, 0.5, 0.8] {
            ctx.fill(Path(CGRect(x: w * px - w * 0.025, y: deckY, width: w * 0.05, height: h - deckY)), with: .color(concrete))
        }
        miniTrain(&ctx, x: w * rng.cg(0.15, 0.4), y: deckY, length: w * 0.3, height: h * 0.05, accent: accent)
        for i in 0..<6 {
            let y = deckY + h * 0.08 + CGFloat(i) * h * 0.035
            ctx.fill(Path(CGRect(x: w * rng.cg(0.1, 0.6), y: y, width: w * rng.cg(0.05, 0.2), height: 1)),
                     with: .color(accent.opacity(0.25)))
        }
    }

    private static func windowGrid(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                                   _ rng: inout SeededRandom, _ locked: Bool) {
        let blocks = 3
        var x = w * 0.04
        for b in 0..<blocks {
            let bw = w * rng.cg(0.22, 0.32)
            let top = h * rng.cg(0.12, 0.4)
            let rect = CGRect(x: x, y: top, width: bw, height: h - top)
            ctx.fill(Path(rect), with: .color(b == 1 ? concreteLight : concrete))
            let cols = 4, rows = 9
            let cw = bw / CGFloat(cols), rh = (h - top) / CGFloat(rows)
            for r in 0..<rows {
                for c in 0..<cols {
                    let lit = !locked && rng.unit() < 0.16
                    let win = CGRect(x: x + CGFloat(c) * cw + cw * 0.25, y: top + CGFloat(r) * rh + rh * 0.3,
                                     width: cw * 0.5, height: rh * 0.4)
                    ctx.fill(Path(win), with: .color(lit ? Color(hex: 0xFFD59A).opacity(0.9) : unlitWindow))
                }
            }
            x += bw + w * rng.cg(0.02, 0.06)
        }
        let litX = w * rng.cg(0.3, 0.6)
        glow(&ctx, at: CGPoint(x: litX, y: h * 0.5), radius: w * 0.12, color: accent, strength: 0.3)
    }

    private static func viaduct(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                                _ rng: inout SeededRandom) {
        let top = h * rng.cg(0.48, 0.56)
        ctx.fill(Path(CGRect(x: 0, y: top, width: w, height: h - top)), with: .color(concrete))
        let arches = 5
        let span = w / CGFloat(arches)
        for i in 0..<arches {
            let ax = CGFloat(i) * span + span * 0.15
            let aw = span * 0.7
            var cut = Path()
            cut.addRoundedRect(in: CGRect(x: ax, y: top + h * 0.08, width: aw, height: h), cornerSize: CGSize(width: aw / 2, height: aw / 2))
            ctx.fill(cut, with: .color(Color(hex: 0x07090D)))
        }
        ctx.fill(Path(CGRect(x: 0, y: top - 2, width: w, height: 2)), with: .color(concreteEdge))
        let trainX = w * rng.cg(0.1, 0.45)
        miniTrain(&ctx, x: trainX, y: top - 2, length: w * 0.34, height: h * 0.055, accent: accent)
        var beam = Path()
        let noseX = trainX + w * 0.34
        beam.move(to: CGPoint(x: noseX, y: top - h * 0.03))
        beam.addLine(to: CGPoint(x: min(w, noseX + w * 0.35), y: top - h * 0.1))
        beam.addLine(to: CGPoint(x: min(w, noseX + w * 0.35), y: top + h * 0.01))
        beam.closeSubpath()
        ctx.fill(beam, with: .color(Color(hex: 0xFFE9C4).opacity(0.12)))
    }

    private static func stairwell(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                                  _ rng: inout SeededRandom) {
        var stairs = Path()
        let steps = 7
        let base = h * 0.92
        stairs.move(to: CGPoint(x: 0, y: h))
        stairs.addLine(to: CGPoint(x: 0, y: base))
        for i in 0..<steps {
            let x0 = w * 0.08 * CGFloat(i)
            let y0 = base - h * 0.075 * CGFloat(i)
            stairs.addLine(to: CGPoint(x: x0 + w * 0.08, y: y0))
            stairs.addLine(to: CGPoint(x: x0 + w * 0.08, y: y0 - h * 0.075))
        }
        let landingY = base - h * 0.075 * CGFloat(steps)
        stairs.addLine(to: CGPoint(x: w, y: landingY))
        stairs.addLine(to: CGPoint(x: w, y: h))
        stairs.closeSubpath()
        ctx.fill(stairs, with: .color(concreteLight))
        ctx.fill(Path(CGRect(x: w * 0.72, y: h * 0.05, width: w * 0.28, height: landingY - h * 0.05)), with: .color(concrete))
        let lampX = w * rng.cg(0.6, 0.68)
        ctx.fill(Path(CGRect(x: lampX, y: landingY - h * 0.38, width: 1.5, height: h * 0.38)), with: .color(concreteEdge))
        glow(&ctx, at: CGPoint(x: lampX, y: landingY - h * 0.38), radius: w * 0.16, color: accent, strength: 0.5)
        let fx = w * rng.cg(0.3, 0.45)
        let fy = base - h * 0.075 * (fx / (w * 0.08)) - h * 0.02
        ctx.fill(Path(ellipseIn: CGRect(x: fx, y: fy - h * 0.13, width: h * 0.04, height: h * 0.04)), with: .color(.black))
        ctx.fill(Path(roundedRect: CGRect(x: fx - h * 0.005, y: fy - h * 0.09, width: h * 0.05, height: h * 0.09), cornerRadius: 2),
                 with: .color(.black))
    }

    private static func tower(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                              _ rng: inout SeededRandom) {
        let moon = CGPoint(x: w * rng.cg(0.15, 0.3), y: h * rng.cg(0.15, 0.25))
        glow(&ctx, at: moon, radius: h * 0.16, color: .white, strength: 0.18)
        ctx.fill(Path(ellipseIn: CGRect(x: moon.x - h * 0.05, y: moon.y - h * 0.05, width: h * 0.1, height: h * 0.1)),
                 with: .color(Color(hex: 0xF5F5F7).opacity(0.85)))
        let tx = w * rng.cg(0.5, 0.62)
        let tw = w * 0.14
        ctx.fill(Path(CGRect(x: tx, y: h * 0.08, width: tw, height: h)), with: .color(concreteLight))
        ctx.fill(Path(CGRect(x: tx + tw, y: h * 0.12, width: tw * 0.25, height: h)), with: .color(concrete))
        let winY = h * rng.cg(0.2, 0.32)
        ctx.fill(Path(CGRect(x: tx + tw * 0.35, y: winY, width: tw * 0.3, height: h * 0.05)), with: .color(accent))
        glow(&ctx, at: CGPoint(x: tx + tw * 0.5, y: winY + h * 0.025), radius: w * 0.1, color: accent, strength: 0.4)
        ctx.fill(Path(CGRect(x: 0, y: h * 0.7, width: w * 0.4, height: h * 0.3)), with: .color(concrete))
        ctx.fill(Path(CGRect(x: w * 0.8, y: h * 0.6, width: w * 0.2, height: h * 0.4)), with: .color(concrete))
    }

    private static func platform(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                                 _ rng: inout SeededRandom) {
        let floorY = h * 0.74
        ctx.fill(Path(CGRect(x: 0, y: floorY, width: w, height: h - floorY)), with: .color(concreteLight))
        ctx.fill(Path(CGRect(x: 0, y: floorY, width: w, height: 1.5)), with: .color(accent.opacity(0.6)))
        let canopyY = h * 0.2
        ctx.fill(Path(CGRect(x: w * 0.05, y: canopyY, width: w * 0.9, height: h * 0.04)), with: .color(concreteLight))
        for px in [0.15, 0.85] {
            ctx.fill(Path(CGRect(x: w * px, y: canopyY, width: 2, height: floorY - canopyY)), with: .color(concreteEdge))
        }
        let lampX = w * rng.cg(0.4, 0.6)
        var cone = Path()
        cone.move(to: CGPoint(x: lampX - w * 0.02, y: canopyY + h * 0.04))
        cone.addLine(to: CGPoint(x: lampX + w * 0.02, y: canopyY + h * 0.04))
        cone.addLine(to: CGPoint(x: lampX + w * 0.2, y: floorY))
        cone.addLine(to: CGPoint(x: lampX - w * 0.2, y: floorY))
        cone.closeSubpath()
        ctx.fill(cone, with: .linearGradient(Gradient(colors: [accent.opacity(0.35), accent.opacity(0.02)]),
                                             startPoint: CGPoint(x: 0, y: canopyY), endPoint: CGPoint(x: 0, y: floorY)))
        ctx.fill(Path(CGRect(x: lampX - w * 0.03, y: canopyY + h * 0.04, width: w * 0.06, height: 2)), with: .color(accent))
        let bx = w * rng.cg(0.2, 0.3)
        ctx.fill(Path(CGRect(x: bx, y: floorY - h * 0.06, width: w * 0.16, height: h * 0.02)), with: .color(.black))
        let fx = lampX + w * rng.cg(-0.08, 0.08)
        ctx.fill(Path(ellipseIn: CGRect(x: fx, y: floorY - h * 0.2, width: h * 0.045, height: h * 0.045)), with: .color(.black))
        ctx.fill(Path(roundedRect: CGRect(x: fx - h * 0.008, y: floorY - h * 0.155, width: h * 0.06, height: h * 0.155), cornerRadius: 2),
                 with: .color(.black))
    }

    private static func tunnel(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                               _ rng: inout SeededRandom) {
        ctx.fill(Path(CGRect(x: w * 0.1, y: h * 0.1, width: w * 0.8, height: h * 0.9)), with: .color(concreteLight))
        for i in 0..<6 {
            let x = w * 0.1 + CGFloat(i) * w * 0.16
            ctx.fill(Path(CGRect(x: x, y: h * 0.1, width: 1, height: h * 0.9)), with: .color(concrete))
        }
        let mouth = CGRect(x: w * 0.36, y: h * 0.42, width: w * 0.28, height: h * 0.58)
        var mouthPath = Path()
        mouthPath.addRoundedRect(in: mouth, cornerSize: CGSize(width: mouth.width / 2, height: mouth.width / 2))
        ctx.fill(mouthPath, with: .color(Color(hex: 0x030405)))
        let depth = rng.cg(0.55, 0.65)
        glow(&ctx, at: CGPoint(x: w * 0.5, y: h * depth), radius: w * 0.12, color: Color(hex: 0xFFE9C4), strength: 0.45)
        glow(&ctx, at: CGPoint(x: w * 0.5, y: h * depth), radius: w * 0.05, color: accent, strength: 0.8)
        for side in [-1.0, 1.0] {
            var rail = Path()
            rail.move(to: CGPoint(x: w * 0.5 + CGFloat(side) * w * 0.02, y: h * 0.66))
            rail.addLine(to: CGPoint(x: w * 0.5 + CGFloat(side) * w * 0.3, y: h))
            ctx.stroke(rail, with: .color(Color(hex: 0xA7AFBC).opacity(0.6)), lineWidth: 1)
        }
        ctx.fill(Path(CGRect(x: w * 0.3, y: h * 0.36, width: w * 0.4, height: 1.5)), with: .color(accent))
    }

    private static func river(_ ctx: inout GraphicsContext, _ w: CGFloat, _ h: CGFloat, _ accent: Color,
                              _ rng: inout SeededRandom) {
        let horizon = h * rng.cg(0.48, 0.55)
        var x: CGFloat = 0
        while x < w {
            let bw = w * rng.cg(0.04, 0.1)
            let bh = h * rng.cg(0.06, 0.24)
            ctx.fill(Path(CGRect(x: x, y: horizon - bh, width: bw, height: bh)), with: .color(concrete))
            if rng.unit() < 0.5 {
                ctx.fill(Path(CGRect(x: x + bw * 0.4, y: horizon - bh * 0.7, width: 1.5, height: 1.5)),
                         with: .color(Color(hex: 0xFFD59A).opacity(0.8)))
            }
            x += bw + w * 0.01
        }
        let bridgeY = horizon - h * 0.1
        ctx.fill(Path(CGRect(x: 0, y: bridgeY, width: w, height: h * 0.02)), with: .color(concreteLight))
        miniTrain(&ctx, x: w * rng.cg(0.2, 0.5), y: bridgeY, length: w * 0.22, height: h * 0.04, accent: accent)
        ctx.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)), with: .color(Color(hex: 0x080B10)))
        for i in 0..<10 {
            let y = horizon + h * 0.03 + CGFloat(i) * h * 0.04
            let len = w * rng.cg(0.04, 0.16)
            let rx = w * rng.cg(0.15, 0.75)
            ctx.fill(Path(CGRect(x: rx, y: y, width: len, height: 1)),
                     with: .color((i % 3 == 0 ? accent : Color(hex: 0xFFD59A)).opacity(0.35)))
        }
    }
}

// MARK: - Cards

struct PostcardCardView: View {
    let card: Postcard
    let record: UnlockedPostcard?
    var compact: Bool = false

    private var unlocked: Bool { record != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                PostcardArtwork(card: card, locked: !unlocked)
                if !unlocked {
                    Image(systemName: "lock")
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.4))
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))

            HStack(spacing: 6) {
                RouteEmblem(route: card.route, lineWidth: 1.2,
                            color: unlocked ? nil : Color.white.opacity(0.3))
                    .frame(width: 12, height: 12)
                Text(card.route.code)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(unlocked ? card.route.color : Color.white.opacity(0.35))
                Spacer(minLength: 4)
                Text(card.carriageLabel)
                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))
            }

            Text(unlocked ? card.title.uppercased() : "— — —")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.paperColor.opacity(unlocked ? 0.95 : 0.35))
                .lineLimit(1)

            if !compact {
                Text(unlocked ? card.note : "Route a flawless express to recover this postcard.")
                    .font(.system(size: 13, weight: .regular, design: .serif))
                    .italic()
                    .foregroundStyle(Palette.paperColor.opacity(unlocked ? 0.8 : 0.35))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panelColor))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(unlocked ? card.route.color.opacity(0.25) : Color.white.opacity(0.06), lineWidth: 1))
    }
}

/// Non-blocking slide-down strip shown for two seconds when a postcard unlocks mid-shift.
struct PostcardToast: View {
    let card: Postcard

    var body: some View {
        HStack(spacing: 12) {
            PostcardArtwork(card: card)
                .frame(width: 62, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    RouteEmblem(route: card.route, lineWidth: 1.2).frame(width: 10, height: 10)
                    Text("POSTCARD RECOVERED · \(card.carriageLabel)")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(card.route.color)
                }
                Text(card.title.uppercased())
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.paperColor)
                Text(card.note)
                    .font(.system(size: 11, design: .serif))
                    .italic()
                    .foregroundStyle(Palette.paperColor.opacity(0.75))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(card.route.color.opacity(0.45), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        .padding(.horizontal, 16)
    }
}

// MARK: - Dispatch Log

@MainActor
struct DispatchLogView: View {
    let save: SaveStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Postcard?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(PostcardLibrary.all) { card in
                            let record = save.record(for: card.id)
                            Button {
                                if record != nil { selected = card }
                            } label: {
                                PostcardCardView(card: card, record: record, compact: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(Palette.slateColor.ignoresSafeArea())
            .navigationTitle("Dispatch Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .tint(Palette.amberColor)
                }
            }
            .sheet(item: $selected) { card in
                PostcardDetailView(card: card, record: save.record(for: card.id))
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Palette.slateColor)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        let count = save.unlockedCount
        let total = PostcardLibrary.all.count
        return VStack(alignment: .leading, spacing: 10) {
            Text("RECOVERED \(String(format: "%02d", count)) / \(total)")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.amberColor)
            HStack(spacing: 3) {
                ForEach(0..<total, id: \.self) { i in
                    Capsule()
                        .fill(i < count ? Palette.amberColor : Color.white.opacity(0.1))
                        .frame(height: 3)
                }
            }
            Text("Every flawless express carries a story. Route them home to recover each passenger's postcard.")
                .font(.system(size: 13, design: .serif))
                .italic()
                .foregroundStyle(Palette.paperColor.opacity(0.6))
        }
    }
}

struct PostcardDetailView: View {
    let card: Postcard
    let record: UnlockedPostcard?

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd MMM yyyy · HH:mm"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardArtwork(card: card, locked: record == nil)
                    .aspectRatio(1.5, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 8) {
                    RouteEmblem(route: card.route, lineWidth: 1.5).frame(width: 18, height: 18)
                    Text("\(card.route.code) · \(card.carriageLabel)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(card.route.color)
                }
                Text(card.title.uppercased())
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.paperColor)
                Text(card.note)
                    .font(.system(size: 17, design: .serif))
                    .italic()
                    .foregroundStyle(Palette.paperColor.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if let record {
                    Text("RECOVERED \(Self.formatter.string(from: record.date).uppercased()) · \(record.routeName)")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.4))
                }
            }
            .padding(20)
        }
    }
}
