import SwiftUI

@MainActor
struct ContentView: View {
    @State private var engine = GameEngine()
    @State private var showLog = false
    @State private var showIconGenerator = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            ZStack {
                GameSceneView(engine: engine,
                              hudTop: topInset + 92,
                              hudBottom: bottomInset + 96)
                    .ignoresSafeArea()

                FlashOverlay(color: .white, peak: 0.55, trigger: engine.expressPulse)
                FlashOverlay(color: Palette.redColor, peak: 0.45, trigger: engine.crashPulse)

                switch engine.phase {
                case .title:
                    TitleOverlay(engine: engine,
                                 showLog: $showLog,
                                 showIconGenerator: $showIconGenerator)
                        .transition(.opacity)
                case .playing:
                    HUDOverlay(engine: engine)
                        .transition(.opacity)
                case .paused:
                    ZStack {
                        HUDOverlay(engine: engine)
                        PauseOverlay(engine: engine)
                    }
                    .transition(.opacity)
                case .gameOver:
                    ShiftSummaryOverlay(engine: engine)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                LastSecondBadge(trigger: engine.lastSecondPulse)

                VStack {
                    if let card = engine.activeToast {
                        PostcardToast(card: card)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .padding(.top, engine.phase == .title ? 8 : 70)
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.3), value: engine.phase)
        }
        .background(Color(uiColor: Palette.fog).ignoresSafeArea())
        .onAppear { engine.start() }
        .onChange(of: engine.phase, initial: true) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .playing
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active { engine.pause() }
        }
        .statusBarHidden(engine.phase == .playing || engine.phase == .paused)
        .persistentSystemOverlays(engine.phase == .playing ? .hidden : .automatic)
        .sheet(isPresented: $showLog) {
            DispatchLogView(save: engine.save)
        }
        .sheet(isPresented: $showIconGenerator) {
            AppIconGeneratorView()
        }
    }
}

// MARK: - Effects

/// Full-screen colour flash that fires every time `trigger` changes.
private struct FlashOverlay: View {
    let color: Color
    let peak: Double
    let trigger: Int

    var body: some View {
        color
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .keyframeAnimator(initialValue: 0.0, trigger: trigger) { content, value in
                content.opacity(value)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(peak, duration: 0.03)
                    CubicKeyframe(0.0, duration: 0.42)
                }
            }
    }
}

private struct BadgeValues {
    var opacity: Double = 0
    var scale: Double = 0.8
}

/// "LAST-SECOND" micro-flash for perfect switch timing.
private struct LastSecondBadge: View {
    let trigger: Int

    var body: some View {
        Text("LAST-SECOND  +50")
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .tracking(3)
            .foregroundStyle(Color.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Palette.paperColor))
            .shadow(color: Palette.amberColor.opacity(0.8), radius: 16)
            .allowsHitTesting(false)
            .keyframeAnimator(initialValue: BadgeValues(), trigger: trigger) { content, value in
                content
                    .opacity(value.opacity)
                    .scaleEffect(value.scale)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.05)
                    LinearKeyframe(1, duration: 0.5)
                    CubicKeyframe(0, duration: 0.3)
                }
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.08, duration: 0.18, spring: .bouncy)
                    CubicKeyframe(1.0, duration: 0.67)
                }
            }
            .offset(y: -120)
    }
}

// MARK: - Title

@MainActor
private struct TitleOverlay: View {
    let engine: GameEngine
    @Binding var showLog: Bool
    @Binding var showIconGenerator: Bool

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(uiColor: Palette.fog).opacity(0.92), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 260)
                Spacer()
                LinearGradient(colors: [.clear, Color(uiColor: Palette.fog).opacity(0.95)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 340)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text("LAST TRAIN")
                        .font(.system(size: 44, weight: .black, design: .monospaced))
                        .tracking(6)
                        .foregroundStyle(Palette.paperColor)
                        .shadow(color: Palette.amberColor.opacity(0.35), radius: 18)
                    Text("MIDNIGHT DISPATCH  ·  LINE 00")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(Palette.amberColor)
                    HStack(spacing: 14) {
                        ForEach(RouteType.allCases) { route in
                            RouteEmblem(route: route, lineWidth: 1.5).frame(width: 16, height: 16)
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(.top, 36)

                Spacer()

                VStack(spacing: 22) {
                    HStack(spacing: 26) {
                        StatColumn(label: "BEST", value: "\(engine.save.highScore)")
                        StatColumn(label: "COMBO", value: "\(engine.save.longestCombo)")
                        StatColumn(label: "POSTCARDS",
                                   value: "\(engine.save.unlockedCount)/\(PostcardLibrary.all.count)")
                    }

                    Button {
                        engine.startShift()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: HUDSymbol.play)
                                .font(.system(size: 13, weight: .light))
                            Text("START SHIFT")
                        }
                    }
                    .buttonStyle(TransitButtonStyle())

                    HStack(spacing: 14) {
                        HUDIconButton(systemName: HUDSymbol.log) { showLog = true }
                        HUDIconButton(systemName: engine.save.audioEnabled ? HUDSymbol.audioOn : HUDSymbol.audioOff,
                                      dimmed: !engine.save.audioEnabled) { engine.toggleAudio() }
                        HUDIconButton(systemName: engine.save.hapticsEnabled ? HUDSymbol.hapticsOn : HUDSymbol.hapticsOff,
                                      dimmed: !engine.save.hapticsEnabled) { engine.toggleHaptics() }
                        #if DEBUG
                        HUDIconButton(systemName: HUDSymbol.icon) { showIconGenerator = true }
                        #endif
                    }

                    Text("TAP A JUNCTION TO THROW THE SWITCH.\nMATCH EACH TRAIN TO ITS PLATFORM.")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .tracking(1.5)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.paperColor.opacity(0.45))
                }
                .padding(.bottom, 28)
            }
        }
    }
}

private struct StatColumn: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(2)
                .foregroundStyle(Palette.paperColor.opacity(0.45))
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.paperColor)
                .monospacedDigit()
        }
    }
}

// MARK: - HUD

@MainActor
private struct HUDOverlay: View {
    let engine: GameEngine

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SCORE")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(Palette.paperColor.opacity(0.5))
                    Text("\(engine.score)")
                        .font(.system(size: 26, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.paperColor)
                        .contentTransition(.numericText(value: Double(engine.score)))
                        .animation(.snappy(duration: 0.25), value: engine.score)
                    Text("SHIFT \(String(format: "%02d", engine.shift)) · \(engine.trainsSaved) SAVED")
                        .font(.system(size: 9, weight: .regular, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(Palette.amberColor.opacity(0.8))
                }
                .frame(minWidth: 110, alignment: .leading)

                Spacer(minLength: 0)

                ComboPill(multiplier: engine.multiplier, streak: engine.streak, overdrive: engine.isOverdrive)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    HUDIconButton(systemName: engine.save.audioEnabled ? HUDSymbol.audioOn : HUDSymbol.audioOff,
                                  dimmed: !engine.save.audioEnabled) { engine.toggleAudio() }
                    HUDIconButton(systemName: engine.save.hapticsEnabled ? HUDSymbol.hapticsOn : HUDSymbol.hapticsOff,
                                  dimmed: !engine.save.hapticsEnabled) { engine.toggleHaptics() }
                    HUDIconButton(systemName: HUDSymbol.pause) { engine.pause() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            Spacer()

            HStack(spacing: 18) {
                ForEach(Array(engine.switchStates.enumerated()), id: \.offset) { index, state in
                    JunctionChip(index: index, isRight: state == .right) {
                        engine.flip(junction: index)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    ForEach(RouteType.allCases) { route in
                        VStack(spacing: 3) {
                            RouteEmblem(route: route, lineWidth: 1.3).frame(width: 14, height: 14)
                            Text(route.stationLetter)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(route.color)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.black.opacity(0.35)))
                .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

private struct ComboPill: View {
    let multiplier: Int
    let streak: Int
    let overdrive: Bool

    private var filled: Int { overdrive ? Tuning.comboStep : streak % Tuning.comboStep }

    var body: some View {
        VStack(spacing: 5) {
            Text(overdrive ? "OVERDRIVE" : "\(multiplier)×")
                .font(.system(size: overdrive ? 13 : 18, weight: .bold, design: .monospaced))
                .tracking(overdrive ? 2 : 0)
                .foregroundStyle(overdrive ? Palette.amberColor : Palette.paperColor)
                .contentTransition(.numericText())
            HStack(spacing: 3) {
                ForEach(0..<Tuning.comboStep, id: \.self) { i in
                    Capsule()
                        .fill(i < filled ? Palette.amberColor : Color.white.opacity(0.15))
                        .frame(width: 8, height: 3)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(overdrive ? Palette.amberColor.opacity(0.16) : Color.black.opacity(0.38)))
        .overlay(Capsule().stroke(Palette.amberColor.opacity(overdrive ? 0.9 : 0.3), lineWidth: 1))
        .shadow(color: Palette.amberColor.opacity(overdrive ? 0.6 : 0), radius: 12)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: multiplier)
        .animation(.easeOut(duration: 0.2), value: streak)
        .animation(.easeInOut(duration: 0.4), value: overdrive)
    }
}

private struct JunctionChip: View {
    let index: Int
    let isRight: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                YSwitchGlyph(isRight: isRight, lineWidth: 1.5)
                    .frame(width: 26, height: 26)
                Text("J\(index + 1)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.paperColor.opacity(0.7))
            }
            .frame(width: 52, height: 56)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.38)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pause

@MainActor
private struct PauseOverlay: View {
    let engine: GameEngine

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("PAUSED")
                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                    .tracking(6)
                    .foregroundStyle(Palette.paperColor)
                Text("THE LINE HOLDS ITS BREATH")
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(Palette.amberColor.opacity(0.8))
                    .padding(.bottom, 10)
                Button {
                    engine.resume()
                } label: {
                    Label("RESUME", systemImage: HUDSymbol.play)
                }
                .buttonStyle(TransitButtonStyle())
                Button {
                    engine.restart()
                } label: {
                    Label("RESTART SHIFT", systemImage: HUDSymbol.restart)
                }
                .buttonStyle(TransitButtonStyle(filled: false))
                Button {
                    engine.returnToTitle()
                } label: {
                    Text("END SHIFT")
                }
                .buttonStyle(TransitButtonStyle(tint: Palette.paperColor, filled: false))
            }
        }
    }
}

// MARK: - Summary

@MainActor
private struct ShiftSummaryOverlay: View {
    let engine: GameEngine

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text("SHIFT TERMINATED")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .tracking(4)
                            .foregroundStyle(Palette.redColor)
                        Text(engine.endReason.uppercased())
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .tracking(1)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Palette.paperColor.opacity(0.6))
                    }

                    VStack(spacing: 4) {
                        Text("\(engine.score)")
                            .font(.system(size: 48, weight: .black, design: .monospaced))
                            .foregroundStyle(Palette.paperColor)
                        if engine.isNewBest {
                            Text("NEW BEST")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .tracking(3)
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Palette.amberColor))
                        }
                    }

                    HStack(spacing: 22) {
                        StatColumn(label: "SAVED", value: "\(engine.trainsSaved)")
                        StatColumn(label: engine.isNewComboBest ? "MAX COMBO ★" : "MAX COMBO", value: "\(engine.maxCombo)")
                        StatColumn(label: "SHIFT", value: String(format: "%02d", engine.shift))
                    }

                    if !engine.runUnlocks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("POSTCARDS RECOVERED")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .tracking(2)
                                .foregroundStyle(Palette.amberColor)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(engine.runUnlocks) { card in
                                        PostcardCardView(card: card, record: engine.save.record(for: card.id))
                                            .frame(width: 220)
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            engine.restart()
                        } label: {
                            Label("RESTART", systemImage: HUDSymbol.restart)
                        }
                        .buttonStyle(TransitButtonStyle())
                        Button {
                            engine.returnToTitle()
                        } label: {
                            Text("TITLE")
                        }
                        .buttonStyle(TransitButtonStyle(tint: Palette.paperColor, filled: false))
                    }
                    .padding(.top, 4)
                }
                .padding(24)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.panelColor.opacity(0.95)))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
                .padding(.horizontal, 18)
                .padding(.vertical, 40)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
