import SwiftUI
import SceneKit
import simd

/// Where the viewer is looking. Also projects any direction in the panorama to a point on
/// screen, so SwiftUI pins can float over the right object.
///
/// Directions use the same convention as the equirectangular image: yaw 0–360° runs left to
/// right across the image, pitch +90° is the top row (ceiling) and −90° the bottom (floor).
final class PanoramaCamera: ObservableObject {
    @Published var yaw: Double = 0
    @Published var pitch: Double = 0
    /// Vertical field of view, in degrees.
    @Published var fov: Double = 78

    func look(yaw: Double, pitch: Double) {
        self.yaw = yaw
        self.pitch = min(85, max(-85, pitch))
    }

    static func direction(yaw: Double, pitch: Double) -> SIMD3<Double> {
        let y = yaw * .pi / 180, p = pitch * .pi / 180
        return SIMD3(cos(p) * cos(y), sin(p), cos(p) * sin(y))
    }

    /// Screen position of a direction, or nil when it is behind the viewer or off screen.
    func project(yaw targetYaw: Double, pitch targetPitch: Double, in size: CGSize, margin: Double = 30) -> CGPoint? {
        let w = Double(size.width), h = Double(size.height)
        guard w > 0, h > 0 else { return nil }
        let forward = Self.direction(yaw: yaw, pitch: pitch)
        let right = simd_normalize(simd_cross(forward, SIMD3<Double>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let d = Self.direction(yaw: targetYaw, pitch: targetPitch)
        let z = simd_dot(d, forward)
        guard z > 0.2 else { return nil }
        let focal = (h / 2) / tan(fov * .pi / 360)
        let x = w / 2 + simd_dot(d, right) / z * focal
        let y = h / 2 - simd_dot(d, up) / z * focal
        guard x > -margin, x < w + margin, y > -margin, y < h + margin else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// The direction under a point on screen: the inverse of `project`.
    func direction(at point: CGPoint, in size: CGSize) -> (yaw: Double, pitch: Double) {
        let w = Double(size.width), h = Double(size.height)
        let forward = Self.direction(yaw: yaw, pitch: pitch)
        let right = simd_normalize(simd_cross(forward, SIMD3<Double>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let focal = (h / 2) / tan(fov * .pi / 360)
        let d = simd_normalize(forward * focal + right * (Double(point.x) - w / 2) + up * (h / 2 - Double(point.y)))
        var yaw = atan2(d.z, d.x) * 180 / .pi
        if yaw < 0 { yaw += 360 }
        return (yaw, asin(max(-1, min(1, d.y))) * 180 / .pi)
    }
}

/// A SceneKit sphere textured with an equirectangular panorama, viewed from the inside.
struct PanoramaView: UIViewRepresentable {
    let image: UIImage?
    @ObservedObject var camera: PanoramaCamera
    /// Called with the tap location and the view's size (for placing pins).
    var onTap: ((CGPoint, CGSize) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(camera: camera) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60

        let scene = SCNScene()
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.diffuse.mipFilter = .linear
        material.diffuse.wrapS = .repeat
        material.diffuse.contents = UIColor.black

        let geometry = PanoramaSphere.make(radius: 10, slices: 96, stacks: 48)
        geometry.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))

        let cameraNode = SCNNode()
        let cam = SCNCamera()
        cam.zNear = 0.01
        cam.zFar = 100
        cam.projectionDirection = .vertical
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)

        view.scene = scene
        view.pointOfView = cameraNode

        let coordinator = context.coordinator
        coordinator.cameraNode = cameraNode
        coordinator.material = material
        view.addGestureRecognizer(UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePinch(_:))))
        view.addGestureRecognizer(UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:))))
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.camera = camera
        coordinator.onTap = onTap
        coordinator.setImage(image)
        coordinator.applyCamera()
    }

    final class Coordinator: NSObject {
        var camera: PanoramaCamera
        var onTap: ((CGPoint, CGSize) -> Void)?
        weak var cameraNode: SCNNode?
        weak var material: SCNMaterial?
        private var currentImage: UIImage?
        private var pinchStartFOV: Double = 78

        init(camera: PanoramaCamera) { self.camera = camera }

        func setImage(_ image: UIImage?) {
            guard image !== currentImage else { return }
            currentImage = image
            material?.diffuse.contents = image ?? UIColor.black
        }

        func applyCamera() {
            guard let node = cameraNode else { return }
            let d = PanoramaCamera.direction(yaw: camera.yaw, pitch: camera.pitch)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            node.look(at: SCNVector3(Float(d.x), Float(d.y), Float(d.z)),
                      up: SCNVector3(0, 1, 0),
                      localFront: SCNVector3(0, 0, -1))
            node.camera?.fieldOfView = CGFloat(camera.fov)
            SCNTransaction.commit()
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let t = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let degreesPerPoint = camera.fov / Double(max(view.bounds.height, 1))
            camera.look(yaw: camera.yaw - Double(t.x) * degreesPerPoint,
                        pitch: camera.pitch + Double(t.y) * degreesPerPoint)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            onTap?(gesture.location(in: view), view.bounds.size)
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .began { pinchStartFOV = camera.fov }
            let scale = max(Double(gesture.scale), 0.01)
            camera.fov = min(100, max(40, pinchStartFOV / scale))
        }
    }
}

/// A UV sphere whose texture coordinates match the equirectangular convention above.
enum PanoramaSphere {
    /// Flip this if a panorama ever shows upside down on device.
    static let flipTextureVertically = false

    static func make(radius: Float, slices: Int, stacks: Int) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity((slices + 1) * (stacks + 1))
        uvs.reserveCapacity((slices + 1) * (stacks + 1))

        for i in 0...stacks {
            let v = Float(i) / Float(stacks)
            let lat = (0.5 - v) * Float.pi
            for j in 0...slices {
                let u = Float(j) / Float(slices)
                let lon = u * 2 * Float.pi
                vertices.append(SCNVector3(radius * cos(lat) * cos(lon),
                                           radius * sin(lat),
                                           radius * cos(lat) * sin(lon)))
                uvs.append(CGPoint(x: CGFloat(u), y: CGFloat(flipTextureVertically ? 1 - v : v)))
            }
        }

        let row = UInt32(slices + 1)
        for i in 0..<UInt32(stacks) {
            for j in 0..<UInt32(slices) {
                let a = i * row + j
                let b = (i + 1) * row + j
                indices.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1])
            }
        }

        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(textureCoordinates: uvs)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        return geometry
    }
}
