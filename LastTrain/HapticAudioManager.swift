import AVFoundation
import CoreHaptics
import UIKit

// MARK: - Real-time synth core (render thread)

enum SynthEventKind {
    case chime
    case sparkle
    case clack
    case tick
    case thump
    case crunch
}

struct SynthEvent {
    var kind: SynthEventKind
    var frequency: Float = 440
    var amplitude: Float = 0.3
    var delay: Float = 0
}

/// Procedural synthesizer: ambient midnight drone + wind, plus a small voice pool for one-shot
/// game sounds. Events are handed to the render thread through a lock-protected queue.
final class SynthCore: @unchecked Sendable {
    private struct Voice {
        var active = false
        var kind: SynthEventKind = .chime
        var freq: Float = 440
        var amp: Float = 0
        var phase: Float = 0
        var phase2: Float = 0
        var time: Float = 0
        var duration: Float = 1
        var delay: Float = 0
        var filter: Float = 0
    }

    private let lock = NSLock()
    private var pending: [SynthEvent] = []
    private var sharedWarmth: Float = 0

    // Render-thread state.
    private var voices = [Voice](repeating: Voice(), count: 24)
    private let sampleRate: Float
    private var noiseState: UInt32 = 0x1234_5678
    private var dronePhaseA: Float = 0
    private var dronePhaseB: Float = 0
    private var dronePhaseC: Float = 0
    private var chordPhases: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var windLow1: Float = 0
    private var windLow2: Float = 0
    private var lfoPhase: Float = 0
    private var warmth: Float = 0
    private var droneLevel: Float = 0

    init(sampleRate: Double) {
        self.sampleRate = Float(sampleRate > 0 ? sampleRate : 44_100)
        pending.reserveCapacity(64)
    }

    func enqueue(_ event: SynthEvent) {
        lock.lock()
        if pending.count < 64 { pending.append(event) }
        lock.unlock()
    }

    func setWarmth(_ value: Float) {
        lock.lock()
        sharedWarmth = min(max(value, 0), 1)
        lock.unlock()
    }

    func makeSourceNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] _, _, frameCount, bufferList -> OSStatus in
            self.render(frameCount: Int(frameCount), bufferList: bufferList)
            return noErr
        }
    }

    private func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>) {
        lock.lock()
        if !pending.isEmpty {
            for event in pending { startVoice(event) }
            pending.removeAll(keepingCapacity: true)
        }
        let targetWarmth = sharedWarmth
        lock.unlock()

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let left: UnsafeMutablePointer<Float>? = buffers.count > 0
            ? buffers[0].mData?.assumingMemoryBound(to: Float.self) : nil
        let right: UnsafeMutablePointer<Float>? = buffers.count > 1
            ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil

        let dt = 1 / sampleRate
        let twoPi = Float.pi * 2

        for frame in 0..<frameCount {
            warmth += (targetWarmth - warmth) * 0.00004
            if droneLevel < 1 { droneLevel = min(1, droneLevel + dt * 0.25) }

            // Low midnight hum: detuned root + fifth.
            dronePhaseA = wrap(dronePhaseA + 55.0 * dt)
            dronePhaseB = wrap(dronePhaseB + 55.35 * dt)
            dronePhaseC = wrap(dronePhaseC + 82.4 * dt)
            var sample = (sinf(twoPi * dronePhaseA)
                          + sinf(twoPi * dronePhaseB) * 0.8
                          + sinf(twoPi * dronePhaseC) * 0.32) * 0.032 * droneLevel

            // Overdrive chord swell (A major add9, warm).
            if warmth > 0.001 {
                chordPhases.0 = wrap(chordPhases.0 + 110.0 * dt)
                chordPhases.1 = wrap(chordPhases.1 + 138.59 * dt)
                chordPhases.2 = wrap(chordPhases.2 + 164.81 * dt)
                chordPhases.3 = wrap(chordPhases.3 + 246.94 * dt)
                let chord = sinf(twoPi * chordPhases.0)
                    + sinf(twoPi * chordPhases.1) * 0.8
                    + sinf(twoPi * chordPhases.2) * 0.7
                    + sinf(twoPi * chordPhases.3) * 0.35
                sample += chord * 0.018 * warmth
            }

            // Wind: two-pole low-passed noise with a slow cutoff LFO.
            lfoPhase = wrap(lfoPhase + 0.06 * dt)
            let cutoff: Float = 0.0035 + 0.003 * (sinf(twoPi * lfoPhase) + 1)
            windLow1 += (noise() - windLow1) * cutoff
            windLow2 += (windLow1 - windLow2) * cutoff
            sample += windLow2 * 1.6 * droneLevel

            for i in voices.indices where voices[i].active {
                sample += renderVoice(&voices[i], dt: dt)
            }

            let out = tanhf(sample * 1.1) * 0.9
            left?[frame] = out
            right?[frame] = out
        }
    }

    @inline(__always) private func wrap(_ p: Float) -> Float {
        p >= 1 ? p - 1 : p
    }

    @inline(__always) private func noise() -> Float {
        noiseState ^= noiseState << 13
        noiseState ^= noiseState >> 17
        noiseState ^= noiseState << 5
        return Float(noiseState) / Float(UInt32.max) * 2 - 1
    }

    private func startVoice(_ event: SynthEvent) {
        var index = voices.firstIndex { !$0.active }
        if index == nil {
            // Steal the voice that has played the longest.
            var oldest = 0
            for i in voices.indices where voices[i].time > voices[oldest].time { oldest = i }
            index = oldest
        }
        guard let i = index else { return }
        var v = Voice()
        v.active = true
        v.kind = event.kind
        v.freq = event.frequency
        v.amp = event.amplitude
        v.delay = event.delay
        switch event.kind {
        case .chime: v.duration = 1.8
        case .sparkle: v.duration = 0.7
        case .clack: v.duration = 0.16
        case .tick: v.duration = 0.03
        case .thump: v.duration = 0.5
        case .crunch: v.duration = 1.4
        }
        voices[i] = v
    }

    private func renderVoice(_ v: inout Voice, dt: Float) -> Float {
        if v.delay > 0 {
            v.delay -= dt
            return 0
        }
        v.time += dt
        if v.time >= v.duration {
            v.active = false
            return 0
        }
        let twoPi = Float.pi * 2
        let t = v.time
        var out: Float = 0
        switch v.kind {
        case .chime:
            let env = min(1, t / 0.004) * expf(-t * 3.0)
            v.phase = wrap(v.phase + v.freq * dt)
            v.phase2 = wrap(v.phase2 + v.freq * 2.756 * dt)
            out = (sinf(twoPi * v.phase) + 0.28 * sinf(twoPi * v.phase2) * expf(-t * 6)) * env
        case .sparkle:
            let env = min(1, t / 0.002) * expf(-t * 8)
            v.phase = wrap(v.phase + v.freq * dt)
            v.phase2 = wrap(v.phase2 + v.freq * 1.5 * dt)
            out = (sinf(twoPi * v.phase) + 0.5 * sinf(twoPi * v.phase2)) * env
        case .clack:
            let n = noise()
            v.filter += (n - v.filter) * 0.45
            let highPassed = n - v.filter
            let body = 70 + 140 * expf(-t * 25)
            v.phase = wrap(v.phase + body * dt)
            out = highPassed * expf(-t * 85) * 0.9 + sinf(twoPi * v.phase) * expf(-t * 32) * 0.85
        case .tick:
            out = noise() * expf(-t * 420)
        case .thump:
            let f = 46 + 80 * expf(-t * 18)
            v.phase = wrap(v.phase + f * dt)
            out = sinf(twoPi * v.phase) * min(1, t / 0.003) * expf(-t * 9)
        case .crunch:
            let env = min(1, t / 0.008) * expf(-t * 3.2)
            v.phase = wrap(v.phase + 41 * dt)
            let saw = v.phase * 2 - 1
            let n = noise()
            v.filter += (n - v.filter) * 0.09
            out = (saw * 0.55 + v.filter * 3.2) * env
        }
        return out * v.amp
    }
}

// MARK: - Manager

/// Owns the procedural audio engine and the Core Haptics engine. All calls are safe no-ops when
/// the user has muted audio/haptics, the hardware lacks haptics, or the manager is suppressed
/// (title-screen attract mode).
@MainActor
final class HapticAudioManager {
    private let audioEngine = AVAudioEngine()
    private var synth: SynthCore?
    private var sourceNode: AVAudioSourceNode?
    private var hapticEngine: CHHapticEngine?
    private var hapticsNeedStart = false
    private let supportsHaptics: Bool
    private var observers: [NSObjectProtocol] = []
    private var activated = false

    private(set) var audioEnabled: Bool
    private(set) var hapticsEnabled: Bool
    /// When true, one-shot game sounds and haptics are skipped (ambient drone keeps playing).
    var suppressed = true

    init(audioEnabled: Bool, hapticsEnabled: Bool) {
        self.audioEnabled = audioEnabled
        self.hapticsEnabled = hapticsEnabled
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    /// Builds the audio graph and haptic engine. Call once when the game first appears.
    func activate() {
        guard !activated else { return }
        activated = true
        configureAudio()
        configureHaptics()
        observeLifecycle()
    }

    // MARK: Preferences

    func setAudioEnabled(_ enabled: Bool) {
        audioEnabled = enabled
        if enabled {
            startAudio()
        } else if audioEngine.isRunning {
            audioEngine.pause()
        }
    }

    func setHapticsEnabled(_ enabled: Bool) {
        hapticsEnabled = enabled
        if enabled { switchClack() }
    }

    func setWarmth(_ value: Float) {
        synth?.setWarmth(value)
    }

    // MARK: Game events

    func switchClack() {
        play(SynthEvent(kind: .clack, amplitude: 0.55))
        haptic([
            transient(at: 0, intensity: 1.0, sharpness: 0.85),
            transient(at: 0.035, intensity: 0.5, sharpness: 0.35)
        ])
    }

    func frogClicks(count: Int, interval: Double) {
        let n = max(1, min(count, 6))
        let step = max(0.04, min(interval, 0.5))
        var events: [CHHapticEvent] = []
        for i in 0..<n {
            let t = Double(i) * step
            play(SynthEvent(kind: .tick, amplitude: 0.22, delay: Float(t)))
            events.append(transient(at: t, intensity: 0.42, sharpness: 1.0))
        }
        haptic(events)
    }

    func arrival(streak: Int, express: Bool) {
        let f = Self.pentatonic(streak)
        play(SynthEvent(kind: .thump, amplitude: 0.5))
        play(SynthEvent(kind: .chime, frequency: f, amplitude: 0.2, delay: 0.02))
        if express {
            play(SynthEvent(kind: .chime, frequency: f * 1.5, amplitude: 0.14, delay: 0.09))
        }
        haptic([
            transient(at: 0, intensity: 0.9, sharpness: 0.15),
            continuous(at: 0, duration: 0.14, intensity: 0.45, sharpness: 0.1),
            transient(at: 0.07, intensity: 0.55, sharpness: 0.9)
        ])
    }

    func lastSecond() {
        play(SynthEvent(kind: .sparkle, frequency: 1567.98, amplitude: 0.12))
        play(SynthEvent(kind: .sparkle, frequency: 2093.0, amplitude: 0.09, delay: 0.06))
        haptic([transient(at: 0, intensity: 0.7, sharpness: 1.0)])
    }

    func reveal() {
        play(SynthEvent(kind: .sparkle, frequency: 1174.66, amplitude: 0.07))
        haptic([transient(at: 0, intensity: 0.3, sharpness: 0.8)])
    }

    func nearMiss() {
        play(SynthEvent(kind: .tick, amplitude: 0.35))
        play(SynthEvent(kind: .tick, amplitude: 0.3, delay: 0.05))
        haptic([
            transient(at: 0, intensity: 0.6, sharpness: 0.6),
            transient(at: 0.06, intensity: 0.45, sharpness: 0.6)
        ])
    }

    func crunch() {
        play(SynthEvent(kind: .crunch, amplitude: 0.7))
        play(SynthEvent(kind: .thump, amplitude: 0.7))
        let rumble = continuous(at: 0, duration: 0.7, intensity: 1.0, sharpness: 0.25)
        let curve = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1.0),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.25, value: 0.6),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.7, value: 0.0)
            ],
            relativeTime: 0)
        haptic([
            transient(at: 0, intensity: 1.0, sharpness: 0.3),
            rumble,
            transient(at: 0.12, intensity: 0.8, sharpness: 0.2),
            transient(at: 0.3, intensity: 0.5, sharpness: 0.2)
        ], curves: [curve])
    }

    /// Rising major-pentatonic scale for arrival chimes.
    static func pentatonic(_ index: Int) -> Float {
        let steps = [0, 2, 4, 7, 9]
        let i = max(0, min(index, 14))
        let semitones = Float((i / 5) * 12 + steps[i % 5])
        return 392.0 * powf(2, semitones / 12)
    }

    // MARK: Audio plumbing

    private func play(_ event: SynthEvent) {
        guard audioEnabled, !suppressed, let synth else { return }
        if !audioEngine.isRunning { startAudio() }
        synth.enqueue(event)
    }

    private func configureAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        let hardwareRate = audioEngine.outputNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 0 ? hardwareRate : 44_100
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }

        let core = SynthCore(sampleRate: rate)
        let node = core.makeSourceNode(format: format)
        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
        audioEngine.mainMixerNode.outputVolume = 0.85
        audioEngine.prepare()
        synth = core
        sourceNode = node
        startAudio()
    }

    private func startAudio() {
        guard audioEnabled, synth != nil, !audioEngine.isRunning else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try audioEngine.start()
        } catch {
            // Audio is non-essential; the game continues silently.
        }
    }

    private func observeLifecycle() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: audioEngine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.startAudio() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let ended = raw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) } == .ended
            guard ended else { return }
            Task { @MainActor in self?.startAudio() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.startAudio()
                self?.restartHaptics()
            }
        })
    }

    // MARK: Haptic plumbing

    private func configureHaptics() {
        guard supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = false
            engine.resetHandler = { [weak self] in
                Task { @MainActor in self?.restartHaptics() }
            }
            engine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.hapticsNeedStart = true }
            }
            try engine.start()
            hapticEngine = engine
        } catch {
            hapticEngine = nil
        }
    }

    private func restartHaptics() {
        guard let engine = hapticEngine else { return }
        do {
            try engine.start()
            hapticsNeedStart = false
        } catch {
            hapticsNeedStart = true
        }
    }

    private func haptic(_ events: [CHHapticEvent], curves: [CHHapticParameterCurve] = []) {
        guard hapticsEnabled, !suppressed, let engine = hapticEngine, !events.isEmpty else { return }
        do {
            if hapticsNeedStart {
                try engine.start()
                hapticsNeedStart = false
            }
            let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            hapticsNeedStart = true
        }
    }

    private func transient(at time: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient,
                      parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                      ],
                      relativeTime: time)
    }

    private func continuous(at time: Double, duration: Double,
                            intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous,
                      parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                      ],
                      relativeTime: time,
                      duration: duration)
    }
}
