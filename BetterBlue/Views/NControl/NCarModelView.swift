//
//  NCarModelView.swift
//  N Link
//
//  The 3D Ioniq 5 N at the top of the Car tab. Drag to spin it,
//  double-tap to reset the angle. The model mirrors live status:
//  lamps flash on lock/unlock, the charge port glows while plugged in
//  (and pulses while charging), the glass glows while climate runs,
//  and open doors / trunk / hood show as a warning chip. The model's
//  body is one piece, so openings can't animate.
//
//  Asset: `Resources/IoniqN.usdz`, built from "2024 Hyundai Ioniq 5 N"
//  by Ddiaz Design (CC BY-NC 4.0). See Settings › Credits.
//

import BetterBlueKit
import OSLog
import RealityKit
import SwiftUI

private let log = Logger(subsystem: "com.dfmcphee.NControl", category: "CarModel")

// MARK: - State

/// What the model shows, derived from the vehicle so the scene only
/// updates when something visible changes.
struct NCarModelState: Equatable {
    var locked: Bool?
    var openings: [String]
    var pluggedIn: Bool
    var charging: Bool
    var climateOn: Bool
    var climateWarm: Bool

    init(locked: Bool? = true, openings: [String] = [], pluggedIn: Bool = false,
         charging: Bool = false, climateOn: Bool = false, climateWarm: Bool = false) {
        (self.locked, self.openings, self.pluggedIn, self.charging, self.climateOn, self.climateWarm) =
            (locked, openings, pluggedIn, charging, climateOn, climateWarm)
    }

    @MainActor
    init(vehicle: BBVehicle) {
        switch vehicle.lockStatus {
        case .locked: locked = true
        case .unlocked: locked = false
        default: locked = nil
        }

        var openings: [String] = []
        if let doors = vehicle.doorOpen {
            let named = [
                (doors.frontLeft, "Front-left door"), (doors.frontRight, "Front-right door"),
                (doors.backLeft, "Rear-left door"), (doors.backRight, "Rear-right door"),
            ]
            openings += named.filter(\.0).map(\.1)
        }
        if vehicle.trunkOpen == true { openings.append("Trunk") }
        if vehicle.hoodOpen == true { openings.append("Hood") }
        self.openings = openings

        pluggedIn = vehicle.evStatus?.pluggedIn ?? false
        charging = vehicle.evStatus?.charging ?? false

        let climate = vehicle.climateStatus
        climateOn = climate?.airControlOn ?? false
        if let temperature = climate?.temperature {
            climateWarm = temperature.units.convert(temperature.value, to: .celsius) >= 22
        } else {
            climateWarm = false
        }
    }

    var openingsSummary: String? {
        switch openings.count {
        case 0: nil
        case 1: "\(openings[0]) open"
        default: "\(openings.count) openings"
        }
    }
}

// MARK: - View

/// Fills whatever frame it is given; the camera reframes to fit.
struct NCarModelView: View {
    let vehicle: BBVehicle
    var showsBadges = true

    var body: some View {
        NCarModelStage(state: NCarModelState(vehicle: vehicle), name: vehicle.displayName, showsBadges: showsBadges)
    }
}

struct NCarModelStage: View {
    let state: NCarModelState
    let name: String
    /// Lock badge and openings chip. Off where the surrounding screen
    /// already says the same thing.
    var showsBadges = true

    /// Front three-quarter view, the classic configurator angle.
    private static let restingYaw: Float = 0.65

    init(state: NCarModelState, name: String, showsBadges: Bool = true, initialYaw: Float? = nil) {
        self.state = state
        self.name = name
        self.showsBadges = showsBadges
        _yaw = State(initialValue: initialYaw ?? Self.restingYaw)
    }

    @State private var rig = NCarRig()
    @State private var yaw: Float = Self.restingYaw
    @State private var dragStartYaw: Float?
    @State private var aspect: Float = 1.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if rig.loadFailed {
                Image(systemName: "car.side.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(NTheme.borderStrong)
            } else {
                scene(state: state)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Float.self) { proxy in
            Float(proxy.size.width / max(proxy.size.height, 1))
        } action: { aspect = $0 }
        .overlay(alignment: .topTrailing) { if showsBadges { lockBadge(state.locked) } }
        .overlay(alignment: .bottom) { if showsBadges { openingsChip(state.openingsSummary) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(state))
        .accessibilityAdjustableAction { direction in
            yaw += direction == .increment ? .pi / 4 : -.pi / 4
        }
    }

    private func scene(state: NCarModelState) -> some View {
        RealityView { content in
            content.camera = .virtual
            await rig.build(into: &content)
            rig.frame(aspect: aspect)
            rig.apply(state, yaw: yaw, animated: false, reduceMotion: reduceMotion)
        } update: { _ in
            rig.frame(aspect: aspect)
            rig.apply(state, yaw: yaw, animated: dragStartYaw == nil, reduceMotion: reduceMotion)
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let start = dragStartYaw ?? yaw
                    dragStartYaw = start
                    yaw = start + Float(value.translation.width) * 0.012
                }
                .onEnded { _ in dragStartYaw = nil }
        )
        // The turntable animates by quaternion, so this always takes
        // the short way round.
        .onTapGesture(count: 2) { yaw = Self.restingYaw }
        .opacity(rig.isLoaded ? 1 : 0)
        .animation(.easeOut(duration: 0.4), value: rig.isLoaded)
    }

    @ViewBuilder
    private func lockBadge(_ locked: Bool?) -> some View {
        if let locked {
            Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(locked ? NTheme.text : NTheme.onAccent)
                .frame(width: 32, height: 32)
                .background(locked ? NTheme.cardRaised : NTheme.accent, in: Circle())
                .overlay(Circle().stroke(NTheme.border, lineWidth: locked ? 1 : 0))
                .padding(.top, 4)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    @ViewBuilder
    private func openingsChip(_ summary: String?) -> some View {
        if let summary {
            Label(summary, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NTheme.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(NTheme.warning, in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private func accessibilityText(_ state: NCarModelState) -> String {
        var parts = ["3D model of \(name)"]
        if let locked = state.locked { parts.append(locked ? "Locked" : "Unlocked") }
        if !state.openings.isEmpty { parts.append(state.openings.joined(separator: ", ") + " open") }
        if state.charging { parts.append("Charging") } else if state.pluggedIn { parts.append("Plugged in") }
        if state.climateOn { parts.append("Climate running") }
        return parts.joined(separator: ". ")
    }
}

// MARK: - Scene

/// Owns the RealityKit entities and turns `NCarModelState` changes into
/// scene changes. Lives in `@State` so it survives view updates.
@MainActor
@Observable
final class NCarRig {
    private(set) var isLoaded = false
    private(set) var loadFailed = false

    @ObservationIgnored private let turntable = Entity()
    @ObservationIgnored private var lamps: Entity?
    @ObservationIgnored private var lampMaterials: [any RealityKit.Material] = []
    @ObservationIgnored private var glass: [(Entity, [any RealityKit.Material])] = []
    @ObservationIgnored private var chargePort: Entity?
    @ObservationIgnored private var handles: [DoorHandle] = []
    @ObservationIgnored private var appliedState: NCarModelState?
    @ObservationIgnored private var appliedYaw: Float?
    @ObservationIgnored private var lampTask: Task<Void, Never>?
    @ObservationIgnored private let camera = PerspectiveCamera()
    @ObservationIgnored private var carSize: SIMD3<Float> = .zero
    @ObservationIgnored private var framedAspect: Float?

    private static let fieldOfView: Float = 26

    /// Ioniq 5 N overall length, metres.
    private static let carLength: Float = 4.715

    func build(into content: inout RealityViewCameraContent) async {
        let root = Entity()
        content.add(root)
        root.addChild(turntable)

        let car: Entity
        do {
            car = try await NCarModelCache.load()
        } catch {
            log.error("Model failed to load: \(error.localizedDescription, privacy: .public)")
            loadFailed = true
            return
        }

        // The source model is authored in centimetres and imports at
        // 1/100 scale. Scale it to the real car's length so lights,
        // the charge port and the camera can all work in metres.
        let raw = car.visualBounds(relativeTo: nil).extents
        car.scale *= Self.carLength / max(raw.x, raw.z, .leastNonzeroMagnitude)

        // Sit the car on the origin, centred on its footprint.
        let bounds = car.visualBounds(relativeTo: nil)
        car.position = [-bounds.center.x, -bounds.min.y, -bounds.center.z]
        turntable.addChild(car)
        let size = bounds.extents
        log.info("Model loaded. extents=\(size.debugDescription, privacy: .public) center=\(bounds.center.debugDescription, privacy: .public)")

        await addLighting(to: root, receivers: [car])
        await addContactShadow(to: turntable, size: size)
        findParts(in: car)
        findHandles(in: car)
        addChargePort(to: turntable, size: size)

        camera.camera.fieldOfViewInDegrees = Self.fieldOfView
        root.addChild(camera)
        carSize = size

        isLoaded = true
    }

    /// Pulls the camera back until the car fits a frame of this aspect
    /// (width / height) at any spin angle, looking down slightly.
    func frame(aspect: Float) {
        guard isLoaded, aspect.isFinite, aspect > 0, framedAspect != aspect else { return }
        framedAspect = aspect
        let halfTan = tan(Self.fieldOfView * .pi / 360)
        // Widest silhouette while spinning is about the footprint's
        // diagonal; seen from above, the car looks taller than it is.
        let halfWidth = (carSize.x * carSize.x + carSize.z * carSize.z).squareRoot() * 0.5
        let halfHeight = carSize.y * 0.8
        let distance = max(halfWidth / (halfTan * aspect), halfHeight / halfTan) * 1.04
        let elevation: Float = 12 * .pi / 180
        let target: SIMD3<Float> = [0, carSize.y * 0.42, 0]
        camera.look(
            at: target,
            from: target + [0, distance * sin(elevation), distance * cos(elevation)],
            relativeTo: nil
        )
    }

    func apply(_ state: NCarModelState, yaw: Float, animated: Bool, reduceMotion: Bool) {
        guard isLoaded else { return }

        if appliedYaw != yaw {
            var transform = turntable.transform
            transform.rotation = simd_quatf(angle: yaw, axis: [0, 1, 0])
            if animated, appliedYaw != nil {
                turntable.move(to: transform, relativeTo: turntable.parent, duration: 0.45, timingFunction: .easeInOut)
            } else {
                turntable.transform = transform
            }
            appliedYaw = yaw
        }

        guard state != appliedState else { return }
        let previous = appliedState
        appliedState = state

        // Cars blink once to lock and twice to unlock.
        if let was = previous?.locked, let now = state.locked, was != now {
            flashLamps(times: now ? 1 : 2)
        }
        // Flush when locked (or unknown), popped out when unlocked. Only
        // animate a change the user could have caused, not the first draw.
        let popped = state.locked == false
        if previous == nil || (previous?.locked == false) != popped {
            setHandles(popped: popped, animated: previous != nil && !reduceMotion)
        }
        setCabinGlow(on: state.climateOn, warm: state.climateWarm)
        setChargePort(pluggedIn: state.pluggedIn, charging: state.charging, reduceMotion: reduceMotion)
    }

    // MARK: Parts

    private func findParts(in car: Entity) {
        if let lights = car.findEntity(named: "Lights").flatMap(Self.modelEntity) {
            lamps = lights
            lampMaterials = lights.components[ModelComponent.self]?.materials ?? []
        }
        for name in ["Glass"] {
            if let entity = car.findEntity(named: name).flatMap(Self.modelEntity),
               let materials = entity.components[ModelComponent.self]?.materials {
                glass.append((entity, materials))
            }
        }
    }

    /// USDZ imports put the mesh one level below the named Xform.
    private static func modelEntity(_ entity: Entity) -> Entity? {
        if entity.components.has(ModelComponent.self) { return entity }
        for child in entity.children {
            if let found = modelEntity(child) { return found }
        }
        return nil
    }

    // MARK: Door handles

    private struct DoorHandle {
        let entity: Entity
        let flush: Transform
        let popped: Transform
    }

    /// How far a handle's free end swings out, metres. The real ones
    /// move 2–3 cm, which is under two points at this size, so this is
    /// exaggerated.
    private static let handlePop: Float = 0.06

    /// Which end stays at the door when a handle deploys. The Ioniq 5's
    /// handles hinge at the front and swing their rear end out.
    private static let handlePivotsAtFront = true

    private func findHandles(in car: Entity) {
        for name in ["HandleFL", "HandleFR", "HandleRL", "HandleRR"] {
            guard let handle = car.findEntity(named: name),
                  let parent = handle.parent,
                  let mesh = Self.modelEntity(handle) else { continue }
            let bounds = handle.visualBounds(relativeTo: turntable)
            guard !bounds.isEmpty else { continue }
            let side: Float = bounds.center.x > 0 ? 1 : -1
            let outward: SIMD3<Float> = [side * Self.handlePop, 0, 0]

            // Swing about a vertical hinge at one end of the handle, so the
            // free end angles out. In turntable space the car's front is
            // +Z and its right side +X.
            let length = max(bounds.extents.z, .leastNonzeroMagnitude)
            let hingeZ = Self.handlePivotsAtFront ? bounds.max.z : bounds.min.z
            let hinge: SIMD3<Float> = [bounds.center.x, bounds.center.y, hingeZ]
            // Rotating about +Y moves a point behind the hinge (−Z) toward
            // −X, so the sign depends on which side and which end swings.
            let swingSign: Float = Self.handlePivotsAtFront ? -side : side
            let angle = swingSign * atan(Self.handlePop / length)
            let swing = Transform(rotation: simd_quatf(angle: angle, axis: [0, 1, 0])).matrix
            let toHinge = Transform(translation: hinge).matrix
            let fromHinge = Transform(translation: -hinge).matrix

            // Apply the swing in turntable space, then express the result
            // in the handle's parent space, which carries the import scale.
            let flushInTurntable = handle.transformMatrix(relativeTo: turntable)
            let poppedInTurntable = toHinge * swing * fromHinge * flushInTurntable
            let parentInTurntable = parent.transformMatrix(relativeTo: turntable)
            let popped = Transform(matrix: parentInTurntable.inverse * poppedInTurntable)
            handles.append(DoorHandle(entity: handle, flush: handle.transform, popped: popped))

            // The handle is a thin skin, so give it a body-coloured block
            // behind it. It swings with the handle and fills the wedge-shaped
            // gap at the free end; while flush it sits hidden inside the door.
            let size = bounds.extents
            let block = ModelEntity(
                mesh: .generateBox(
                    size: [Self.handlePop, size.y * 0.8, size.z * 0.92],
                    cornerRadius: min(size.y, Self.handlePop) * 0.35
                ),
                materials: mesh.components[ModelComponent.self]?.materials ?? []
            )
            handle.addChild(block)
            block.setScale(.one, relativeTo: turntable)
            block.setPosition(bounds.center - outward * 0.5, relativeTo: turntable)
        }
        if handles.count != 4 {
            log.error("Expected 4 door handles, found \(self.handles.count)")
        }
    }

    private func setHandles(popped: Bool, animated: Bool) {
        for handle in handles {
            let target = popped ? handle.popped : handle.flush
            handle.entity.stopAllAnimations()
            if animated {
                // Pop out quickly with the unlock flash; tuck in gently.
                handle.entity.move(
                    to: target,
                    relativeTo: handle.entity.parent,
                    duration: popped ? 0.35 : 0.5,
                    timingFunction: popped ? .easeOut : .easeInOut
                )
            } else {
                handle.entity.transform = target
            }
        }
    }

    // MARK: Lamps

    private func flashLamps(times: Int) {
        guard let lamps else { return }
        lampTask?.cancel()
        lampTask = Task { @MainActor [lampMaterials] in
            for _ in 0 ..< times {
                Self.setGlow(on: lamps, base: lampMaterials, intensity: 2.5)
                try? await Task.sleep(for: .milliseconds(220))
                Self.setGlow(on: lamps, base: lampMaterials, intensity: nil)
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled { break }
            }
            Self.setGlow(on: lamps, base: lampMaterials, intensity: nil)
        }
    }

    /// Lights the lamp lenses with their own texture so headlamps glow
    /// white and tail-lamps red. `nil` restores the original materials.
    private static func setGlow(on entity: Entity, base: [any RealityKit.Material], intensity: Float?) {
        guard var model = entity.components[ModelComponent.self] else { return }
        model.materials = base.map { material in
            guard let intensity, var pbr = material as? PhysicallyBasedMaterial else { return material }
            pbr.emissiveColor = .init(color: .white, texture: pbr.baseColor.texture)
            pbr.emissiveIntensity = intensity
            return pbr
        }
        entity.components.set(model)
    }

    // MARK: Cabin

    private func setCabinGlow(on: Bool, warm: Bool) {
        // A faint wash behind the glass, not a solid colour fill.
        let tint: UIColor = warm
            ? UIColor(red: 1.0, green: 0.62, blue: 0.42, alpha: 1)
            : UIColor(red: 0.55, green: 0.75, blue: 1.0, alpha: 1)
        for (entity, base) in glass {
            guard var model = entity.components[ModelComponent.self] else { continue }
            model.materials = base.map { material in
                guard on, var pbr = material as? PhysicallyBasedMaterial else { return material }
                pbr.emissiveColor = .init(color: tint)
                pbr.emissiveIntensity = 0.12
                return pbr
            }
            entity.components.set(model)
        }
    }

    // MARK: Charge port

    /// The Ioniq 5's port is on the right rear quarter, above the wheel.
    /// In the model the car's right side is +X and its rear is -Z.
    private func addChargePort(to parent: Entity, size: SIMD3<Float>) {
        let port = Entity()
        port.position = [size.x * 0.5 * 0.9, size.y * 0.62, -size.z * 0.5 + size.z * 0.17]

        let dot = ModelEntity(
            mesh: .generateSphere(radius: 0.045),
            materials: [UnlitMaterial(color: UIColor(red: 0.25, green: 0.95, blue: 0.55, alpha: 1))]
        )
        port.addChild(dot)

        var light = PointLightComponent(color: UIColor(red: 0.25, green: 0.95, blue: 0.55, alpha: 1))
        light.intensity = 1800
        light.attenuationRadius = 0.7
        let glow = Entity()
        glow.components.set(light)
        glow.position = [0.12, 0, 0]
        port.addChild(glow)

        port.isEnabled = false
        parent.addChild(port)
        chargePort = port
    }

    private func setChargePort(pluggedIn: Bool, charging: Bool, reduceMotion: Bool) {
        guard let chargePort, let dot = chargePort.children.first else { return }
        chargePort.isEnabled = pluggedIn || charging
        dot.stopAllAnimations()
        dot.scale = .one
        guard charging, !reduceMotion else { return }

        let pulse = FromToByAnimation(
            from: Transform(scale: .one * 0.7),
            to: Transform(scale: .one * 1.35),
            duration: 0.9,
            timing: .easeInOut,
            bindTarget: .transform,
            repeatMode: .autoReverse
        )
        if let resource = try? AnimationResource.generate(with: pulse) {
            dot.playAnimation(resource)
        }
    }

    // MARK: Lighting and ground

    /// A dark studio with soft boxes overhead and to the sides, so the
    /// black paint has something to reflect.
    private func addLighting(to root: Entity, receivers: [Entity]) async {
        if let image = Self.studioEnvironmentImage(),
           let environment = try? await EnvironmentResource(equirectangular: image) {
            root.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 1.4))
            for receiver in receivers {
                receiver.components.set(ImageBasedLightReceiverComponent(imageBasedLight: root))
            }
        }

        let key = DirectionalLight()
        key.light.intensity = 3000
        key.look(at: .zero, from: [2.5, 4, 3], relativeTo: nil)
        root.addChild(key)

        // Neutral, so the glass and lamp lenses don't pick up a colour.
        let rim = DirectionalLight()
        rim.light.intensity = 1500
        rim.light.color = UIColor(red: 0.92, green: 0.95, blue: 1, alpha: 1)
        rim.look(at: .zero, from: [-3, 1.5, -3.5], relativeTo: nil)
        root.addChild(rim)
    }

    private func addContactShadow(to parent: Entity, size: SIMD3<Float>) async {
        guard let image = Self.radialShadowImage(),
              let texture = try? await TextureResource(image: image, options: .init(semantic: .color))
        else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 0.85))
        let plane = ModelEntity(
            mesh: .generatePlane(width: size.x * 1.35, depth: size.z * 1.2),
            materials: [material]
        )
        plane.position.y = 0.005
        parent.addChild(plane)
    }

    private static func studioEnvironmentImage() -> CGImage? {
        let width = 512, height = 256
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()
        )
        let image = renderer.image { context in
            let cg = context.cgContext
            let colors = [UIColor(white: 0.16, alpha: 1).cgColor, UIColor(white: 0.03, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            }
            // Long overhead strip, then two side boxes.
            UIColor(white: 1, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 14, width: width, height: 18))
            UIColor(white: 0.85, alpha: 1).setFill()
            cg.fill(CGRect(x: 40, y: 70, width: 70, height: 60))
            cg.fill(CGRect(x: 300, y: 70, width: 70, height: 60))
            UIColor(white: 0.35, alpha: 1).setFill()
            cg.fill(CGRect(x: 170, y: 90, width: 60, height: 30))
        }
        return image.cgImage
    }

    private static func radialShadowImage() -> CGImage? {
        let side = 256
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: side, height: side),
            format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; return f }()
        )
        let image = renderer.image { context in
            let colors = [UIColor(white: 0, alpha: 0.9).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.35, 1]) else { return }
            let center = CGPoint(x: side / 2, y: side / 2)
            context.cgContext.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0,
                endCenter: center, endRadius: CGFloat(side) / 2, options: []
            )
        }
        return image.cgImage
    }
}

// MARK: - Asset cache

/// Loads the USDZ once per launch; each view gets its own clone.
@MainActor
private enum NCarModelCache {
    private static var template: Entity?

    static func load() async throws -> Entity {
        if let template { return template.clone(recursive: true) }
        let entity = try await Entity(named: "IoniqN", in: .main)
        template = entity
        return entity.clone(recursive: true)
    }
}

/// Debug builds launched with `-NCarModelHarness` cover the app with
/// the harness below; otherwise this does nothing.
struct NCarModelHarnessOverlay: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        content.overlay {
            if ProcessInfo.processInfo.arguments.contains("-NCarModelHarness") {
                NCarModelHarness()
            }
        }
        #else
        content
        #endif
    }
}

#if DEBUG
/// Launch with `-NCarModelHarness` to see the model without an account.
struct NCarModelHarness: View {
    var body: some View {
        VStack(spacing: 24) {
            NCarModelStage(state: NCarModelState(pluggedIn: true, charging: true, climateOn: true), name: "Harness")
                .frame(height: 220)
            NCarModelStage(state: NCarModelState(locked: false, openings: ["Trunk"]), name: "Harness 2")
                .frame(height: 220)
            // Unlocked, seen along its side, to check the door handles.
            NCarModelStage(state: NCarModelState(locked: false), name: "Harness 3", initialYaw: 1.25)
                .frame(height: 220)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NTheme.ground.ignoresSafeArea())
    }
}
#endif
