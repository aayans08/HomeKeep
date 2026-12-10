// StitchCheck: renders synthetic iPhone capture shots from a known 360° image, stitches them back
// with PanoramaStitcher, and measures how close the result is to the original.
//
// Build and run from the repo root:
//   swiftc -O HomeKeep/Services/Capture/CapturePattern.swift HomeKeep/Services/Capture/PanoramaStitcher.swift \
//     HomeKeep/Services/Capture/RoomDepth.swift Tools/StitchCheck/main.swift -o /tmp/stitchcheck
//   /tmp/stitchcheck HomeKeep/DemoHome/demo_pano_kitchen.jpg <output folder>

import Foundation
import CoreGraphics
import simd

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: stitchcheck <equirect.jpg> <output folder>")
    exit(2)
}
let sourceURL = URL(fileURLWithPath: arguments[1])
let outFolder = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: outFolder, withIntermediateDirectories: true)

let source = try RGBAImage.load(sourceURL)
print("source \(source.width)×\(source.height)")

// MARK: - Sampling the source panorama

func sampleSource(_ d: SIMD3<Double>) -> SIMD3<Float> {
    let (yaw, pitch) = PanoramaMath.angles(of: d)
    let u = yaw / 360 * Double(source.width) - 0.5
    let v = (90 - pitch) / 180 * Double(source.height) - 0.5
    let x0 = Int(floor(u)), y0 = Int(floor(v))
    let fx = Float(u - floor(u)), fy = Float(v - floor(v))
    func px(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let xx = ((x % source.width) + source.width) % source.width
        let yy = max(0, min(source.height - 1, y))
        let o = (yy * source.width + xx) * 4
        return SIMD3(Float(source.pixels[o]), Float(source.pixels[o + 1]), Float(source.pixels[o + 2]))
    }
    let top = px(x0, y0) * (1 - fx) + px(x0 + 1, y0) * fx
    let bottom = px(x0, y0 + 1) * (1 - fx) + px(x0 + 1, y0 + 1) * fx
    return top * (1 - fy) + bottom * fy
}

// MARK: - Synthetic camera (iPhone main camera, ARKit's 1920×1440 landscape frames)

let frameW = 1920, frameH = 1440
let focal = 1540.0
let cx = Double(frameW) / 2 - 0.5, cy = Double(frameH) / 2 - 0.5
let K = simd_float3x3(SIMD3(Float(focal), 0, 0), SIMD3(0, Float(focal), 0), SIMD3(Float(cx), Float(cy), 1))

/// Camera-to-world rotation for a phone held upright (portrait) looking along `forward`.
/// ARKit's camera x axis runs along the phone's long side toward its bottom.
func portraitRotation(forward f: SIMD3<Double>, yaw: Double) -> simd_double3x3 {
    var down = SIMD3<Double>(0, -1, 0)
    if abs(simd_dot(down, f)) > 0.99 {
        // Looking straight up or down: the bottom of the phone points toward/away from you.
        down = PanoramaMath.direction(yaw: yaw + (f.y > 0 ? 180 : 0), pitch: 0)
    }
    let x = simd_normalize(down - simd_dot(down, f) * f)
    let z = -f
    let y = simd_cross(z, x)
    return simd_double3x3(x, y, z)
}

func rotation(axis: SIMD3<Double>, degrees: Double) -> simd_double3x3 {
    simd_double3x3(simd_quatd(angle: degrees * .pi / 180, axis: simd_normalize(axis)))
}

func transform(_ r: simd_double3x3, _ t: SIMD3<Double>) -> simd_float4x4 {
    func f4(_ v: SIMD3<Double>, _ w: Float) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), w) }
    return simd_float4x4(f4(r.columns.0, 0), f4(r.columns.1, 0), f4(r.columns.2, 0), f4(t, 1))
}

/// A synthetic room: where a ray from `origin` hits it, and the colour there.
enum Scene {
    case sphere(centre: SIMD3<Double>, radius: Double)
    /// An off-centre box room: floor, ceiling and four walls at different distances.
    case box(min: SIMD3<Double>, max: SIMD3<Double>)

    /// Distance along a ray to the room's surface.
    func distance(from origin: SIMD3<Double>, along dir: SIMD3<Double>) -> Double {
        switch self {
        case .sphere(let centre, let radius):
            let o = origin - centre
            let b = simd_dot(o, dir)
            return -b + (b * b - (simd_length_squared(o) - radius * radius)).squareRoot()
        case .box(let lo, let hi):
            var s = Double.infinity
            for axis in 0..<3 where abs(dir[axis]) > 1e-12 {
                s = min(s, ((dir[axis] > 0 ? hi[axis] : lo[axis]) - origin[axis]) / dir[axis])
            }
            return s
        }
    }

    func colour(from origin: SIMD3<Double>, along dir: SIMD3<Double>) -> SIMD3<Float> {
        switch self {
        case .sphere(let centre, let radius):
            let o = origin - centre
            let b = simd_dot(o, dir)
            let s = -b + (b * b - (simd_length_squared(o) - radius * radius)).squareRoot()
            return sampleSource(o + s * dir)
        case .box(let lo, let hi):
            var s = Double.infinity
            for axis in 0..<3 where abs(dir[axis]) > 1e-12 {
                let bound = dir[axis] > 0 ? hi[axis] : lo[axis]
                s = min(s, (bound - origin[axis]) / dir[axis])
            }
            return sampleSource(origin + s * dir - (lo + hi) / 2)
        }
    }
}

/// Renders what the camera sees in `scene`.
func render(rotation r: simd_double3x3, position t: SIMD3<Double>, scene: Scene) -> RGBAImage {
    var pixels = [UInt8](repeating: 255, count: frameW * frameH * 4)
    pixels.withUnsafeMutableBufferPointer { buffer in
        let base = buffer.baseAddress!
        DispatchQueue.concurrentPerform(iterations: frameH) { v in
            for u in 0..<frameW {
                let c = SIMD3((Double(u) - cx) / focal, -(Double(v) - cy) / focal, -1)
                let rgb = scene.colour(from: t, along: simd_normalize(r * c))
                let o = (v * frameW + u) * 4
                base[o] = UInt8(max(0, min(255, rgb.x.rounded())))
                base[o + 1] = UInt8(max(0, min(255, rgb.y.rounded())))
                base[o + 2] = UInt8(max(0, min(255, rgb.z.rounded())))
            }
        }
    }
    return RGBAImage(width: frameW, height: frameH, pixels: pixels)
}

// MARK: - Scenarios

struct Scenario {
    var name: String
    var sceneRadius = 2.5          // true distance to the "walls" (sphere rooms)
    var boxRoom = false            // use an off-centre box room instead of a sphere
    var armRadius = 0.35           // phone circles the body at this radius
    var rotationNoise = 0.0        // degrees of error in the recorded rotation
    var rings: Set<CaptureTarget.Ring> = [.horizon, .up, .down, .ceiling, .floor]
    var exposureJitter = false     // each photo up to ±20% brighter/darker
    var viaFiles = false           // write JPEGs + manifest and stitch the folder
    var options = PanoramaStitcher.Options()
    var featurePoints = 40         // simulated ARKit feature points per shot (0 = none)
}

func with(_ s: Scenario, _ change: (inout Scenario) -> Void) -> Scenario { var c = s; change(&c); return c }
let parallax = Scenario(name: "B-walls-1.5m-auto", sceneRadius: 1.5)
let box = Scenario(name: "F-box-room-auto", boxRoom: true)
let scenarios: [Scenario] = [
    Scenario(name: "A-exact-files", viaFiles: true),
    parallax,
    with(parallax) { $0.name = "B-walls-1.5m-photos-only"; $0.featurePoints = 0 },
    with(parallax) { $0.name = "B-walls-1.5m-fixed-2.5"; $0.options.proxyRadius = 2.5 },
    box,
    with(box) { $0.name = "F-box-room-photos-only"; $0.featurePoints = 0 },
    with(box) { $0.name = "F-box-room-fixed-2.5"; $0.options.proxyRadius = 2.5 },
    with(box) { $0.name = "F-box-room-rotation-only"; $0.options.proxyRadius = 1000 },
    Scenario(name: "C-rotation-noise-1deg", rotationNoise: 1.0),
    Scenario(name: "D-horizon-only", rings: [.horizon]),
    Scenario(name: "E-exposure-jitter", exposureJitter: true),
]

let startYaw = 270.0
var generator = SystemRandomNumberGenerator()
var failures = 0

let only = ProcessInfo.processInfo.environment["ONLY"]
for scenario in scenarios where only == nil || scenario.name.hasPrefix(only!) {
    let targets = CapturePattern.targets(startYaw: startYaw).filter { scenario.rings.contains($0.ring) }
    var shots: [CaptureShot] = []
    var frames: [Int: (simd_double3x3, SIMD3<Double>, Float)] = [:]
    for target in targets {
        let f = target.direction
        let r = portraitRotation(forward: f, yaw: target.yaw)
        let flat = PanoramaMath.direction(yaw: target.yaw, pitch: 0)
        let position = scenario.armRadius * (abs(target.pitch) > 80 ? 0.5 : 1) * flat
        var recorded = r
        if scenario.rotationNoise > 0 {
            let axis = simd_normalize(SIMD3(Double.random(in: -1...1, using: &generator),
                                            Double.random(in: -1...1, using: &generator),
                                            Double.random(in: -1...1, using: &generator)))
            recorded = rotation(axis: axis, degrees: scenario.rotationNoise) * r
        }
        // The first photo sets the panorama's exposure, so only later ones are jittered.
        let gain: Float = scenario.exposureJitter && !shots.isEmpty ? Float.random(in: 0.8...1.2, using: &generator) : 1
        frames[target.id] = (r, position, gain)
        shots.append(CaptureShot(file: String(format: "shot-%02d.jpg", target.id), targetID: target.id,
                                 transform: transform(recorded, position), intrinsics: K, width: frameW, height: frameH))
    }

    let captureCentre = frames.values.map(\.1).reduce(SIMD3<Double>.zero, +) / Double(frames.count)
    // Box room: 4.2 × 3.4 m, floor 1.4 m below the phone, ceiling 1.1 m above, capture off-centre.
    let scene: Scene = scenario.boxRoom
        ? .box(min: SIMD3(-1.6, -1.4, -2.1), max: SIMD3(2.6, 1.1, 1.3))
        : .sphere(centre: captureCentre, radius: scenario.sceneRadius)
    // Feature points: random pixels of each shot, cast into the room, with ±5% distance noise
    // (ARKit's sparse points are rough, especially while only turning).
    var points: [SIMD3<Float>] = []
    for (r, t, _) in frames.values {
        for _ in 0..<scenario.featurePoints {
            let c = SIMD3(Double.random(in: -0.4...0.4, using: &generator), Double.random(in: -0.3...0.3, using: &generator), -1)
            let dir = simd_normalize(r * c)
            let d = scene.distance(from: t, along: dir) * Double.random(in: 0.95...1.05, using: &generator)
            points.append(SIMD3<Float>(t + d * dir))
        }
    }

    func frame(for shot: CaptureShot) -> RGBAImage {
        let (r, t, gain) = frames[shot.targetID]!
        var image = render(rotation: r, position: t, scene: scene)
        if gain != 1 {
            for i in stride(from: 0, to: image.pixels.count, by: 4) {
                for k in 0..<3 { image.pixels[i + k] = UInt8(min(255, Float(image.pixels[i + k]) * gain)) }
            }
        }
        return image
    }

    let started = Date()
    let output: PanoramaStitcher.Output
    if scenario.viaFiles {
        let folder = outFolder.appendingPathComponent(scenario.name, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for shot in shots {
            let data = PanoramaStitcher.jpegData(frame(for: shot).cgImage()!, quality: 0.9)!
            try data.write(to: folder.appendingPathComponent(shot.file))
        }
        try CaptureManifest(shots: shots, points: points).save(to: folder)
        let manifest = try CaptureManifest.load(from: folder)
        let expectedYaw = startYaw
        if abs(manifest.startYaw - expectedYaw) > 0.5 {
            print("FAIL \(scenario.name): manifest startYaw \(manifest.startYaw) expected \(expectedYaw)")
            failures += 1
        }
        output = try PanoramaStitcher.stitch(folder: folder, options: scenario.options)
    } else {
        output = try PanoramaStitcher.stitch(shots: shots, points: points, options: scenario.options) { frame(for: $0) }
    }
    let seconds = Date().timeIntervalSince(started)

    // Compare with the source, resampled at the output's pixel centres.
    let result = try RGBAImage(output.image)
    var totalError: Double = 0, bandError: Double = 0, bandCount = 0
    for y in stride(from: 0, to: result.height, by: 2) {
        let pitch = 90 - (Double(y) + 0.5) / Double(result.height) * 180
        for x in stride(from: 0, to: result.width, by: 2) {
            let yaw = (Double(x) + 0.5) / Double(result.width) * 360
            let expected = scene.colour(from: captureCentre, along: PanoramaMath.direction(yaw: yaw, pitch: pitch))
            let o = (y * result.width + x) * 4
            let got = SIMD3(Float(result.pixels[o]), Float(result.pixels[o + 1]), Float(result.pixels[o + 2]))
            let e = Double(abs(got.x - expected.x) + abs(got.y - expected.y) + abs(got.z - expected.z)) / 3
            totalError += e
            if abs(pitch) < 30 { bandError += e; bandCount += 1 }
        }
    }
    let samples = Double((result.width / 2) * (result.height / 2))
    let mae = totalError / samples, bandMAE = bandError / Double(bandCount)
    try PanoramaStitcher.jpegData(output.image)!.write(to: outFolder.appendingPathComponent("\(scenario.name).jpg"))
    print(String(format: "%@  shots %2d  coverage %.3f  MAE %.2f  horizon-band MAE %.2f  depth %.2f–%.2f m  %.1fs",
                 scenario.name, shots.count, output.coverage, mae, bandMAE,
                 output.depthRange.lowerBound, output.depthRange.upperBound, seconds))

    // Thresholds: exact geometry should reproduce the source closely; the others just must not break.
    if scenario.name.hasPrefix("A"), !(mae < 4 && output.coverage > 0.999) {
        print("FAIL \(scenario.name): expected MAE < 4 and full coverage"); failures += 1
    }
    if scenario.name.hasPrefix("D"), !(output.coverage > 0.25 && output.coverage < 0.75) {
        print("FAIL \(scenario.name): horizon-only coverage out of range"); failures += 1
    }
    if scenario.name == "B-walls-1.5m-auto", !(mae < 4) {
        print("FAIL \(scenario.name): depth estimate should recover 1.5 m walls (MAE < 4)"); failures += 1
    }
    // Box rooms have sharp depth changes at corners that a smooth estimate can't follow exactly;
    // what matters is a large improvement over a single fixed distance (MAE ≈ 22).
    if scenario.name == "F-box-room-auto", !(mae < 12) {
        print("FAIL \(scenario.name): box room MAE should be < 12"); failures += 1
    }
    if scenario.name.hasPrefix("E"), !(bandMAE < 10) {
        print("FAIL \(scenario.name): exposure compensation left horizon-band MAE ≥ 10"); failures += 1
    }
}

print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
exit(failures == 0 ? 0 : 1)
