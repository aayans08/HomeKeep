import SwiftUI
import SwiftData
import ARKit
import SceneKit
import CoreImage

/// Guided 360° capture: dots float around you in AR; aim the centre ring at a dot and hold still,
/// and the photo is taken automatically. When enough are in, the photos are stitched into the
/// room's 360° view.
struct PanoramaCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let room: Room

    @StateObject private var capture = PanoramaCaptureController()
    @State private var started = false
    @State private var stitchProgress: Double? = nil
    @State private var errorMessage: String? = nil
    @State private var confirmCancel = false

    var body: some View {
        Group {
            if !ARWorldTrackingConfiguration.isSupported {
                unsupported
            } else {
                ZStack {
                    ARCaptureContainer(controller: capture).ignoresSafeArea()
                    if !started {
                        intro
                    } else if let stitchProgress {
                        stitching(stitchProgress)
                    } else {
                        overlay
                    }
                }
            }
        }
        .statusBarHidden()
        .onChange(of: capture.allCaptured) { _, done in if done { finish() } }
        .alert("Couldn't Build the 360° View", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { capture.discard(); dismiss() }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Capture Stopped", isPresented: Binding(get: { capture.failure != nil && stitchProgress == nil },
                                                        set: { if !$0 { capture.clearFailure() } })) {
            if capture.canFinishEarly { Button("Build From Photos Taken") { finish() } }
            Button("Discard Photos", role: .cancel) { capture.discard(); dismiss() }
        } message: {
            Text(capture.failure ?? "")
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .confirmationDialog("Stop capturing?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard Photos", role: .destructive) { capture.discard(); dismiss() }
        } message: {
            Text("The photos you've taken so far won't be saved.")
        }
    }

    // MARK: - Screens

    private var unsupported: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Needs Your iPhone's Camera", systemImage: "camera.badge.ellipsis")
            } description: {
                Text("360° capture uses the camera and motion tracking, so it only works on an iPhone, not in the Simulator.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                Text("Capture \(room.name) in 360°").font(.title2.bold())
                tip("figure.stand", "Stand in the middle of the room.")
                tip("iphone", "Hold your phone upright at chest height, close to your body.")
                tip("arrow.triangle.2.circlepath", "Turn on the spot to aim the ring at each dot. Hold still and the photo takes itself.")
                tip("light.max", "Turn the lights on and open the curtains.")
                Text("About 30 photos · 1–2 minutes").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                started = true
                capture.begin()
            } label: {
                Text("Start").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button("Cancel") { capture.discard(); dismiss() }
                .foregroundStyle(.white)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 20)
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).frame(width: 26).foregroundStyle(.tint)
            Text(text)
        }
    }

    private var overlay: some View {
        ZStack {
            // Centre ring: fills while you hold still on a dot.
            Circle()
                .strokeBorder(.white.opacity(0.9), lineWidth: 3)
                .frame(width: 64, height: 64)
                .overlay {
                    Circle()
                        .trim(from: 0, to: capture.holdProgress)
                        .stroke(Color.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 58, height: 58)
                }
                .shadow(color: .black.opacity(0.4), radius: 3)
                .allowsHitTesting(false)

            if let angle = capture.arrowAngle {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .rotationEffect(.radians(angle))
                    .offset(x: 120 * sin(angle), y: -120 * cos(angle))
                    .shadow(color: .black.opacity(0.4), radius: 4)
                    .allowsHitTesting(false)
            }

            VStack {
                HStack {
                    Button { confirmCancel = capture.capturedCount > 0; if !confirmCancel { capture.discard(); dismiss() } } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Cancel capture")
                    Spacer()
                    Text("\(capture.capturedCount) of \(capture.totalCount)")
                        .font(.headline.monospacedDigit())
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    Button("Finish") { finish() }
                        .font(.headline)
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(.ultraThinMaterial, in: Capsule())
                        .disabled(!capture.canFinishEarly)
                        .opacity(capture.canFinishEarly ? 1 : 0.4)
                }
                Spacer()
                Text(capture.hint.text)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .animation(.easeInOut(duration: 0.2), value: capture.hint)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }

    private func stitching(_ progress: Double) -> some View {
        VStack(spacing: 16) {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .controlSize(.large)
                .tint(.white)
            Text("Building your 360° view…").font(.headline)
            Text("\(Int(progress * 100))%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(28)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Finish

    private func finish() {
        guard stitchProgress == nil, let folder = capture.stop() else { return }
        stitchProgress = 0
        Task { @MainActor in
            do {
                try await PanoramaLibrary.build(from: folder, for: room, in: context) { stitchProgress = $0 }
                dismiss()
            } catch {
                try? FileManager.default.removeItem(at: folder)  // no-op if it was already kept
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - AR view

private struct ARCaptureContainer: UIViewRepresentable {
    let controller: PanoramaCaptureController

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.automaticallyUpdatesLighting = false
        view.scene = SCNScene()
        controller.attach(view)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}

    static func dismantleUIView(_ view: ARSCNView, coordinator: ()) {
        view.session.pause()
    }
}

// MARK: - Capture logic

@MainActor
final class PanoramaCaptureController: NSObject, ObservableObject, ARSessionDelegate {
    enum Hint: Equatable {
        case gettingReady, aim, holdStill, moveSlowly, stayInPlace, relocalizing, cameraDenied

        var text: String {
            switch self {
            case .gettingReady: return "Move your phone slowly to get started"
            case .aim: return "Aim the ring at the white dot"
            case .holdStill: return "Hold still…"
            case .moveSlowly: return "Move a bit more slowly"
            case .stayInPlace: return "Stay in one spot and turn in place"
            case .relocalizing: return "Point your phone where it was before to carry on"
            case .cameraDenied: return "Allow camera access in Settings to capture"
            }
        }
    }

    @Published private(set) var capturedCount = 0
    @Published private(set) var totalCount = 30
    @Published private(set) var holdProgress: Double = 0
    @Published private(set) var arrowAngle: Double? = nil
    @Published private(set) var hint: Hint = .gettingReady
    @Published private(set) var allCaptured = false
    @Published private(set) var canFinishEarly = false
    /// Set when ARKit stops with an error the user needs to hear about.
    @Published private(set) var failure: String? = nil

    private weak var view: ARSCNView?
    private var running = false
    private var targets: [CaptureTarget] = []
    private var nodes: [Int: SCNNode] = [:]
    private var captured: Set<Int> = []
    private var shots: [CaptureShot] = []
    private var points: [SIMD3<Float>] = []
    /// Where your body was for each shot (the phone circles it as you turn).
    private var bodyPositions: [SIMD3<Double>] = []
    private var recent: [(time: TimeInterval, forward: SIMD3<Double>)] = []
    private var steadySince: TimeInterval? = nil
    private var lastShotTime: TimeInterval = 0
    private var folder: URL?
    private var exposureLocked = false
    private let writer = DispatchQueue(label: "homekeep.capture.writer", qos: .userInitiated)
    private let imageContext = CIContext()

    /// How close (degrees) the camera must point to a dot, and how long to hold still (seconds).
    private let alignTolerance = 4.0
    private let holdDuration = 0.35
    /// How far your body may wander from where the first shots were taken.
    private let driftLimit = 0.45
    /// Typical distance from your body to the phone, used to estimate where you're standing.
    private let armLength = 0.3

    func attach(_ view: ARSCNView) {
        self.view = view
        view.session.delegate = self
    }

    func begin() {
        guard let view, !running else { return }
        do { folder = try CaptureStore.makeScratchFolder() } catch { hint = .cameraDenied; return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        running = true
        // Capture takes a minute or two without touching the screen; don't let it lock.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Stops capturing and returns the folder of shots (with its manifest), or nil if none.
    func stop() -> URL? {
        guard running || !shots.isEmpty else { return nil }
        running = false
        view?.session.pause()
        unlockExposure()
        UIApplication.shared.isIdleTimerDisabled = false
        guard let folder, !shots.isEmpty else { return nil }
        writer.sync {}  // let pending photo writes finish
        let manifest = CaptureManifest(shots: shots, points: points)
        do { try manifest.save(to: folder) } catch { return nil }
        self.folder = nil
        return folder
    }

    func discard() {
        running = false
        view?.session.pause()
        unlockExposure()
        UIApplication.shared.isIdleTimerDisabled = false
        if let folder { writer.async { try? FileManager.default.removeItem(at: folder) } }
        folder = nil
    }

    // MARK: ARSessionDelegate

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        MainActor.assumeIsolated { self.update(frame) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            if (error as? ARError)?.code == .cameraUnauthorized {
                self.hint = .cameraDenied
            } else {
                self.running = false
                self.failure = error.localizedDescription
            }
        }
    }

    /// After an interruption (a call, switching apps), find the old world again instead of starting
    /// a new one: shots from two different worlds can't be stitched. No photos are taken until
    /// tracking is back to normal.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    func clearFailure() { failure = nil }

    private func update(_ frame: ARFrame) {
        guard running else { return }
        let camera = frame.camera
        guard case .normal = camera.trackingState else {
            if case .limited(.relocalizing) = camera.trackingState {
                set(\.hint, .relocalizing)
            } else {
                set(\.hint, targets.isEmpty ? .gettingReady : .moveSlowly)
            }
            set(\.holdProgress, 0)
            steadySince = nil
            return
        }

        let transform = camera.transform
        let position = SIMD3<Double>(Double(transform.columns.3.x), Double(transform.columns.3.y), Double(transform.columns.3.z))
        let forward = -SIMD3<Double>(Double(transform.columns.2.x), Double(transform.columns.2.y), Double(transform.columns.2.z))

        if targets.isEmpty { setUpTargets(facing: forward) }
        moveDots(around: position)

        // Steadiness: how far the camera has turned over the last few frames.
        recent.append((frame.timestamp, forward))
        recent.removeAll { frame.timestamp - $0.time > 0.25 }
        let wobble = recent.map { PanoramaMath.angle(between: $0.forward, forward) }.max() ?? 0

        // Walking around would wreck the stitch; turning in place is fine. The phone moves on a
        // circle around you as you turn, so compare body positions, not phone positions.
        let body = bodyPosition(phone: position, forward: forward)
        if !bodyPositions.isEmpty {
            let centre = bodyPositions.reduce(.zero, +) / Double(bodyPositions.count)
            if simd_length(body - centre) > driftLimit {
                set(\.hint, .stayInPlace)
                set(\.holdProgress, 0)
                steadySince = nil
                return
            }
        }

        let remaining = targets.filter { !captured.contains($0.id) }
        guard let next = nextTarget(remaining, forward: forward) else { return }
        updateArrow(toward: next, from: position)

        // Any uncaptured dot under the ring counts, not only the suggested one.
        let aligned = remaining.min { PanoramaMath.angle(between: $0.direction, forward) < PanoramaMath.angle(between: $1.direction, forward) }
            .flatMap { PanoramaMath.angle(between: $0.direction, forward) < alignTolerance ? $0 : nil }
        highlight(next: next.id, aligned: aligned?.id)

        guard let target = aligned, frame.timestamp - lastShotTime > 0.4 else {
            steadySince = nil
            set(\.holdProgress, 0)
            set(\.hint, .aim)
            return
        }
        guard wobble < 1.2 else {
            steadySince = nil
            set(\.holdProgress, 0)
            set(\.hint, .moveSlowly)
            return
        }
        if steadySince == nil { steadySince = frame.timestamp }
        let held = frame.timestamp - (steadySince ?? frame.timestamp)
        set(\.holdProgress, min(1, (held / holdDuration * 20).rounded() / 20))
        set(\.hint, .holdStill)
        if held >= holdDuration {
            take(frame, for: target, body: body)
            steadySince = nil
            lastShotTime = frame.timestamp
            set(\.holdProgress, 0)
        }
    }

    // MARK: Targets and dots

    private func setUpTargets(facing forward: SIMD3<Double>) {
        let yaw = PanoramaMath.angles(of: forward).yaw
        targets = CapturePattern.targets(startYaw: yaw)
        totalCount = targets.count
        guard let root = view?.scene.rootNode else { return }
        for target in targets {
            let sphere = SCNSphere(radius: 0.05)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = UIColor.white.withAlphaComponent(0.45)
            material.readsFromDepthBuffer = false
            sphere.firstMaterial = material
            let node = SCNNode(geometry: sphere)
            node.renderingOrder = 10
            root.addChildNode(node)
            nodes[target.id] = node
        }
    }

    /// Dots sit 2 m out from where the phone is now, so they stay put as the phone circles you.
    private func moveDots(around position: SIMD3<Double>) {
        for target in targets {
            let p = position + 2 * target.direction
            nodes[target.id]?.simdPosition = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
        }
    }

    private func highlight(next: Int, aligned: Int?) {
        for (id, node) in nodes where !captured.contains(id) {
            let isNext = id == next || id == aligned
            node.geometry?.firstMaterial?.diffuse.contents = UIColor.white.withAlphaComponent(isNext ? 1 : 0.45)
            node.simdScale = SIMD3<Float>(repeating: isNext ? 1.3 : 1)
        }
    }

    /// The suggested next dot: the closest one in the earliest ring that still has dots left.
    private func nextTarget(_ remaining: [CaptureTarget], forward: SIMD3<Double>) -> CaptureTarget? {
        guard let ring = remaining.first?.ring else { return nil }
        return remaining.filter { $0.ring == ring }
            .min { PanoramaMath.angle(between: $0.direction, forward) < PanoramaMath.angle(between: $1.direction, forward) }
    }

    /// Points an on-screen arrow at the next dot when it's off screen.
    private func updateArrow(toward target: CaptureTarget, from position: SIMD3<Double>) {
        guard let view, view.bounds.width > 0 else { return }
        let p = position + 2 * target.direction
        let projected = view.projectPoint(SCNVector3(Float(p.x), Float(p.y), Float(p.z)))
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        var dx = Double(CGFloat(projected.x) - centre.x), dy = Double(CGFloat(projected.y) - centre.y)
        let behind = projected.z > 1
        if behind { dx = -dx; dy = -dy }
        let onScreen = !behind && view.bounds.insetBy(dx: 40, dy: 80).contains(CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y)))
        // Rounded to ~2° so the screen redraws when the arrow visibly moves, not every frame.
        let step = 2 * Double.pi / 180
        set(\.arrowAngle, onScreen ? nil : (atan2(dx, -dy) / step).rounded() * step)
    }

    // MARK: Taking a photo

    /// The phone's position pulled back toward you along the direction it faces (level only).
    private func bodyPosition(phone: SIMD3<Double>, forward: SIMD3<Double>) -> SIMD3<Double> {
        let level = SIMD3(forward.x, 0, forward.z)
        let length = simd_length(level)
        return length > 0.2 ? phone - armLength * level / length : phone
    }

    private func take(_ frame: ARFrame, for target: CaptureTarget, body: SIMD3<Double>) {
        guard let folder else { return }
        let camera = frame.camera
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
        guard let cgImage = imageContext.createCGImage(image, from: image.extent, format: .RGBA8,
                                                       colorSpace: PanoramaStitcher.colorSpace) else { return }
        let file = String(format: "shot-%02d.jpg", target.id)
        shots.append(CaptureShot(file: file, targetID: target.id, transform: camera.transform, intrinsics: camera.intrinsics,
                                 width: Int(camera.imageResolution.width), height: Int(camera.imageResolution.height)))
        bodyPositions.append(body)
        collectPoints(from: frame)
        writer.async {
            if let data = PanoramaStitcher.jpegData(cgImage, quality: 0.9) {
                try? data.write(to: folder.appendingPathComponent(file), options: .atomic)
            }
        }

        #if DEBUG
        if shots.count == 1 { checkProjection(camera) }
        #endif

        captured.insert(target.id)
        if let node = nodes[target.id] {
            node.geometry?.firstMaterial?.diffuse.contents = UIColor.systemGreen
            node.simdScale = SIMD3<Float>(repeating: 0.7)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if !exposureLocked { lockExposure() }

        capturedCount = captured.count
        let horizon = targets.filter { $0.ring == .horizon }.map(\.id)
        canFinishEarly = horizon.allSatisfy(captured.contains)
        if captured.count == targets.count { allCaptured = true }
    }

    /// Surface points for the stitcher's distance estimate: ARKit's tracked feature points, plus
    /// a grid of LiDAR depth readings on phones that have it.
    private func collectPoints(from frame: ARFrame) {
        if let cloud = frame.rawFeaturePoints {
            let stride = max(1, cloud.points.count / 300)
            for i in Swift.stride(from: 0, to: cloud.points.count, by: stride) { points.append(cloud.points[i]) }
        }
        guard let depth = frame.sceneDepth else { return }
        let map = depth.depthMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        if let confidence = depth.confidenceMap { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence = depth.confidenceMap { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        let confBase = depth.confidenceMap.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confRowBytes = depth.confidenceMap.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let camera = frame.camera
        let k = camera.intrinsics
        let fx = Double(k[0][0]), fy = Double(k[1][1]), cx = Double(k[2][0]), cy = Double(k[2][1])
        let sx = Double(camera.imageResolution.width) / Double(w), sy = Double(camera.imageResolution.height) / Double(h)
        let transform = camera.transform
        for j in Swift.stride(from: h / 24, to: h, by: max(1, h / 12)) {
            for i in Swift.stride(from: w / 32, to: w, by: max(1, w / 16)) {
                if let confBase {
                    let level = confBase.advanced(by: j * confRowBytes + i).assumingMemoryBound(to: UInt8.self).pointee
                    guard level >= UInt8(ARConfidenceLevel.medium.rawValue) else { continue }
                }
                let z = Double(base.advanced(by: j * rowBytes + i * 4).assumingMemoryBound(to: Float32.self).pointee)
                guard z > 0.2, z < 10 else { continue }
                let u = (Double(i) + 0.5) * sx - 0.5, v = (Double(j) + 0.5) * sy - 0.5
                let local = SIMD4<Float>(Float((u - cx) / fx * z), Float(-(v - cy) / fy * z), Float(-z), 1)
                let world = transform * local
                points.append(SIMD3(world.x, world.y, world.z))
            }
        }
    }

    #if DEBUG
    /// Checks the stitcher's projection formula against ARKit's own on a real device.
    private func checkProjection(_ camera: ARCamera) {
        let t = camera.transform
        let forward = -SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        let up = SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)
        let right = SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)
        let origin = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let ahead: SIMD3<Float> = 2 * forward
        let offset: SIMD3<Float> = 0.3 * up + 0.4 * right
        let point: SIMD3<Float> = origin + ahead + offset
        let arkit = camera.projectPoint(point, orientation: .landscapeRight, viewportSize: camera.imageResolution)
        let local = simd_inverse(t) * SIMD4(point, 1)
        let k = camera.intrinsics
        let u = k[0][0] * local.x / -local.z + k[2][0]
        let v = k[2][1] - k[1][1] * local.y / -local.z
        let error = hypot(Double(arkit.x) - Double(u), Double(arkit.y) - Double(v))
        print("HomeKeep capture projection check: ours (\(u), \(v)) ARKit (\(arkit.x), \(arkit.y)) error \(error) px" +
              (error > 2 ? "  ⚠️ MISMATCH — stitcher conventions need fixing" : "  ✓"))
    }
    #endif

    // MARK: Exposure

    private func lockExposure() {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
            device.unlockForConfiguration()
            exposureLocked = true
        } catch {}
    }

    private func unlockExposure() {
        guard exposureLocked, let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
        } catch {}
        exposureLocked = false
    }

    /// Publishes only real changes, so SwiftUI doesn't redraw 60 times a second for nothing.
    private func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<PanoramaCaptureController, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}
