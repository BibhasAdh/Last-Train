import SwiftUI

// MARK: - Route emblems (single-stroke geometric marks drawn in a unit square)

private func unitPoint(_ rect: CGRect, _ u: CGFloat, _ v: CGFloat) -> CGPoint {
    CGPoint(x: rect.minX + u * rect.width, y: rect.minY + v * rect.height)
}

/// EXPRESS-A: a diamond inside a pair of square brackets.
struct ExpressAEmblem: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Left bracket
        p.move(to: unitPoint(rect, 0.27, 0.12))
        p.addLine(to: unitPoint(rect, 0.10, 0.12))
        p.addLine(to: unitPoint(rect, 0.10, 0.88))
        p.addLine(to: unitPoint(rect, 0.27, 0.88))
        // Right bracket
        p.move(to: unitPoint(rect, 0.73, 0.12))
        p.addLine(to: unitPoint(rect, 0.90, 0.12))
        p.addLine(to: unitPoint(rect, 0.90, 0.88))
        p.addLine(to: unitPoint(rect, 0.73, 0.88))
        // Diamond outline
        p.move(to: unitPoint(rect, 0.50, 0.27))
        p.addLine(to: unitPoint(rect, 0.73, 0.50))
        p.addLine(to: unitPoint(rect, 0.50, 0.73))
        p.addLine(to: unitPoint(rect, 0.27, 0.50))
        p.closeSubpath()
        return p
    }
}

/// Solid fill for the EXPRESS-A diamond.
struct EmblemDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: unitPoint(rect, 0.50, 0.27))
        p.addLine(to: unitPoint(rect, 0.73, 0.50))
        p.addLine(to: unitPoint(rect, 0.50, 0.73))
        p.addLine(to: unitPoint(rect, 0.27, 0.50))
        p.closeSubpath()
        return p
    }
}

/// NIGHT-B: a double forward chevron.
struct NightBEmblem: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: unitPoint(rect, 0.18, 0.18))
        p.addLine(to: unitPoint(rect, 0.48, 0.50))
        p.addLine(to: unitPoint(rect, 0.18, 0.82))
        p.move(to: unitPoint(rect, 0.50, 0.18))
        p.addLine(to: unitPoint(rect, 0.80, 0.50))
        p.addLine(to: unitPoint(rect, 0.50, 0.82))
        return p
    }
}

/// LAST-C: a hollow circle crossed by a horizontal rail bar.
struct LastCEmblem: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) * 0.28
        let c = unitPoint(rect, 0.5, 0.5)
        p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        p.move(to: unitPoint(rect, 0.06, 0.5))
        p.addLine(to: unitPoint(rect, 0.94, 0.5))
        return p
    }
}

/// Composite emblem view for a route, stroked with rounded 1.5 pt lines by default.
struct RouteEmblem: View {
    let route: RouteType
    var lineWidth: CGFloat = 1.5
    var color: Color? = nil

    var body: some View {
        let tint = color ?? route.color
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        ZStack {
            switch route {
            case .expressA:
                ExpressAEmblem().stroke(tint, style: style)
                EmblemDiamond().fill(tint)
            case .nightB:
                NightBEmblem().stroke(tint, style: style)
            case .lastC:
                LastCEmblem().stroke(tint, style: style)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Animated switch glyph

/// Both diverging branches of the Y (drawn faint).
private struct YBranchesShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: unitPoint(rect, 0.5, 0.56))
        p.addLine(to: unitPoint(rect, 0.22, 0.15))
        p.move(to: unitPoint(rect, 0.5, 0.56))
        p.addLine(to: unitPoint(rect, 0.78, 0.15))
        return p
    }
}

private struct YStemShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: unitPoint(rect, 0.5, 0.92))
        p.addLine(to: unitPoint(rect, 0.5, 0.56))
        return p
    }
}

/// The pivot arm, drawn vertically and rotated about the Y node.
private struct YArmShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: unitPoint(rect, 0.5, 0.56))
        p.addLine(to: unitPoint(rect, 0.5, 0.064))
        return p
    }
}

/// A minimal Y-node whose pivot arm physically swings left/right when the switch flips.
struct YSwitchGlyph: View {
    var isRight: Bool
    var tint: Color = Palette.amberColor
    var lineWidth: CGFloat = 1.5

    private var armAngle: Angle { .degrees(isRight ? 34.3 : -34.3) }

    var body: some View {
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        ZStack {
            YBranchesShape().stroke(Color.white.opacity(0.22), style: style)
            YStemShape().stroke(Palette.paperColor, style: style)
            YArmShape()
                .stroke(tint, style: style)
                .rotationEffect(armAngle, anchor: UnitPoint(x: 0.5, y: 0.56))
                .animation(.spring(response: 0.22, dampingFraction: 0.55), value: isRight)
            GeometryReader { geo in
                Circle()
                    .fill(tint)
                    .frame(width: lineWidth * 2.6, height: lineWidth * 2.6)
                    .position(x: geo.size.width * 0.5, y: geo.size.height * 0.56)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - HUD micro icons (SF Symbols, light weight)

enum HUDSymbol {
    static let log = "rectangle.stack"
    static let audioOn = "speaker.wave.2"
    static let audioOff = "speaker.slash"
    static let hapticsOn = "waveform.path"
    static let hapticsOff = "minus.circle"
    static let restart = "arrow.counterclockwise"
    static let pause = "pause"
    static let play = "play"
    static let icon = "app.badge"
    static let close = "xmark"
}

struct HUDIconButton: View {
    let systemName: String
    var dimmed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .light, design: .monospaced))
                .foregroundStyle(Palette.paperColor.opacity(dimmed ? 0.45 : 0.92))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.black.opacity(0.38)))
                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Monospaced transit-style capsule button.
struct TransitButtonStyle: ButtonStyle {
    var tint: Color = Palette.amberColor
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold, design: .monospaced))
            .tracking(2)
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .foregroundStyle(filled ? Color.black : tint)
            .background(Capsule().fill(filled ? tint : Color.black.opacity(0.45)))
            .overlay(Capsule().stroke(tint.opacity(filled ? 0 : 0.6), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

#Preview("Icons") {
    VStack(spacing: 24) {
        HStack(spacing: 24) {
            ForEach(RouteType.allCases) { route in
                RouteEmblem(route: route, lineWidth: 2).frame(width: 48, height: 48)
            }
        }
        HStack(spacing: 24) {
            YSwitchGlyph(isRight: false).frame(width: 48, height: 48)
            YSwitchGlyph(isRight: true).frame(width: 48, height: 48)
        }
    }
    .padding(40)
    .background(Palette.slateColor)
}
