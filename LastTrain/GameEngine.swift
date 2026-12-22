import SwiftUI
import SceneKit
import QuartzCore
import simd

// MARK: - Display link

/// Drives the simulation from the main run loop at display rate.
@MainActor
final class DisplayLinkDriver: NSObject {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    var onFrame: (@MainActor (Double) -> Void)?

    func start() {
        guard link == nil else { return }
        let displayLink = CADisplayLink(target: self, selector: #selector(step(_:)))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
        lastTimestamp = 0
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ displayLink: CADisplayLink) {
        let dt = lastTimestamp == 0 ? 1.0 / 60.0 : displayLink.timestamp - lastTimestamp
        lastTimestamp = displayLink.timestamp
        onFrame?(dt)
    }
}

// MARK: - Engine

@MainActor
@Observable
final class GameEngine {
    // MARK: Observed state (drives SwiftUI; only mutated when values actually change)

    private(set) var phase: GamePhase = .title
    private(set) var score = 0
    private(set) var streak = 0
    private(set) var multiplier = 1
    private(set) var isOverdrive = false
    private(set) var shift = 1
    private(set) var trainsSaved = 0
    private(set) var maxCombo = 0
    private(set) var switchStates: [SwitchState] = [.left, .left]
    private(set) var lastSecondPulse = 0
    private(set) var expressPulse = 0
    private(set) var crashPulse = 0
    private(set) var activeToast: Postcard?
    private(set) var runUnlocks: [Postcard] = []
    private(set) var isNewBest = false
    private(set) var isNewComboBest = false
    private(set) var endReason = ""

    let save: SaveStore
    let sceneBuilder: TrackSceneBuilder

    // MARK: Simulation state (not observed)

    @ObservationIgnored private var network: TrackNetwork
    private let audio: HapticAudioManager
    private let driver = DisplayLinkDriver()
    @ObservationIgnored private weak var sceneView: SCNView?
    @ObservationIgnored private var trains: [TrainEntity] = []
    @ObservationIgnored private var visuals: [Int: TrainVisual] = [:]
    @ObservationIgnored private var nextTrainID = 1
    @ObservationIgnored private var simTime: Double = 0
    @ObservationIgnored private var spawnTimer: Double = 0.6
    @ObservationIgnored private var timeScale: Double = 1
    @ObservationIgnored private var hitStopTimer: Double = 0
    @ObservationIgnored private var crashTimer: Double = 0
    @ObservationIgnored private var isCrashing = false
    @ObservationIgnored private var toastQueue: [Postcard] = []
    @ObservationIgnored private var toastTimer: Double = 0
    @ObservationIgnored private var warmth: Float = 0
    @ObservationIgnored private var overdriveLevel: Float = 0
    @ObservationIgnored private var appliedWarmth: Float = -1
    @ObservationIgnored private var appliedOverdrive: Float = -1
    @ObservationIgnored private var milestonesHit: Set<Int> = []
    @ObservationIgnored private var overdriveUnlockedThisRun = false
    @ObservationIgnored private var recentRoutes: [RouteType] = []
    @ObservationIgnored private var started = false

    init() {
        let store = SaveStore()
        let net = TrackNetwork.standard()
        save = store
        network = net
        sceneBuilder = TrackSceneBuilder(network: net)
        audio = HapticAudioManager(audioEnabled: store.audioEnabled, hapticsEnabled: store.hapticsEnabled)
        switchStates = net.junctions.map(\.state)
        driver.onFrame = { [weak self] dt in
            self?.tick(dt)
        }
    }

    // MARK: Lifecycle & controls

    func start() {
        guard !started else { return }
        started = true
        audio.activate()
        audio.suppressed = true
        driver.start()
    }

    func attach(view: SCNView) {
        sceneView = view
    }

    func startShift() {
        resetRun()
        phase = .playing
        audio.suppressed = false
        spawnTimer = 0.9
    }

    func restart() {
        startShift()
    }

    func pause() {
        guard phase == .playing, !isCrashing else { return }
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .playing
    }

    func returnToTitle() {
        resetRun()
        phase = .title
        audio.suppressed = true
        spawnTimer = 0.4
    }

    func toggleAudio() {
        let value = !save.audioEnabled
        save.setAudioEnabled(value)
        audio.setAudioEnabled(value)
    }

    func toggleHaptics() {
        let value = !save.hapticsEnabled
        save.setHapticsEnabled(value)
        audio.setHapticsEnabled(value)
    }

    // MARK: Input

    /// Maps a screen tap to the nearest junction using projected 2D positions and a forgiving radius.
    func handleTap(at point: CGPoint) {
        guard phase == .playing, !isCrashing, let view = sceneView else { return }
        var best: (id: Int, distance: CGFloat)?
        for junction in network.junctions {
            let projected = view.projectPoint(sceneBuilder.junctionTapAnchor(junction.id))
            let dx = CGFloat(projected.x) - point.x
            let dy = CGFloat(projected.y) - point.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance <= Tuning.tapRadius else { continue }
            if let current = best, current.distance <= distance { continue }
            best = (junction.id, distance)
        }
        if let best {
            flip(junction: best.id)
        }
    }

    func flip(junction id: Int) {
        guard phase == .playing, !isCrashing, network.junctions.indices.contains(id) else { return }
        let newState = network.junctions[id].state.toggled
        setJunction(id, to: newState, playerAction: true)
    }

    private func setJunction(_ id: Int, to state: SwitchState, playerAction: Bool) {
        network.junctions[id].state = state
        network.junctions[id].lastFlipTime = playerAction ? simTime : -100
        if switchStates.indices.contains(id), switchStates[id] != state {
            switchStates[id] = state
        }
        sceneBuilder.setSwitch(id, state: state, animated: true)
        sceneBuilder.emitSparks(at: network.junctions[id].position + SIMD3<Float>(0, 0.12, 0))
        sceneBuilder.pulseJunction(id)
        if playerAction {
            sceneBuilder.shake(points: 1.5)
            audio.switchClack()
        }
    }

    // MARK: Frame loop

    private func tick(_ rawDt: Double) {
        let realDt = min(max(rawDt, 0), 1.0 / 30.0)
        updateTimeScale(realDt)
        let dt = realDt * timeScale

        switch phase {
        case .title, .playing:
            simTime += dt
            if phase == .title { runAutopilot() }
            if !isCrashing { updateSpawning(dt) }
            updateTrains(Float(dt))
            if isCrashing {
                crashTimer -= realDt
                if crashTimer <= 0 { finishRun() }
            }
        case .paused, .gameOver:
            break
        }

        updateAmbience(realDt)
        sceneBuilder.update(dt: Float(realDt))
        updateToast(realDt)
    }

    private func updateTimeScale(_ realDt: Double) {
        if hitStopTimer > 0 {
            hitStopTimer -= realDt
            timeScale = 0.05
        } else if isCrashing {
            timeScale = 0.15
        } else {
            timeScale += (1 - timeScale) * min(1, realDt * 10)
        }
    }

    // MARK: Spawning

    private var comboTier: Int { min(streak / Tuning.comboStep, Tuning.multipliers.count - 1) }

    private func currentCadence() -> Double {
        if phase == .title { return 3.4 }
        return max(1.7, 4.2 - Double(shift - 1) * 0.32)
    }

    private func currentBaseSpeed() -> Float {
        if phase == .title { return 2.4 }
        let shiftSpeed = min(4.8, 2.6 + Float(shift - 1) * 0.24)
        return shiftSpeed * (1 + 0.06 * Float(comboTier))
    }

    private func updateSpawning(_ dt: Double) {
        spawnTimer -= dt
        guard spawnTimer <= 0 else { return }
        guard trunkIsClear() else {
            spawnTimer = 0.15
            return
        }
        spawnTrain()
        spawnTimer = currentCadence() * Double.random(in: 0.85...1.15)
    }

    private func trunkIsClear() -> Bool {
        for train in trains where train.segment == network.trunkID {
            if train.headDistance - train.length < Tuning.spawnClearance { return false }
        }
        return true
    }

    private func pickRoute() -> RouteType {
        var route = RouteType.allCases.randomElement() ?? .expressA
        if recentRoutes.count >= 2, recentRoutes.suffix(2).allSatisfy({ $0 == route }) {
            route = RouteType.allCases.filter { $0 != route }.randomElement() ?? route
        }
        recentRoutes.append(route)
        if recentRoutes.count > 4 { recentRoutes.removeFirst() }
        return route
    }

    private func spawnTrain() {
        let route = pickRoute()
        let playing = phase == .playing
        let express = playing && shift >= 2 && Double.random(in: 0..<1) < 0.2
        let ghost = playing && shift >= 3 && !express && Double.random(in: 0..<1) < 0.25
        let count = express ? 3 : Int.random(in: 3...5)
        let speed = currentBaseSpeed() * (express ? 2 : 1)
        let train = TrainEntity(id: nextTrainID, route: route, carriageCount: count,
                                baseSpeed: speed, currentSpeed: speed,
                                isExpress: express, isGhost: ghost, revealed: !ghost,
                                segment: network.trunkID, headDistance: 0,
                                traversed: [network.trunkID])
        nextTrainID += 1
        let visual = sceneBuilder.acquireTrain(route: ghost ? nil : route,
                                               carriageCount: count, express: express)
        trains.append(train)
        visuals[train.id] = visual
    }

    // MARK: Train simulation

    private func updateTrains(_ dt: Float) {
        guard !trains.isEmpty else { return }

        // 1. Speed control: trains brake behind slower traffic on the same path.
        for i in trains.indices {
            if trains[i].arrived {
                trains[i].currentSpeed *= expf(-6 * dt)
                continue
            }
            var target = trains[i].baseSpeed
            if let ahead = gapAhead(of: i) {
                if ahead.gap < -0.3 {
                    crash(trainIndex: i, at: trains[i], reason: "Rear-end collision on the line")
                }
                if ahead.gap < Tuning.safeGap {
                    let factor = max(0, ahead.gap / Tuning.safeGap)
                    target = min(target, ahead.speed * factor)
                    if ahead.gap < 0.6, !trains[i].nearMissed,
                       trains[i].baseSpeed - ahead.speed > 0.8, phase == .playing {
                        trains[i].nearMissed = true
                        sceneBuilder.shake(points: 4)
                        audio.nearMiss()
                    }
                }
            }
            if target < trains[i].currentSpeed {
                trains[i].currentSpeed = target
            } else {
                trains[i].currentSpeed += (target - trains[i].currentSpeed) * min(1, dt * 2.5)
            }
        }

        // 2. Advance along the spline graph.
        var arrivals: [(trainID: Int, station: RouteType)] = []
        for i in trains.indices {
            trains[i].headDistance += trains[i].currentSpeed * dt
            if trains[i].arrived {
                trains[i].fade -= dt / 0.6
                continue
            }
            while !trains[i].arrived {
                let seg = network.segments[trains[i].segment]
                guard trains[i].headDistance >= seg.length else { break }
                switch seg.next {
                case .junction(let jid):
                    let overflow = trains[i].headDistance - seg.length
                    let junction = network.junctions[jid]
                    let out = junction.active
                    trains[i].segment = out
                    trains[i].traversed.append(out)
                    trains[i].headDistance = overflow
                    enterJunction(trainIndex: i, junction: junction)
                case .station(let station):
                    trains[i].arrived = true
                    arrivals.append((trains[i].id, station))
                }
            }

            // Ghost cars reveal their colour halfway down the trunk.
            if trains[i].isGhost && !trains[i].revealed {
                let trunkLength = network.segments[network.trunkID].length
                if trains[i].segment != network.trunkID || trains[i].headDistance > trunkLength * 0.5 {
                    trains[i].revealed = true
                    if let visual = visuals[trains[i].id] {
                        sceneBuilder.reveal(visual, route: trains[i].route)
                        sceneBuilder.emitSparks(at: headPosition(trains[i]), tint: trains[i].route.uiColor)
                    }
                    audio.reveal()
                }
            }
        }

        // 3. Resolve arrivals.
        for arrival in arrivals {
            guard let train = trains.first(where: { $0.id == arrival.trainID }) else { continue }
            if phase == .title {
                sceneBuilder.flashStation(arrival.station, success: true)
                continue
            }
            guard phase == .playing, !isCrashing else { continue }
            if arrival.station == train.route {
                routedCorrectly(train, at: arrival.station)
            } else {
                sceneBuilder.flashStation(arrival.station, success: false)
                crash(trainIndex: nil, at: train,
                      reason: "\(train.route.code) misrouted to Platform \(arrival.station.stationLetter)")
            }
        }

        // 4. Place carriages.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        for train in trains {
            guard let visual = visuals[train.id] else { continue }
            for k in 0..<train.carriageCount {
                let center = train.headDistance - Tuning.carriageSpacing * Float(k) - Tuning.carriageLength / 2
                let front = worldPoint(train, center + 0.45)
                let rear = worldPoint(train, center - 0.45)
                var dir = front - rear
                let len = simd_length(dir)
                dir = len > 1e-4 ? dir / len : SIMD3<Float>(0, 0, 1)
                let position = (front + rear) * 0.5 + SIMD3<Float>(0, Tuning.carriageLift, 0)
                visual.place(index: k, position: position, yaw: atan2f(dir.x, dir.z))
            }
            visual.setOpacity(train.arrived ? CGFloat(max(0, train.fade)) : 1)
        }
        SCNTransaction.commit()

        // 5. Retire faded trains.
        if trains.contains(where: { $0.arrived && $0.fade <= 0 }) {
            var survivors: [TrainEntity] = []
            survivors.reserveCapacity(trains.count)
            for train in trains {
                if train.arrived && train.fade <= 0 {
                    if let visual = visuals.removeValue(forKey: train.id) {
                        sceneBuilder.releaseTrain(visual)
                    }
                } else {
                    survivors.append(train)
                }
            }
            trains = survivors
        }
    }

    /// Distance from a train's head to the tail of the nearest train ahead on the same path.
    private func gapAhead(of index: Int) -> (gap: Float, speed: Float)? {
        let me = trains[index]
        var best: (gap: Float, speed: Float)?
        for j in trains.indices where j != index {
            let other = trains[j]
            guard let k = other.traversed.firstIndex(of: me.segment) else { continue }
            var pathDistance = other.headDistance - me.headDistance
            if k < other.traversed.count - 1 {
                for s in k..<(other.traversed.count - 1) {
                    pathDistance += network.segments[other.traversed[s]].length
                }
            }
            guard pathDistance > 0 else { continue }
            let gap = pathDistance - other.length
            if let current = best, current.gap <= gap { continue }
            best = (gap, other.currentSpeed)
        }
        return best
    }

    private func worldPoint(_ train: TrainEntity, _ distance: Float) -> SIMD3<Float> {
        var idx = train.traversed.count - 1
        var d = distance
        while d < 0 && idx > 0 {
            idx -= 1
            d += network.segments[train.traversed[idx]].length
        }
        return network.segments[train.traversed[idx]].position(at: d)
    }

    private func headPosition(_ train: TrainEntity) -> SIMD3<Float> {
        worldPoint(train, train.headDistance) + SIMD3<Float>(0, Tuning.carriageLift, 0)
    }

    private func enterJunction(trainIndex i: Int, junction: JunctionNode) {
        guard phase == .playing, !isCrashing else { return }
        let train = trains[i]
        let interval = Double(Tuning.carriageSpacing / max(train.currentSpeed, 0.5))
        audio.frogClicks(count: train.carriageCount, interval: interval)

        let sinceFlip = simTime - junction.lastFlipTime
        if sinceFlip >= 0, sinceFlip < Tuning.perfectWindow,
           network.canReach(segment: junction.active, route: train.route) {
            trains[i].perfect = true
            score += 50
            lastSecondPulse += 1
            audio.lastSecond()
            sceneBuilder.emitSparks(at: junction.position + SIMD3<Float>(0, 0.2, 0), tint: .white)
        }
    }

    // MARK: Scoring

    private func routedCorrectly(_ train: TrainEntity, at station: RouteType) {
        streak += 1
        trainsSaved += 1
        if streak > maxCombo { maxCombo = streak }

        let tier = comboTier
        let newMultiplier = Tuning.multipliers[tier]
        if newMultiplier != multiplier {
            multiplier = newMultiplier
            sceneBuilder.shake(points: 3)
        }

        var points = 100 * multiplier
        if train.isExpress {
            points += 250
            hitStopTimer = 0.09
            expressPulse += 1
            sceneBuilder.shake(points: 5)
        }
        score += points

        let newShift = trainsSaved / Tuning.shiftLength + 1
        if newShift != shift { shift = newShift }

        audio.arrival(streak: streak - 1, express: train.isExpress)
        sceneBuilder.flashStation(station, success: true)
        let stationSeg = network.stationSegment(for: station)
        sceneBuilder.emitSparks(at: stationSeg.position(at: stationSeg.length) + SIMD3<Float>(0, 0.4, 0),
                                tint: station.uiColor)

        if tier == Tuning.multipliers.count - 1 && !isOverdrive {
            isOverdrive = true
            sceneBuilder.shake(points: 6)
            if !overdriveUnlockedThisRun {
                overdriveUnlockedThisRun = true
                unlockNext(route: nil)
            }
        }

        if train.isExpress || train.perfect {
            unlockNext(route: train.route)
        }
        for milestone in [10, 25, 50] where trainsSaved == milestone && !milestonesHit.contains(milestone) {
            milestonesHit.insert(milestone)
            unlockNext(route: nil)
        }
    }

    private func crash(trainIndex: Int?, at train: TrainEntity, reason: String) {
        guard phase == .playing, !isCrashing else { return }
        isCrashing = true
        crashTimer = 1.2
        endReason = reason
        crashPulse += 1
        if isOverdrive { isOverdrive = false }
        sceneBuilder.emitSparks(at: headPosition(train), big: true)
        sceneBuilder.shake(points: 14)
        audio.crunch()
        if let i = trainIndex, trains.indices.contains(i) {
            trains[i].currentSpeed = 0
        }
    }

    private func finishRun() {
        isCrashing = false
        timeScale = 1
        hitStopTimer = 0
        let result = save.recordRun(score: score, combo: maxCombo)
        isNewBest = result.newHighScore
        isNewComboBest = result.newCombo
        phase = .gameOver
    }

    private func unlockNext(route: RouteType?) {
        let locked = PostcardLibrary.all.filter { !save.isUnlocked($0.id) }
        let preferred = route.flatMap { r in locked.first { $0.route == r } }
        guard let card = preferred ?? locked.first else { return }
        save.unlock(card)
        runUnlocks.append(card)
        toastQueue.append(card)
    }

    private func resetRun() {
        for train in trains {
            if let visual = visuals.removeValue(forKey: train.id) {
                sceneBuilder.releaseTrain(visual)
            }
        }
        trains.removeAll()
        visuals.removeAll()
        score = 0
        streak = 0
        multiplier = 1
        isOverdrive = false
        shift = 1
        trainsSaved = 0
        maxCombo = 0
        runUnlocks = []
        isNewBest = false
        isNewComboBest = false
        endReason = ""
        milestonesHit = []
        overdriveUnlockedThisRun = false
        isCrashing = false
        crashTimer = 0
        hitStopTimer = 0
        timeScale = 1
        recentRoutes = []
        for id in network.junctions.indices where network.junctions[id].state != .left {
            setJunction(id, to: .left, playerAction: false)
        }
    }

    // MARK: Attract mode

    /// Title-screen dispatcher: silently sets each switch for the nearest approaching train.
    private func runAutopilot() {
        for junction in network.junctions {
            let incomingLength = network.segments[junction.incoming].length
            var nearest: TrainEntity?
            var bestRemaining = Float.greatestFiniteMagnitude
            for train in trains where !train.arrived && train.segment == junction.incoming {
                let remaining = incomingLength - train.headDistance
                if remaining < bestRemaining {
                    bestRemaining = remaining
                    nearest = train
                }
            }
            guard let train = nearest, bestRemaining < 3.0,
                  let wanted = network.correctState(junction: junction.id, route: train.route),
                  wanted != junction.state else { continue }
            setJunction(junction.id, to: wanted, playerAction: false)
        }
    }

    // MARK: Ambience & toasts

    private func updateAmbience(_ realDt: Double) {
        let active = phase == .playing || phase == .paused || phase == .gameOver
        let tierWarmth: [Float] = [0, 0.3, 0.55, 0.8]
        let targetWarmth: Float = active ? tierWarmth[comboTier] : 0
        let targetOverdrive: Float = isOverdrive ? 1 : 0
        let k = min(1, Float(realDt) * 1.5)
        warmth += (targetWarmth - warmth) * k
        overdriveLevel += (targetOverdrive - overdriveLevel) * k
        if abs(warmth - appliedWarmth) > 0.003 || abs(overdriveLevel - appliedOverdrive) > 0.003 {
            appliedWarmth = warmth
            appliedOverdrive = overdriveLevel
            sceneBuilder.setAmbience(warmth: warmth, overdrive: overdriveLevel)
            audio.setWarmth(overdriveLevel)
        }
    }

    private func updateToast(_ realDt: Double) {
        if activeToast != nil {
            toastTimer -= realDt
            if toastTimer <= 0 {
                withAnimation(.easeIn(duration: 0.25)) { activeToast = nil }
                toastTimer = 0.35
            }
        } else if toastTimer > 0 {
            toastTimer -= realDt
        } else if !toastQueue.isEmpty {
            let card = toastQueue.removeFirst()
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { activeToast = card }
            toastTimer = 2.0
        }
    }
}
