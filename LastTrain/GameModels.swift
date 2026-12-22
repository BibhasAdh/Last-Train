import SwiftUI
import UIKit
import simd

// MARK: - Color helpers

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    /// Linear RGB mix between two colors, `t` in 0...1.
    func mixed(with other: UIColor, t: CGFloat) -> UIColor {
        let k = min(max(t, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * k,
                       green: g1 + (g2 - g1) * k,
                       blue: b1 + (b2 - b1) * k,
                       alpha: a1 + (a2 - a1) * k)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

enum Palette {
    static let fog = UIColor(hex: 0x080A0F)
    static let warmFog = UIColor(hex: 0x24160A)
    static let overdriveFog = UIColor(hex: 0x3A2209)
    static let amber = UIColor(hex: 0xFF9F0A)
    static let cyanWhite = UIColor(hex: 0xE0F2FE)
    static let signalRed = UIColor(hex: 0xFF453A)
    static let signalGreen = UIColor(hex: 0x30D158)
    static let paper = UIColor(hex: 0xF5F5F7)
    static let ghost = UIColor(white: 0.82, alpha: 1)

    static let amberColor = Color(hex: 0xFF9F0A)
    static let paperColor = Color(hex: 0xF5F5F7)
    static let slateColor = Color(hex: 0x07090D)
    static let panelColor = Color(hex: 0x0D1016)
    static let redColor = Color(hex: 0xFF453A)
    static let greenColor = Color(hex: 0x30D158)
}

// MARK: - Tuning

enum Tuning {
    static let carriageSpacing: Float = 1.12
    static let carriageLength: Float = 1.0
    static let carriageLift: Float = 0.3
    static let perfectWindow: Double = 0.5
    static let tapRadius: CGFloat = 84
    static let safeGap: Float = 1.4
    static let spawnClearance: Float = 2.2
    static let comboStep = 5
    static let multipliers = [1, 2, 4, 8]
    static let shiftLength = 10
}

// MARK: - Deterministic RNG

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    /// Uniform Double in [0, 1).
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    mutating func cg(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        lo + CGFloat(unit()) * (hi - lo)
    }

    mutating func float(_ lo: Float, _ hi: Float) -> Float {
        lo + Float(unit()) * (hi - lo)
    }
}

// MARK: - Game state

enum GamePhase: Equatable {
    case title
    case playing
    case paused
    case gameOver
}

enum RouteType: Int, CaseIterable, Codable, Identifiable, Hashable {
    case expressA = 0
    case nightB = 1
    case lastC = 2

    var id: Int { rawValue }

    var code: String {
        switch self {
        case .expressA: "EXPRESS-A"
        case .nightB: "NIGHT-B"
        case .lastC: "LAST-C"
        }
    }

    var stationLetter: String {
        switch self {
        case .expressA: "A"
        case .nightB: "B"
        case .lastC: "C"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .expressA: Palette.amber
        case .nightB: Palette.cyanWhite
        case .lastC: Palette.signalRed
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}

enum SwitchState: Equatable {
    case left
    case right

    var toggled: SwitchState { self == .left ? .right : .left }
}

// MARK: - Track graph

enum SegmentLink {
    case junction(Int)
    case station(RouteType)
}

/// A cubic Bézier rail segment sampled into an arc-length lookup table.
struct TrackSegment {
    let id: Int
    let samples: [SIMD3<Float>]
    let cumulative: [Float]
    let length: Float
    let next: SegmentLink

    init(id: Int,
         p0: SIMD3<Float>, p1: SIMD3<Float>, p2: SIMD3<Float>, p3: SIMD3<Float>,
         next: SegmentLink,
         sampleCount: Int = 64) {
        var pts: [SIMD3<Float>] = []
        pts.reserveCapacity(sampleCount + 1)
        for i in 0...sampleCount {
            let t = Float(i) / Float(sampleCount)
            pts.append(TrackSegment.bezier(p0, p1, p2, p3, t))
        }
        var cum: [Float] = [0]
        cum.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            cum.append(cum[i - 1] + simd_distance(pts[i], pts[i - 1]))
        }
        self.id = id
        self.samples = pts
        self.cumulative = cum
        self.length = cum.last ?? 0
        self.next = next
    }

    static func bezier(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
                       _ t: Float) -> SIMD3<Float> {
        let u = 1 - t
        let a: SIMD3<Float> = p0 * (u * u * u)
        let b: SIMD3<Float> = p1 * (3 * u * u * t)
        let c: SIMD3<Float> = p2 * (3 * u * t * t)
        let d: SIMD3<Float> = p3 * (t * t * t)
        return a + b + c + d
    }

    private func locate(_ distance: Float) -> (index: Int, fraction: Float) {
        let d = min(max(distance, 0), length)
        var lo = 0
        var hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= d { lo = mid } else { hi = mid }
        }
        let span = cumulative[hi] - cumulative[lo]
        let f = span > 0 ? (d - cumulative[lo]) / span : 0
        return (lo, f)
    }

    /// World position at an arc-length distance. Distances outside the segment extrapolate linearly.
    func position(at distance: Float) -> SIMD3<Float> {
        if distance < 0 {
            return samples[0] + tangent(at: 0) * distance
        }
        if distance > length {
            return samples[samples.count - 1] + tangent(at: length) * (distance - length)
        }
        let (i, f) = locate(distance)
        let a = samples[i]
        let b = samples[min(i + 1, samples.count - 1)]
        return a + (b - a) * f
    }

    func tangent(at distance: Float) -> SIMD3<Float> {
        let (i, _) = locate(distance)
        let j = min(i + 1, samples.count - 1)
        let v = samples[j] - samples[max(j - 1, 0)]
        let l = simd_length(v)
        return l > 0.0001 ? v / l : SIMD3<Float>(0, 0, 1)
    }
}

struct JunctionNode: Identifiable {
    let id: Int
    let incoming: Int
    let left: Int
    let right: Int
    let position: SIMD3<Float>
    var state: SwitchState = .left
    var lastFlipTime: Double = -100

    func outgoing(_ s: SwitchState) -> Int { s == .left ? left : right }
    var active: Int { outgoing(state) }
}

struct TrackNetwork {
    static let railHeight: Float = 2

    var segments: [TrackSegment]
    var junctions: [JunctionNode]
    let trunkID = 0

    func stationSegment(for route: RouteType) -> TrackSegment {
        for seg in segments {
            if case .station(let r) = seg.next, r == route { return seg }
        }
        return segments[segments.count - 1]
    }

    /// Whether a train entering `segment` can still reach the station for `route`.
    func canReach(segment: Int, route: RouteType) -> Bool {
        guard segments.indices.contains(segment) else { return false }
        switch segments[segment].next {
        case .station(let r):
            return r == route
        case .junction(let j):
            guard junctions.indices.contains(j) else { return false }
            return canReach(segment: junctions[j].left, route: route)
                || canReach(segment: junctions[j].right, route: route)
        }
    }

    func correctState(junction id: Int, route: RouteType) -> SwitchState? {
        guard junctions.indices.contains(id) else { return nil }
        let j = junctions[id]
        if canReach(segment: j.left, route: route) { return .left }
        if canReach(segment: j.right, route: route) { return .right }
        return nil
    }

    /// 1 trunk → J1 → (A | J2) → J2 → (B | C). "Left" means screen-left (toward −X).
    static func standard() -> TrackNetwork {
        let y = railHeight
        let tunnel = SIMD3<Float>(0, y, -17)
        let j1 = SIMD3<Float>(0, y, -7.5)
        let j2 = SIMD3<Float>(2.3, y, -1.2)
        let stationA = SIMD3<Float>(-4.0, y, 6.6)
        let stationB = SIMD3<Float>(0.7, y, 7.2)
        let stationC = SIMD3<Float>(5.0, y, 6.6)
        let fwd = SIMD3<Float>(0, 0, 1)

        let trunk = TrackSegment(id: 0,
                                 p0: tunnel, p1: tunnel + fwd * 3.2,
                                 p2: j1 - fwd * 3.2, p3: j1,
                                 next: .junction(0))
        let toA = TrackSegment(id: 1,
                               p0: j1, p1: j1 + fwd * 3.6,
                               p2: stationA - fwd * 5.2, p3: stationA,
                               next: .station(.expressA))
        let toJ2 = TrackSegment(id: 2,
                                p0: j1, p1: j1 + fwd * 2.6,
                                p2: j2 - fwd * 2.6, p3: j2,
                                next: .junction(1))
        let toB = TrackSegment(id: 3,
                               p0: j2, p1: j2 + fwd * 2.6,
                               p2: stationB - fwd * 4.0, p3: stationB,
                               next: .station(.nightB))
        let toC = TrackSegment(id: 4,
                               p0: j2, p1: j2 + fwd * 2.6,
                               p2: stationC - fwd * 4.0, p3: stationC,
                               next: .station(.lastC))

        let junctions = [
            JunctionNode(id: 0, incoming: 0, left: 1, right: 2, position: j1),
            JunctionNode(id: 1, incoming: 2, left: 3, right: 4, position: j2)
        ]
        return TrackNetwork(segments: [trunk, toA, toJ2, toB, toC], junctions: junctions)
    }
}

// MARK: - Trains

struct TrainEntity: Identifiable {
    let id: Int
    let route: RouteType
    let carriageCount: Int
    let baseSpeed: Float
    var currentSpeed: Float
    let isExpress: Bool
    let isGhost: Bool
    var revealed: Bool
    var segment: Int
    var headDistance: Float
    var traversed: [Int]
    var arrived = false
    var fade: Float = 1
    var perfect = false
    var nearMissed = false

    var length: Float { Float(carriageCount) * Tuning.carriageSpacing }
}

// MARK: - Postcards

enum PostcardArt: String, Codable {
    case bridge, windowGrid, viaduct, stairwell, tower, platform, tunnel, river
}

struct Postcard: Identifiable, Hashable {
    let id: Int
    let route: RouteType
    let carriage: Int
    let title: String
    let note: String
    let art: PostcardArt
    let seed: UInt64

    var carriageLabel: String { String(format: "CAR %02d", carriage) }
}

struct UnlockedPostcard: Codable, Hashable {
    let id: Int
    let date: Date
    let routeName: String
}

enum PostcardLibrary {
    static let all: [Postcard] = [
        Postcard(id: 1, route: .expressA, carriage: 4, title: "The Letter",
                 note: "She finally mailed the letter before the bridge closed.",
                 art: .bridge, seed: 0xA1),
        Postcard(id: 2, route: .expressA, carriage: 2, title: "Night Shift Baker",
                 note: "He carried warm bread across a city that was still asleep.",
                 art: .windowGrid, seed: 0xA2),
        Postcard(id: 3, route: .expressA, carriage: 5, title: "Window Seat",
                 note: "A child counted every lit window until she lost count and smiled.",
                 art: .viaduct, seed: 0xA3),
        Postcard(id: 4, route: .expressA, carriage: 1, title: "The Interview",
                 note: "He rehearsed his answers to the dark glass, and it nodded back.",
                 art: .tower, seed: 0xA4),
        Postcard(id: 5, route: .expressA, carriage: 3, title: "Two Tickets",
                 note: "She bought a second ticket out of habit and let it ride beside her.",
                 art: .platform, seed: 0xA5),

        Postcard(id: 6, route: .nightB, carriage: 3, title: "The Violinist",
                 note: "Her case rode the empty seat like a sleeping friend.",
                 art: .stairwell, seed: 0xB1),
        Postcard(id: 7, route: .nightB, carriage: 1, title: "Last Call",
                 note: "He called his father from inside the tunnel, and the signal held.",
                 art: .tunnel, seed: 0xB2),
        Postcard(id: 8, route: .nightB, carriage: 4, title: "Overtime",
                 note: "She slept upright, her badge still clipped to the hour she left.",
                 art: .windowGrid, seed: 0xB3),
        Postcard(id: 9, route: .nightB, carriage: 2, title: "The Map",
                 note: "A stranger traced our line in ink so he would remember the way home.",
                 art: .river, seed: 0xB4),
        Postcard(id: 10, route: .nightB, carriage: 5, title: "First Snow",
                 note: "Nobody spoke when the first flakes met the headlights.",
                 art: .viaduct, seed: 0xB5),

        Postcard(id: 11, route: .lastC, carriage: 5, title: "Return Fare",
                 note: "He rode to the end of the line just to ride back slowly.",
                 art: .river, seed: 0xC1),
        Postcard(id: 12, route: .lastC, carriage: 2, title: "The Ring",
                 note: "She kept the little box closed until the train had crossed the river.",
                 art: .bridge, seed: 0xC2),
        Postcard(id: 13, route: .lastC, carriage: 1, title: "Night Porter",
                 note: "The old porter waved at every train, though none of them stop there anymore.",
                 art: .platform, seed: 0xC3),
        Postcard(id: 14, route: .lastC, carriage: 3, title: "Homeward",
                 note: "A soldier slept with his boots off, one stop from his mother's street.",
                 art: .stairwell, seed: 0xC4),
        Postcard(id: 15, route: .lastC, carriage: 4, title: "Final Departure",
                 note: "The conductor dimmed the cabin lights and whispered thank you to the empty cars.",
                 art: .tunnel, seed: 0xC5)
    ]

    static func card(id: Int) -> Postcard? {
        all.first { $0.id == id }
    }
}

// MARK: - Persistence

@MainActor
@Observable
final class SaveStore {
    private enum Keys {
        static let highScore = "lastTrain.highScore"
        static let longestCombo = "lastTrain.longestCombo"
        static let audio = "lastTrain.audioEnabled"
        static let haptics = "lastTrain.hapticsEnabled"
        static let postcards = "lastTrain.unlockedPostcards"
    }

    private let defaults: UserDefaults

    private(set) var highScore: Int
    private(set) var longestCombo: Int
    private(set) var audioEnabled: Bool
    private(set) var hapticsEnabled: Bool
    private(set) var unlocked: [UnlockedPostcard]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        highScore = defaults.integer(forKey: Keys.highScore)
        longestCombo = defaults.integer(forKey: Keys.longestCombo)
        audioEnabled = (defaults.object(forKey: Keys.audio) as? Bool) ?? true
        hapticsEnabled = (defaults.object(forKey: Keys.haptics) as? Bool) ?? true
        if let data = defaults.data(forKey: Keys.postcards),
           let list = try? JSONDecoder().decode([UnlockedPostcard].self, from: data) {
            unlocked = list
        } else {
            unlocked = []
        }
    }

    var unlockedCount: Int { unlocked.count }

    func isUnlocked(_ id: Int) -> Bool {
        unlocked.contains { $0.id == id }
    }

    func record(for id: Int) -> UnlockedPostcard? {
        unlocked.first { $0.id == id }
    }

    func unlock(_ card: Postcard) {
        guard !isUnlocked(card.id) else { return }
        unlocked.append(UnlockedPostcard(id: card.id, date: Date(), routeName: card.route.code))
        if let data = try? JSONEncoder().encode(unlocked) {
            defaults.set(data, forKey: Keys.postcards)
        }
    }

    /// Records a finished run. Returns which personal bests were beaten.
    func recordRun(score: Int, combo: Int) -> (newHighScore: Bool, newCombo: Bool) {
        var high = false
        var comboBest = false
        if score > highScore {
            highScore = score
            defaults.set(score, forKey: Keys.highScore)
            high = true
        }
        if combo > longestCombo {
            longestCombo = combo
            defaults.set(combo, forKey: Keys.longestCombo)
            comboBest = true
        }
        return (high, comboBest)
    }

    func setAudioEnabled(_ value: Bool) {
        audioEnabled = value
        defaults.set(value, forKey: Keys.audio)
    }

    func setHapticsEnabled(_ value: Bool) {
        hapticsEnabled = value
        defaults.set(value, forKey: Keys.haptics)
    }
}
