import SceneKit
import SwiftUI
import UIKit
import simd

enum SceneTuning {
    static let cameraPitch: Float = 54 * .pi / 180
    static let cameraYaw: Float = 12 * .pi / 180
    static let cameraDistance: Float = 80
    static let railGauge: Float = 0.2
    static let lampBaseIntensity: CGFloat = 260
}

// MARK: - Train visual

/// The SceneKit node set for one train: up to 5 carriages, a route-coloured nose, a headlight
/// beam, a billboard emblem and a pulsing tail beacon. Instances are pooled and reused.
@MainActor
final class TrainVisual {
    let carriages: [SCNNode]
    private let roofStrips: [SCNNode]
    private let noseMaterial: SCNMaterial
    private let emblemNode: SCNNode
    private let emblemMaterial: SCNMaterial
    private let beamMaterial: SCNMaterial
    private let beacon: SCNNode
    private(set) var activeCount = 0
    private var currentOpacity: CGFloat = 1

    init(carriages: [SCNNode], roofStrips: [SCNNode], noseMaterial: SCNMaterial,
         emblemNode: SCNNode, emblemMaterial: SCNMaterial, beamMaterial: SCNMaterial, beacon: SCNNode) {
        self.carriages = carriages
        self.roofStrips = roofStrips
        self.noseMaterial = noseMaterial
        self.emblemNode = emblemNode
        self.emblemMaterial = emblemMaterial
        self.beamMaterial = beamMaterial
        self.beacon = beacon
    }

    func configure(color: UIColor, emblem: UIImage?, count: Int, express: Bool) {
        activeCount = max(1, min(count, carriages.count))
        for (i, car) in carriages.enumerated() {
            car.isHidden = i >= activeCount
            car.opacity = 1
        }
        currentOpacity = 1
        for strip in roofStrips { strip.isHidden = !express }
        beamMaterial.diffuse.contents = express
            ? UIColor(red: 0.40, green: 0.38, blue: 0.32, alpha: 1)
            : UIColor(red: 0.20, green: 0.18, blue: 0.14, alpha: 1)
        setNose(color: color, emblem: emblem)
        beacon.removeFromParentNode()
        beacon.position = SCNVector3(0, 0.25, -0.5)
        carriages[activeCount - 1].addChildNode(beacon)
    }

    func setNose(color: UIColor, emblem: UIImage?) {
        noseMaterial.diffuse.contents = color
        noseMaterial.emission.contents = color
        emblemMaterial.diffuse.contents = emblem
        emblemNode.isHidden = emblem == nil
    }

    func place(index: Int, position: SIMD3<Float>, yaw: Float) {
        guard index < activeCount else { return }
        let car = carriages[index]
        car.simdPosition = position
        car.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
    }

    func setOpacity(_ value: CGFloat) {
        guard abs(value - currentOpacity) > 0.001 else { return }
        currentOpacity = value
        for i in 0..<activeCount { carriages[i].opacity = value }
    }

    func hide() {
        for car in carriages { car.isHidden = true }
    }
}

// MARK: - Scene builder

/// Procedurally builds the brutalist midnight diorama and exposes the handles the engine animates.
@MainActor
final class TrackSceneBuilder {
    let scene = SCNScene()
    let cameraNode = SCNNode()

    private let camera = SCNCamera()
    private let network: TrackNetwork
    private let trainLayer = SCNNode()
    private let cameraRotation: simd_quatf
    private let concreteTexture: UIImage

    private var switchPivots: [Int: SCNNode] = [:]
    private var switchAngles: [Int: (left: Float, right: Float)] = [:]
    private var branchLamps: [Int: (left: SCNMaterial, right: SCNMaterial)] = [:]
    private var junctionRings: [Int: SCNNode] = [:]
    private var stationRings: [RouteType: SCNNode] = [:]
    private var stationLamps: [RouteType: SCNLight] = [:]
    private var stationFlash: [RouteType: CGFloat] = [:]
    private var emblemImages: [RouteType: UIImage] = [:]
    private var pool: [TrainVisual] = []
    private var visualCounter = 0

    private let rimLight = SCNLight()
    private let keyLight = SCNLight()
    private let ambientLight = SCNLight()
    private var sparkSystem = SCNParticleSystem()
    private var debrisSystem = SCNParticleSystem()

    private var framingPoints: [SIMD3<Float>] = []
    private var baseCameraPosition = SIMD3<Float>(0, 40, 40)
    private var shakeMagnitude: Float = 0
    private var worldPerPoint: Float = 0.03
    private var clock: Float = 0
    private var lampBase: CGFloat = SceneTuning.lampBaseIntensity
    private var lastFrameSize: CGSize = .zero
    private var lastTopInset: CGFloat = -1
    private var lastBottomInset: CGFloat = -1

    // Shared train resources.
    private lazy var carriageGeometry: SCNGeometry = {
        let box = SCNBox(width: 0.54, height: 0.42, length: 1.0, chamferRadius: 0.1)
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(hex: 0x1D2129)
        m.metalness.contents = 0.6
        m.roughness.contents = 0.38
        box.materials = [m]
        return box
    }()

    private lazy var windowGeometries: [SCNGeometry] = (0..<3).map { variant in
        let box = SCNBox(width: 0.012, height: 0.13, length: 0.84, chamferRadius: 0)
        let image = TrackSceneBuilder.makeWindowTexture(seed: UInt64(variant + 7))
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.emission.contents = image
        m.emission.intensity = 1.4
        box.materials = [m]
        return box
    }

    private lazy var roofStripGeometry: SCNGeometry = {
        let box = SCNBox(width: 0.07, height: 0.02, length: 0.8, chamferRadius: 0.01)
        box.materials = [TrackSceneBuilder.emissiveMaterial(.white, intensity: 1.6)]
        return box
    }()

    private lazy var beaconGeometry: SCNGeometry = {
        let s = SCNSphere(radius: 0.05)
        s.materials = [TrackSceneBuilder.emissiveMaterial(Palette.signalRed, intensity: 2)]
        return s
    }()

    init(network: TrackNetwork) {
        self.network = network
        cameraRotation = simd_quatf(angle: SceneTuning.cameraYaw, axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: -SceneTuning.cameraPitch, axis: SIMD3<Float>(1, 0, 0))
        concreteTexture = TrackSceneBuilder.makeConcreteTexture()
        for route in RouteType.allCases {
            emblemImages[route] = TrackSceneBuilder.makeEmblemImage(route)
        }
        configureEnvironment()
        configureCamera()
        configureLights()
        buildTracks()
        buildJunctions()
        buildStations()
        buildTunnel()
        buildMonoliths()
        configureParticles()
        scene.rootNode.addChildNode(trainLayer)
        for _ in 0..<6 { pool.append(makeTrainVisual()) }
    }

    // MARK: Public API

    func frameCamera(viewSize: CGSize, topInset: CGFloat, bottomInset: CGFloat) {
        guard viewSize.width > 1, viewSize.height > 1, !framingPoints.isEmpty else { return }
        if viewSize == lastFrameSize && topInset == lastTopInset && bottomInset == lastBottomInset { return }
        lastFrameSize = viewSize
        lastTopInset = topInset
        lastBottomInset = bottomInset

        let right = cameraRotation.act(SIMD3<Float>(1, 0, 0))
        let up = cameraRotation.act(SIMD3<Float>(0, 1, 0))
        let forward = cameraRotation.act(SIMD3<Float>(0, 0, -1))

        var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude, maxZ = -Float.greatestFiniteMagnitude
        for p in framingPoints {
            let x = simd_dot(p, right)
            let y = simd_dot(p, up)
            let z = simd_dot(p, forward)
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
            minZ = min(minZ, z); maxZ = max(maxZ, z)
        }

        let aspect = Float(viewSize.width / viewSize.height)
        let usable = max(0.45, Float((viewSize.height - topInset - bottomInset) / viewSize.height))
        let margin: Float = 1.06
        let halfWidth = (maxX - minX) * 0.5 * margin + 0.25
        let halfHeight = (maxY - minY) * 0.5 * margin + 0.25
        // Visible half-height must fit content inside the HUD-free band; half-width fits the full width.
        let ortho = max(halfHeight / usable, halfWidth / aspect)
        camera.orthographicScale = Double(ortho)

        let wpp = 2 * ortho / Float(viewSize.height)
        worldPerPoint = wpp
        let centerX = (minX + maxX) * 0.5
        // Shift so the content centre sits in the middle of the band between the HUD bars.
        let centerY = (minY + maxY) * 0.5 + Float(topInset - bottomInset) * 0.5 * wpp
        let distance = SceneTuning.cameraDistance
        baseCameraPosition = right * centerX + up * centerY + forward * (minZ - distance)

        let depthRange = maxZ - minZ
        scene.fogStartDistance = CGFloat(distance + depthRange * 0.7)
        scene.fogEndDistance = CGFloat(distance + depthRange + 30)
        camera.zNear = 1
        camera.zFar = Double(distance + depthRange + 220)
        update(dt: 0)
    }

    /// Per-frame cosmetic update: parallax drift, shake decay and station lamp flashes.
    func update(dt: Float) {
        clock += dt
        shakeMagnitude *= expf(-dt * 12)
        if shakeMagnitude < 0.0004 { shakeMagnitude = 0 }

        let right = cameraRotation.act(SIMD3<Float>(1, 0, 0))
        let up = cameraRotation.act(SIMD3<Float>(0, 1, 0))
        var offset = right * (sinf(clock * 0.21) * 0.12) + up * (sinf(clock * 0.17 + 1.3) * 0.08)
        if shakeMagnitude > 0 {
            let jx = Float.random(in: -1...1) * shakeMagnitude
            let jy = Float.random(in: -1...1) * shakeMagnitude
            offset += right * jx + up * jy
        }
        let sway = simd_quatf(angle: sinf(clock * 0.13) * 0.003, axis: SIMD3<Float>(0, 1, 0))
        cameraNode.simdPosition = baseCameraPosition + offset
        cameraNode.simdOrientation = sway * cameraRotation

        for route in RouteType.allCases {
            guard let light = stationLamps[route] else { continue }
            let flash = stationFlash[route] ?? 0
            if flash > 0.001 {
                let decayed = flash * CGFloat(expf(-dt * 4))
                stationFlash[route] = decayed
                light.intensity = lampBase + decayed
            } else if flash != 0 {
                stationFlash[route] = 0
                light.intensity = lampBase
                light.color = Palette.amber
            }
        }
    }

    /// Adds a decaying camera shake, specified in screen points.
    func shake(points: Float) {
        shakeMagnitude = max(shakeMagnitude, points * worldPerPoint)
    }

    func setSwitch(_ id: Int, state: SwitchState, animated: Bool) {
        guard let pivot = switchPivots[id], let angles = switchAngles[id] else { return }
        let target = state == .left ? angles.left : angles.right
        if animated {
            pivot.removeAction(forKey: "flip")
            let action = SCNAction.rotateTo(x: 0, y: CGFloat(target), z: 0,
                                            duration: 0.04, usesShortestUnitArc: true)
            action.timingMode = .easeOut
            pivot.runAction(action, forKey: "flip")
        } else {
            pivot.removeAllActions()
            pivot.eulerAngles = SCNVector3(0, target, 0)
        }
        if let lamps = branchLamps[id] {
            let on = Palette.signalGreen
            let off = UIColor(hex: 0x5A1410)
            lamps.left.diffuse.contents = state == .left ? on : off
            lamps.left.emission.contents = state == .left ? on : off
            lamps.right.diffuse.contents = state == .right ? on : off
            lamps.right.emission.contents = state == .right ? on : off
        }
    }

    func pulseJunction(_ id: Int) {
        guard let ring = junctionRings[id] else { return }
        ring.removeAllActions()
        ring.opacity = 1
        ring.scale = SCNVector3(1, 1, 1)
        let pop = SCNAction.sequence([.scale(to: 1.35, duration: 0.07), .scale(to: 1.0, duration: 0.25)])
        ring.runAction(.group([pop, .fadeOpacity(to: 0.3, duration: 0.45)]))
    }

    func emitSparks(at position: SIMD3<Float>, big: Bool = false, tint: UIColor? = nil) {
        let source = big ? debrisSystem : sparkSystem
        guard let system = source.copy() as? SCNParticleSystem else { return }
        if let tint { system.particleColor = tint }
        let node = SCNNode()
        node.simdPosition = position
        node.addParticleSystem(system)
        scene.rootNode.addChildNode(node)
        node.runAction(.sequence([.wait(duration: big ? 2.6 : 1.2), .removeFromParentNode()]))
    }

    func flashStation(_ route: RouteType, success: Bool) {
        let color = success ? route.uiColor : Palette.signalRed
        if let ring = stationRings[route] {
            ring.geometry?.firstMaterial?.diffuse.contents = color
            ring.geometry?.firstMaterial?.emission.contents = color
            ring.removeAllActions()
            ring.opacity = 1
            ring.scale = SCNVector3(1, 1, 1)
            ring.runAction(.group([.scale(to: 3.2, duration: 0.7), .fadeOut(duration: 0.7)]))
        }
        if let light = stationLamps[route] {
            light.color = success ? Palette.amber : Palette.signalRed
            stationFlash[route] = success ? 1300 : 2400
            light.intensity = lampBase + (stationFlash[route] ?? 0)
        }
    }

    /// Fog colour, background and rim light follow combo warmth (0…1) and overdrive (0…1).
    func setAmbience(warmth: Float, overdrive: Float) {
        let w = CGFloat(min(max(warmth, 0), 1))
        let o = CGFloat(min(max(overdrive, 0), 1))
        let fog = Palette.fog.mixed(with: Palette.warmFog, t: w).mixed(with: Palette.overdriveFog, t: o)
        scene.fogColor = fog
        scene.background.contents = fog
        rimLight.intensity = 1500 * o + 220 * w
        keyLight.color = UIColor(hex: 0xAEB9CF).mixed(with: UIColor(hex: 0xFFC27A), t: o * 0.45)
        lampBase = SceneTuning.lampBaseIntensity + 320 * w + 200 * o
        for route in RouteType.allCases where (stationFlash[route] ?? 0) <= 0.001 {
            stationLamps[route]?.intensity = lampBase
        }
    }

    func junctionTapAnchor(_ id: Int) -> SCNVector3 {
        guard network.junctions.indices.contains(id) else { return SCNVector3Zero }
        return SCNVector3(network.junctions[id].position + SIMD3<Float>(0, 0.15, 0.5))
    }

    func acquireTrain(route: RouteType?, carriageCount: Int, express: Bool) -> TrainVisual {
        let visual = pool.popLast() ?? makeTrainVisual()
        let color = route?.uiColor ?? Palette.ghost
        let emblem = route.flatMap { emblemImages[$0] }
        visual.configure(color: color, emblem: emblem, count: carriageCount, express: express)
        return visual
    }

    func reveal(_ visual: TrainVisual, route: RouteType) {
        visual.setNose(color: route.uiColor, emblem: emblemImages[route])
    }

    func releaseTrain(_ visual: TrainVisual) {
        visual.hide()
        pool.append(visual)
    }

    // MARK: Environment, camera, lights

    private func configureEnvironment() {
        scene.background.contents = Palette.fog
        scene.fogColor = Palette.fog
        scene.fogStartDistance = 90
        scene.fogEndDistance = 140
        scene.fogDensityExponent = 1.4
        scene.lightingEnvironment.contents = UIColor(hex: 0x161B26)
        scene.lightingEnvironment.intensity = 0.7
    }

    private func configureCamera() {
        camera.usesOrthographicProjection = true
        camera.orthographicScale = 14
        camera.zNear = 1
        camera.zFar = 320
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 1.1
        camera.bloomThreshold = 0.78
        camera.bloomBlurRadius = 10
        camera.vignettingIntensity = 0.45
        camera.vignettingPower = 0.9
        cameraNode.camera = camera
        cameraNode.simdOrientation = cameraRotation
        scene.rootNode.addChildNode(cameraNode)
    }

    private func configureLights() {
        ambientLight.type = .ambient
        ambientLight.color = UIColor(hex: 0x3A4458)
        ambientLight.intensity = 260
        let ambientNode = SCNNode()
        ambientNode.light = ambientLight
        scene.rootNode.addChildNode(ambientNode)

        keyLight.type = .directional
        keyLight.color = UIColor(hex: 0xAEB9CF)
        keyLight.intensity = 720
        keyLight.castsShadow = true
        keyLight.shadowMode = .deferred
        keyLight.shadowColor = UIColor(white: 0, alpha: 0.55)
        keyLight.shadowSampleCount = 8
        keyLight.shadowRadius = 3
        keyLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        let keyNode = SCNNode()
        keyNode.light = keyLight
        keyNode.simdPosition = SIMD3<Float>(-14, 24, 12)
        keyNode.simdLook(at: SIMD3<Float>(0, 0, -3))
        scene.rootNode.addChildNode(keyNode)

        rimLight.type = .directional
        rimLight.color = Palette.amber
        rimLight.intensity = 0
        let rimNode = SCNNode()
        rimNode.light = rimLight
        rimNode.simdPosition = SIMD3<Float>(6, 5, -30)
        rimNode.simdLook(at: SIMD3<Float>(0, 0, 0))
        scene.rootNode.addChildNode(rimNode)
    }

    // MARK: Materials & textures

    private func concreteMaterial(tone: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = concreteTexture
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.multiply.contents = UIColor(white: tone, alpha: 1)
        m.roughness.contents = 0.95
        m.metalness.contents = 0.0
        return m
    }

    private static func plainMaterial(_ color: UIColor, metalness: CGFloat, roughness: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        m.isDoubleSided = true
        return m
    }

    fileprivate static func emissiveMaterial(_ color: UIColor, intensity: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        m.emission.intensity = intensity
        return m
    }

    private static func makeConcreteTexture() -> UIImage {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            UIColor(hex: 0x6E7177).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            var rng = SeededRandom(seed: 0xC0C0_4E7E)
            for _ in 0..<2600 {
                let x = rng.cg(0, 256), y = rng.cg(0, 256)
                let light = rng.unit() > 0.5
                UIColor(white: light ? 1 : 0, alpha: rng.cg(0.04, 0.11)).setFill()
                c.fill(CGRect(x: x, y: y, width: rng.cg(1, 3), height: rng.cg(1, 3)))
            }
            // Form-work ribs and a pour line, the brutalist fingerprint.
            for i in stride(from: 0, to: 256, by: 32) {
                UIColor(white: 0, alpha: 0.12).setFill()
                c.fill(CGRect(x: CGFloat(i), y: 0, width: 2, height: 256))
            }
            UIColor(white: 1, alpha: 0.05).setFill()
            c.fill(CGRect(x: 0, y: 128, width: 256, height: 1))
        }
    }

    private static func makeWindowTexture(seed: UInt64) -> UIImage {
        let size = CGSize(width: 256, height: 32)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            UIColor(hex: 0x07080B).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            var rng = SeededRandom(seed: seed)
            for i in 0..<8 {
                let lit = rng.unit() < 0.78
                let color = lit
                    ? UIColor(hex: 0xFFD59A).withAlphaComponent(rng.cg(0.65, 1))
                    : UIColor(hex: 0x1A1E26)
                color.setFill()
                c.fill(CGRect(x: CGFloat(i) * 32 + 4, y: 5, width: 24, height: 22))
            }
        }
    }

    private static func makeSoftDot() -> UIImage {
        let size = CGSize(width: 32, height: 32)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                let center = CGPoint(x: 16, y: 16)
                ctx.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                 endCenter: center, endRadius: 16, options: [])
            }
        }
    }

    private static func makeEmblemImage(_ route: RouteType) -> UIImage {
        let content = ZStack {
            Circle().fill(Color.black.opacity(0.72))
            Circle().stroke(route.color.opacity(0.55), lineWidth: 4)
            RouteEmblem(route: route, lineWidth: 10).padding(34)
        }
        .frame(width: 160, height: 160)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.uiImage ?? UIImage()
    }

    // MARK: Geometry helpers

    /// Sweeps a 2D cross-section along sampled spline points. `profile` holds (point, normal) in
    /// (lateral, vertical) space; `edges` lists profile index pairs that form quads.
    private static func sweep(samples: [SIMD3<Float>],
                              profile: [(SIMD2<Float>, SIMD2<Float>)],
                              edges: [(Int, Int)],
                              lateralOffset: Float,
                              verticalOffset: Float) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt32] = []
        let up = SIMD3<Float>(0, 1, 0)
        let n = samples.count
        vertices.reserveCapacity(n * profile.count)
        normals.reserveCapacity(n * profile.count)

        for i in 0..<n {
            var t = samples[min(i + 1, n - 1)] - samples[max(i - 1, 0)]
            if simd_length(t) < 1e-5 { t = SIMD3<Float>(0, 0, 1) }
            t = simd_normalize(t)
            let side = simd_normalize(simd_cross(up, t))
            let center = samples[i] + side * lateralOffset + up * verticalOffset
            for (point, normal) in profile {
                let v = center + side * point.x + up * point.y
                let nn = side * normal.x + up * normal.y
                vertices.append(SCNVector3(v))
                normals.append(SCNVector3(nn))
            }
        }

        let pc = profile.count
        for i in 0..<(n - 1) {
            for (a, b) in edges {
                let a0 = UInt32(i * pc + a), b0 = UInt32(i * pc + b)
                let a1 = UInt32((i + 1) * pc + a), b1 = UInt32((i + 1) * pc + b)
                indices.append(contentsOf: [a0, a1, b0, b0, a1, b1])
            }
        }

        let vertexSource = SCNGeometrySource(vertices: vertices)
        let normalSource = SCNGeometrySource(normals: normals)
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vertexSource, normalSource], elements: [element])
    }

    private static func yaw(of direction: SIMD3<Float>) -> Float {
        atan2f(direction.x, direction.z)
    }

    // MARK: Tracks

    private func buildTracks() {
        let trackRoot = SCNNode()
        let steel = Self.plainMaterial(UIColor(hex: 0xA7AFBC), metalness: 0.85, roughness: 0.28)
        let girderMaterial = Self.plainMaterial(UIColor(hex: 0x4A4E56), metalness: 0, roughness: 0.95)

        let railRadius: Float = 0.035
        var circle: [(SIMD2<Float>, SIMD2<Float>)] = []
        var circleEdges: [(Int, Int)] = []
        for k in 0..<6 {
            let a = Float(k) / 6 * 2 * .pi
            let dir = SIMD2<Float>(cosf(a), sinf(a))
            circle.append((dir * railRadius, dir))
            circleEdges.append((k, (k + 1) % 6))
        }

        let hw: Float = 0.31, hh: Float = 0.17
        let rect: [(SIMD2<Float>, SIMD2<Float>)] = [
            (SIMD2(-hw, hh), SIMD2(0, 1)), (SIMD2(hw, hh), SIMD2(0, 1)),
            (SIMD2(hw, hh), SIMD2(1, 0)), (SIMD2(hw, -hh), SIMD2(1, 0)),
            (SIMD2(hw, -hh), SIMD2(0, -1)), (SIMD2(-hw, -hh), SIMD2(0, -1)),
            (SIMD2(-hw, -hh), SIMD2(-1, 0)), (SIMD2(-hw, hh), SIMD2(-1, 0))
        ]
        let rectEdges = [(0, 1), (2, 3), (4, 5), (6, 7)]

        let sleeperGeometry = SCNBox(width: 0.6, height: 0.05, length: 0.11, chamferRadius: 0)
        sleeperGeometry.materials = [Self.plainMaterial(UIColor(hex: 0x2B2E34), metalness: 0.1, roughness: 0.9)]
        let pierGeometry = SCNBox(width: 0.44, height: 30, length: 0.44, chamferRadius: 0.02)
        pierGeometry.materials = [concreteMaterial(tone: 0.55)]

        let sleepers = SCNNode()
        let piers = SCNNode()
        let up = SIMD3<Float>(0, 1, 0)

        for seg in network.segments {
            let s = seg.samples
            for offset in [-SceneTuning.railGauge, SceneTuning.railGauge] {
                let rail = SCNNode(geometry: Self.sweep(samples: s, profile: circle, edges: circleEdges,
                                                        lateralOffset: offset, verticalOffset: 0.03))
                rail.geometry?.materials = [steel]
                trackRoot.addChildNode(rail)
            }
            let girder = SCNNode(geometry: Self.sweep(samples: s, profile: rect, edges: rectEdges,
                                                      lateralOffset: 0, verticalOffset: -0.22))
            girder.geometry?.materials = [girderMaterial]
            girder.castsShadow = true
            trackRoot.addChildNode(girder)

            var d: Float = 0.3
            while d < seg.length {
                let node = SCNNode(geometry: sleeperGeometry)
                node.simdPosition = seg.position(at: d) + up * -0.025
                node.simdOrientation = simd_quatf(angle: Self.yaw(of: seg.tangent(at: d)), axis: up)
                sleepers.addChildNode(node)
                d += 0.55
            }

            var pd: Float = 1.4
            while pd < seg.length - 0.8 {
                let node = SCNNode(geometry: pierGeometry)
                node.simdPosition = seg.position(at: pd) + SIMD3<Float>(0, -0.39 - 15, 0)
                piers.addChildNode(node)
                pd += 3.6
            }

            for (i, p) in s.enumerated() where i % 4 == 0 {
                framingPoints.append(p)
                framingPoints.append(p + SIMD3<Float>(0, 0.9, 0))
            }
        }

        trackRoot.addChildNode(sleepers.flattenedClone())
        trackRoot.addChildNode(piers.flattenedClone())
        scene.rootNode.addChildNode(trackRoot)
    }

    // MARK: Junctions

    private func buildJunctions() {
        let up = SIMD3<Float>(0, 1, 0)
        let steelBright = Self.plainMaterial(UIColor(hex: 0xC9D0DA), metalness: 0.9, roughness: 0.22)
        for j in network.junctions {
            let slab = SCNNode(geometry: SCNBox(width: 2.6, height: 0.5, length: 3.0, chamferRadius: 0.02))
            slab.geometry?.materials = [concreteMaterial(tone: 0.7)]
            slab.simdPosition = j.position + SIMD3<Float>(0, -0.66, 0.7)
            scene.rootNode.addChildNode(slab)

            let pivot = SCNNode()
            pivot.simdPosition = j.position + SIMD3<Float>(0, 0.07, 0)
            let blade = SCNNode(geometry: SCNBox(width: 0.07, height: 0.06, length: 1.5, chamferRadius: 0.015))
            blade.geometry?.materials = [steelBright]
            blade.position = SCNVector3(0, 0, 0.75)
            pivot.addChildNode(blade)
            let tip = SCNNode(geometry: SCNSphere(radius: 0.065))
            tip.geometry?.materials = [Self.emissiveMaterial(Palette.amber, intensity: 2)]
            tip.position = SCNVector3(0, 0.03, 1.5)
            pivot.addChildNode(tip)
            scene.rootNode.addChildNode(pivot)

            let hub = SCNNode(geometry: SCNCylinder(radius: 0.13, height: 0.1))
            hub.geometry?.materials = [Self.emissiveMaterial(Palette.amber, intensity: 1.2)]
            hub.simdPosition = j.position + SIMD3<Float>(0, 0.05, 0)
            scene.rootNode.addChildNode(hub)

            let leftSeg = network.segments[j.left]
            let rightSeg = network.segments[j.right]
            let leftDir = leftSeg.position(at: 1.5) - j.position
            let rightDir = rightSeg.position(at: 1.5) - j.position
            switchAngles[j.id] = (Self.yaw(of: leftDir), Self.yaw(of: rightDir))
            switchPivots[j.id] = pivot

            let ringGeometry = SCNTube(innerRadius: 0.95, outerRadius: 1.02, height: 0.015)
            ringGeometry.materials = [Self.emissiveMaterial(Palette.amber, intensity: 1.3)]
            let ring = SCNNode(geometry: ringGeometry)
            ring.simdPosition = j.position + SIMD3<Float>(0, 0.01, 0.55)
            ring.opacity = 0.3
            scene.rootNode.addChildNode(ring)
            junctionRings[j.id] = ring

            var materials: [SCNMaterial] = []
            for (seg, sign) in [(leftSeg, Float(-1)), (rightSeg, Float(1))] {
                let d: Float = 2.3
                let t = seg.tangent(at: d)
                let side = simd_normalize(simd_cross(up, t))
                let base = seg.position(at: d) + side * (0.5 * sign)
                let post = SCNNode(geometry: SCNCylinder(radius: 0.025, height: 0.6))
                post.geometry?.materials = [steelBright]
                post.simdPosition = base + SIMD3<Float>(0, 0.3, 0)
                scene.rootNode.addChildNode(post)
                let material = Self.emissiveMaterial(Palette.signalGreen, intensity: 2)
                let lamp = SCNNode(geometry: SCNSphere(radius: 0.085))
                lamp.geometry?.materials = [material]
                lamp.simdPosition = base + SIMD3<Float>(0, 0.66, 0)
                scene.rootNode.addChildNode(lamp)
                materials.append(material)
            }
            branchLamps[j.id] = (materials[0], materials[1])
            setSwitch(j.id, state: j.state, animated: false)
        }
    }

    // MARK: Stations

    private func buildStations() {
        let canopyMaterial = concreteMaterial(tone: 0.8)
        for route in RouteType.allCases {
            let seg = network.stationSegment(for: route)
            let t = seg.tangent(at: seg.length)
            let center = seg.position(at: seg.length - 2.1)

            let station = SCNNode()
            station.simdPosition = center
            station.simdOrientation = simd_quatf(angle: Self.yaw(of: t), axis: SIMD3<Float>(0, 1, 0))
            scene.rootNode.addChildNode(station)

            let base = SCNNode(geometry: SCNBox(width: 3.0, height: 1.4, length: 5.2, chamferRadius: 0.03))
            base.geometry?.materials = [concreteMaterial(tone: 0.75)]
            base.position = SCNVector3(0, -0.39 - 0.7, 0)
            station.addChildNode(base)

            for side: Float in [-1, 1] {
                let walk = SCNNode(geometry: SCNBox(width: 0.7, height: 0.5, length: 4.6, chamferRadius: 0.02))
                walk.geometry?.materials = [concreteMaterial(tone: 0.9)]
                walk.position = SCNVector3(side * 0.82, -0.15, 0)
                station.addChildNode(walk)
            }

            for z: Float in [-1.6, 1.6] {
                let pillar = SCNNode(geometry: SCNBox(width: 0.12, height: 1.4, length: 0.12, chamferRadius: 0))
                pillar.geometry?.materials = [canopyMaterial]
                pillar.position = SCNVector3(1.12, 0.55, z)
                station.addChildNode(pillar)
            }
            let canopy = SCNNode(geometry: SCNBox(width: 2.6, height: 0.08, length: 4.2, chamferRadius: 0.01))
            canopy.geometry?.materials = [canopyMaterial]
            canopy.position = SCNVector3(0, 1.28, 0)
            station.addChildNode(canopy)

            let strip = SCNNode(geometry: SCNBox(width: 0.07, height: 0.03, length: 3.8, chamferRadius: 0))
            strip.geometry?.materials = [Self.emissiveMaterial(Palette.amber, intensity: 2.2)]
            strip.position = SCNVector3(0, 1.22, 0)
            station.addChildNode(strip)

            let lamp = SCNLight()
            lamp.type = .omni
            lamp.color = Palette.amber
            lamp.intensity = SceneTuning.lampBaseIntensity
            lamp.attenuationStartDistance = 0
            lamp.attenuationEndDistance = 5.5
            let lampNode = SCNNode()
            lampNode.light = lamp
            lampNode.position = SCNVector3(0, 1.05, 0)
            station.addChildNode(lampNode)
            stationLamps[route] = lamp

            let emblemPlane = SCNPlane(width: 1.3, height: 1.3)
            let emblemMaterial = SCNMaterial()
            emblemMaterial.lightingModel = .constant
            emblemMaterial.diffuse.contents = emblemImages[route]
            emblemMaterial.writesToDepthBuffer = false
            emblemMaterial.isDoubleSided = true
            emblemPlane.materials = [emblemMaterial]
            let emblem = SCNNode(geometry: emblemPlane)
            emblem.position = SCNVector3(0, 2.3, 0)
            emblem.constraints = [SCNBillboardConstraint()]
            emblem.renderingOrder = 10
            station.addChildNode(emblem)

            let buffer = SCNNode(geometry: SCNBox(width: 0.62, height: 0.22, length: 0.14, chamferRadius: 0.02))
            buffer.geometry?.materials = [Self.emissiveMaterial(Palette.signalRed, intensity: 1.5)]
            buffer.position = SCNVector3(0, 0.12, 2.35)
            station.addChildNode(buffer)

            let ringGeometry = SCNTube(innerRadius: 0.55, outerRadius: 0.62, height: 0.012)
            ringGeometry.materials = [Self.emissiveMaterial(route.uiColor, intensity: 2)]
            let ring = SCNNode(geometry: ringGeometry)
            ring.position = SCNVector3(0, 0.12, 0)
            ring.opacity = 0
            station.addChildNode(ring)
            stationRings[route] = ring

            let worldEmblemTop = station.simdConvertPosition(SIMD3<Float>(0, 3.0, 0), to: nil)
            framingPoints.append(worldEmblemTop)
            for x: Float in [-1.5, 1.5] {
                for z: Float in [-2.6, 2.6] {
                    framingPoints.append(station.simdConvertPosition(SIMD3<Float>(x, 0, z), to: nil))
                }
            }
        }
    }

    // MARK: Tunnel & monoliths

    private func buildTunnel() {
        let trunk = network.segments[network.trunkID]
        let start = trunk.position(at: 0)
        let frontZ = start.z + 1.0
        let height: Float = 44
        let block = SCNNode(geometry: SCNBox(width: 4.6, height: CGFloat(height), length: 6, chamferRadius: 0.04))
        block.geometry?.materials = [concreteMaterial(tone: 0.6)]
        block.simdPosition = SIMD3<Float>(start.x, start.y + 2.6 - height / 2, frontZ - 3)
        scene.rootNode.addChildNode(block)

        let mouth = SCNNode(geometry: SCNPlane(width: 1.3, height: 1.15))
        let mouthMaterial = SCNMaterial()
        mouthMaterial.lightingModel = .constant
        mouthMaterial.diffuse.contents = UIColor.black
        mouth.geometry?.materials = [mouthMaterial]
        mouth.simdPosition = SIMD3<Float>(start.x, start.y + 0.3, frontZ + 0.01)
        scene.rootNode.addChildNode(mouth)

        let lintel = SCNNode(geometry: SCNBox(width: 1.9, height: 0.05, length: 0.05, chamferRadius: 0))
        lintel.geometry?.materials = [Self.emissiveMaterial(Palette.amber, intensity: 2)]
        lintel.simdPosition = SIMD3<Float>(start.x, start.y + 1.12, frontZ + 0.03)
        scene.rootNode.addChildNode(lintel)

        let signal = SCNNode(geometry: SCNSphere(radius: 0.08))
        signal.geometry?.materials = [Self.emissiveMaterial(Palette.signalGreen, intensity: 2)]
        signal.simdPosition = SIMD3<Float>(start.x + 1.4, start.y + 1.6, frontZ + 0.06)
        scene.rootNode.addChildNode(signal)

        framingPoints.append(SIMD3<Float>(start.x, start.y + 1.2, frontZ))
    }

    private func buildMonoliths() {
        var rng = SeededRandom(seed: 0x5EED_0A11)
        let railY = TrackNetwork.railHeight
        var trackXZ: [SIMD2<Float>] = []
        for seg in network.segments {
            for (i, p) in seg.samples.enumerated() where i % 2 == 0 {
                trackXZ.append(SIMD2<Float>(p.x, p.z))
            }
        }
        var stationXZ: [SIMD2<Float>] = []
        for route in RouteType.allCases {
            let seg = network.stationSegment(for: route)
            let p = seg.position(at: seg.length - 2)
            stationXZ.append(SIMD2<Float>(p.x, p.z))
        }

        let container = SCNNode()
        var placed = 0
        var attempts = 0
        while placed < 46 && attempts < 600 {
            attempts += 1
            let x = rng.float(-17, 17)
            let z = rng.float(-30, 15)
            let w = rng.float(1.6, 4.6)
            let d = rng.float(1.6, 4.6)
            let radius = max(w, d) * 0.5
            let xz = SIMD2<Float>(x, z)

            var nearestTrack = Float.greatestFiniteMagnitude
            for p in trackXZ { nearestTrack = min(nearestTrack, simd_distance(p, xz)) }
            var nearestStation = Float.greatestFiniteMagnitude
            for p in stationXZ { nearestStation = min(nearestStation, simd_distance(p, xz)) }

            var top: Float
            if nearestTrack < radius + 1.4 || nearestStation < radius + 3.2 {
                // Under or beside the line: keep well below the rails so it never hides a train.
                if nearestTrack < radius + 0.6 { continue }
                top = railY - rng.float(1.6, 6)
            } else if z < -18 || abs(x) > 8 {
                // Far or flanking: tall brutalist towers dissolving into the fog.
                top = railY + rng.float(-3, 7)
                if z > 0 { top = min(top, railY - 0.5) }
            } else {
                top = railY - rng.float(1, 5)
            }
            let bottom: Float = -44
            let height = top - bottom
            let box = SCNBox(width: CGFloat(w), height: CGFloat(height), length: CGFloat(d), chamferRadius: 0.03)
            box.materials = [concreteMaterial(tone: CGFloat(rng.float(0.35, 0.7)))]
            let node = SCNNode(geometry: box)
            node.simdPosition = SIMD3<Float>(x, bottom + height / 2, z)
            container.addChildNode(node)

            // A few towers get a single lit window slit.
            if top > railY + 1 && rng.unit() < 0.45 {
                let slit = SCNNode(geometry: SCNBox(width: 0.08, height: CGFloat(rng.float(0.6, 2.2)),
                                                    length: 0.02, chamferRadius: 0))
                slit.geometry?.materials = [Self.emissiveMaterial(UIColor(hex: 0xFFC77A), intensity: 1.4)]
                slit.simdPosition = SIMD3<Float>(x + rng.float(-w * 0.3, w * 0.3),
                                                 top - rng.float(0.8, 2.5),
                                                 z + d / 2 + 0.012)
                container.addChildNode(slit)
            }
            placed += 1
        }
        scene.rootNode.addChildNode(container)
    }

    // MARK: Particles

    private func configureParticles() {
        let dot = Self.makeSoftDot()

        let sparks = SCNParticleSystem()
        sparks.loops = false
        sparks.birthRate = 220
        sparks.emissionDuration = 0.05
        sparks.particleLifeSpan = 0.38
        sparks.particleLifeSpanVariation = 0.15
        sparks.particleVelocity = 3.2
        sparks.particleVelocityVariation = 1.4
        sparks.spreadingAngle = 75
        sparks.emittingDirection = SCNVector3(0, 1, 0)
        sparks.acceleration = SCNVector3(0, -9.8, 0)
        sparks.particleSize = 0.06
        sparks.particleSizeVariation = 0.03
        sparks.particleColor = UIColor(hex: 0xFFB347)
        sparks.particleColorVariation = SCNVector4(0.04, 0.1, 0.15, 0)
        sparks.particleImage = dot
        sparks.blendMode = .additive
        sparks.isLightingEnabled = false
        sparks.stretchFactor = 0.035
        sparkSystem = sparks

        let debris = SCNParticleSystem()
        debris.loops = false
        debris.birthRate = 2400
        debris.emissionDuration = 0.06
        debris.particleLifeSpan = 0.9
        debris.particleLifeSpanVariation = 0.4
        debris.particleVelocity = 5
        debris.particleVelocityVariation = 3
        debris.spreadingAngle = 180
        debris.emittingDirection = SCNVector3(0, 1, 0)
        debris.acceleration = SCNVector3(0, -9.8, 0)
        debris.particleSize = 0.08
        debris.particleSizeVariation = 0.05
        debris.particleColor = UIColor(hex: 0xFF7A2E)
        debris.particleColorVariation = SCNVector4(0.06, 0.2, 0.2, 0)
        debris.particleImage = dot
        debris.blendMode = .additive
        debris.isLightingEnabled = false
        debris.stretchFactor = 0.05
        debrisSystem = debris
    }

    // MARK: Trains

    private func makeTrainVisual() -> TrainVisual {
        visualCounter += 1
        var carriages: [SCNNode] = []
        var roofStrips: [SCNNode] = []
        for i in 0..<5 {
            let car = SCNNode(geometry: carriageGeometry)
            let windows = windowGeometries[(i + visualCounter) % windowGeometries.count]
            for side: Float in [-1, 1] {
                let strip = SCNNode(geometry: windows)
                strip.position = SCNVector3(side * 0.272, 0.05, 0)
                car.addChildNode(strip)
            }
            let roof = SCNNode(geometry: roofStripGeometry)
            roof.position = SCNVector3(0, 0.215, 0)
            roof.isHidden = true
            car.addChildNode(roof)
            roofStrips.append(roof)
            car.isHidden = true
            car.castsShadow = false
            trainLayer.addChildNode(car)
            carriages.append(car)
        }

        let head = carriages[0]
        let noseMaterial = Self.emissiveMaterial(Palette.amber, intensity: 2.2)
        let nose = SCNNode(geometry: SCNBox(width: 0.44, height: 0.24, length: 0.05, chamferRadius: 0.02))
        nose.geometry?.materials = [noseMaterial]
        nose.position = SCNVector3(0, 0.02, 0.5)
        head.addChildNode(nose)

        let beamMaterial = SCNMaterial()
        beamMaterial.lightingModel = .constant
        beamMaterial.diffuse.contents = UIColor(red: 0.2, green: 0.18, blue: 0.14, alpha: 1)
        beamMaterial.blendMode = .add
        beamMaterial.writesToDepthBuffer = false
        beamMaterial.isDoubleSided = true
        let cone = SCNCone(topRadius: 0.07, bottomRadius: 0.9, height: 3.4)
        cone.materials = [beamMaterial]
        let beam = SCNNode(geometry: cone)
        beam.eulerAngles = SCNVector3(-Float.pi / 2 + 0.1, 0, 0)
        beam.position = SCNVector3(0, -0.1, 0.52 + 1.7)
        beam.renderingOrder = 5
        head.addChildNode(beam)

        let emblemMaterial = SCNMaterial()
        emblemMaterial.lightingModel = .constant
        emblemMaterial.writesToDepthBuffer = false
        emblemMaterial.isDoubleSided = true
        let plane = SCNPlane(width: 0.5, height: 0.5)
        plane.materials = [emblemMaterial]
        let emblem = SCNNode(geometry: plane)
        emblem.position = SCNVector3(0, 0.66, 0.1)
        emblem.constraints = [SCNBillboardConstraint()]
        emblem.renderingOrder = 10
        head.addChildNode(emblem)

        let beacon = SCNNode(geometry: beaconGeometry)
        beacon.runAction(.repeatForever(.sequence([
            .fadeOpacity(to: 0.15, duration: 0.45),
            .fadeOpacity(to: 1.0, duration: 0.45)
        ])))

        return TrainVisual(carriages: carriages, roofStrips: roofStrips, noseMaterial: noseMaterial,
                           emblemNode: emblem, emblemMaterial: emblemMaterial,
                           beamMaterial: beamMaterial, beacon: beacon)
    }
}

// MARK: - SwiftUI bridge

/// SCNView that reports layout changes so the camera can be re-framed for the current device.
final class FramingSCNView: SCNView {
    var hudTop: CGFloat = 0
    var hudBottom: CGFloat = 0
    var onLayout: (@MainActor (CGSize, CGFloat, CGFloat) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size, hudTop, hudBottom)
    }
}

struct GameSceneView: UIViewRepresentable {
    let engine: GameEngine
    var hudTop: CGFloat
    var hudBottom: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    func makeUIView(context: Context) -> FramingSCNView {
        let view = FramingSCNView(frame: .zero, options: nil)
        view.scene = engine.sceneBuilder.scene
        view.pointOfView = engine.sceneBuilder.cameraNode
        view.backgroundColor = Palette.fog
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = true
        view.isPlaying = true
        view.allowsCameraControl = false
        view.isMultipleTouchEnabled = false
        view.hudTop = hudTop
        view.hudBottom = hudBottom
        let builder = engine.sceneBuilder
        view.onLayout = { size, top, bottom in
            builder.frameCamera(viewSize: size, topInset: top, bottomInset: bottom)
        }
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        engine.attach(view: view)
        return view
    }

    func updateUIView(_ uiView: FramingSCNView, context: Context) {
        if uiView.hudTop != hudTop || uiView.hudBottom != hudBottom {
            uiView.hudTop = hudTop
            uiView.hudBottom = hudBottom
            uiView.setNeedsLayout()
        }
    }

    final class Coordinator: NSObject {
        let engine: GameEngine

        init(engine: GameEngine) {
            self.engine = engine
        }

        /// Gesture recognizer actions are always delivered on the main thread.
        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            let engine = self.engine
            MainActor.assumeIsolated {
                guard let view = recognizer.view else { return }
                engine.handleTap(at: recognizer.location(in: view))
            }
        }
    }
}
