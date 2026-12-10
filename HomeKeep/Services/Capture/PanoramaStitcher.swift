import Foundation
import CoreGraphics
import ImageIO
import simd

// Pure Swift (Foundation, CoreGraphics, ImageIO, simd) so Tools/StitchCheck can compile it on a Mac.

/// An 8-bit RGBA photo in memory (alpha is ignored).
struct RGBAImage {
    var width: Int
    var height: Int
    var pixels: [UInt8]

    /// Decodes an image file without applying any orientation tag: capture photos are stored in
    /// the camera's native landscape orientation, which is what their intrinsics describe.
    static func load(_ url: URL) throws -> RGBAImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PanoramaStitcher.StitchError.unreadablePhoto(url.lastPathComponent)
        }
        return try RGBAImage(image)
    }

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let w = width, h = height
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: PanoramaStitcher.colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !drawn { throw PanoramaStitcher.StitchError.outOfMemory }
    }

    func cgImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: PanoramaStitcher.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Builds an equirectangular 360° image from capture shots using the camera poses ARKit recorded.
///
/// No feature matching: every output pixel is a direction, which is turned into a point on a
/// "proxy" sphere around the middle of the capture (roughly where the walls are), projected into
/// each photo with that photo's own position, rotation and intrinsics, sampled, and blended with
/// weights that fade to zero at each photo's edges. Using the full pose (not just the rotation)
/// cancels most of the parallax from turning around your body instead of around the phone.
enum PanoramaStitcher {
    struct Options {
        /// Output width in pixels; the height is half of it.
        var width = 4096
        /// Distance from the capture spot to the walls, in metres. nil = estimate it from the
        /// photos, direction by direction (see `RoomDepth`).
        var proxyRadius: Double? = nil
        /// Higher values narrow the blend between neighbouring photos: sharper, less ghosting.
        var featherPower: Float = 3
        /// Match each photo's brightness to what's already been blended (for phones where
        /// exposure can't be locked during capture).
        var compensateExposure = true
    }

    struct Output {
        var image: CGImage
        /// Fraction of the sphere covered by real photo data (the rest is filled in).
        var coverage: Double
        /// Nearest and farthest surface distances used, in metres.
        var depthRange: ClosedRange<Double>
    }

    enum StitchError: LocalizedError {
        case noShots
        case unreadablePhoto(String)
        case outOfMemory

        var errorDescription: String? {
            switch self {
            case .noShots: return "No photos were taken."
            case .unreadablePhoto(let name): return "Couldn't read the photo \(name)."
            case .outOfMemory: return "Not enough memory to build the 360° view."
            }
        }
    }

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Stitches a saved capture folder (see `CaptureManifest`).
    static func stitch(folder: URL, options: Options = Options(),
                       progress: ((Double) -> Void)? = nil) throws -> Output {
        let manifest = try CaptureManifest.load(from: folder)
        return try stitch(shots: manifest.shots, points: manifest.points, options: options, progress: progress) { shot in
            try RGBAImage.load(folder.appendingPathComponent(shot.file))
        }
    }

    /// Stitches shots whose photos come from `load`, one photo in memory at a time.
    static func stitch(shots: [CaptureShot], points: [SIMD3<Float>] = [], options: Options = Options(),
                       progress: ((Double) -> Void)? = nil,
                       load: (CaptureShot) throws -> RGBAImage) throws -> Output {
        guard !shots.isEmpty else { throw StitchError.noShots }
        let width = options.width, height = options.width / 2

        // Per-column and per-row trig, at pixel centres.
        var yawCos = [Double](repeating: 0, count: width), yawSin = yawCos
        for x in 0..<width {
            let yaw = (Double(x) + 0.5) / Double(width) * 2 * .pi
            yawCos[x] = cos(yaw)
            yawSin[x] = sin(yaw)
        }
        var pitchCos = [Double](repeating: 0, count: height), pitchSin = pitchCos
        for y in 0..<height {
            let pitch = (90 - (Double(y) + 0.5) / Double(height) * 180) * .pi / 180
            pitchCos[y] = cos(pitch)
            pitchSin[y] = sin(pitch)
        }

        let centre = shots.map(\.position).reduce(SIMD3<Double>.zero, +) / Double(shots.count)
        let depth: RoomDepth
        if let fixed = options.proxyRadius {
            depth = .uniform(fixed)
        } else {
            let small = try shots.map { try load($0).downscaled(by: 4).blurred(radius: 1) }
            depth = RoomDepth.estimate(shots: shots, photos: small, centre: centre, points: points)
        }
        progress?(0.1)
        let radii = RadiusMap(depth, width: width, height: height)

        var accumulator = [Float](repeating: 0, count: width * height * 4)

        for (index, shot) in shots.enumerated() {
            let photo = try load(shot)
            let geometry = ShotGeometry(shot: shot, photo: photo, centre: centre)
            let window = geometry.window(width: width, height: height)

            accumulator.withUnsafeMutableBufferPointer { acc in
                photo.pixels.withUnsafeBufferPointer { pixels in
                    let accBase = acc.baseAddress!
                    let pix = pixels.baseAddress!
                    let gain = options.compensateExposure
                        ? exposureGain(geometry, window, accBase, pix, width, radii, yawCos, yawSin, pitchCos, pitchSin)
                        : 1

                    DispatchQueue.concurrentPerform(iterations: window.rows.count) { i in
                        let y = window.rows.lowerBound + i
                        let rowBase = y * width
                        for c in 0..<window.columnCount {
                            let x = (window.firstColumn + c) % width
                            let d = SIMD3(pitchCos[y] * yawCos[x], pitchSin[y], pitchCos[y] * yawSin[x])
                            guard let (u, v) = geometry.project(d, radius: radii.radius(x, y)) else { continue }
                            var w = geometry.edgeWeight(u, v)
                            guard w > 0 else { continue }
                            w = pow(w, options.featherPower)
                            let rgb = geometry.sample(pix, u, v) * gain
                            let o = (rowBase + x) * 4
                            accBase[o] += rgb.x * w
                            accBase[o + 1] += rgb.y * w
                            accBase[o + 2] += rgb.z * w
                            accBase[o + 3] += w
                        }
                    }
                }
            }
            progress?(0.1 + 0.9 * Double(index + 1) / Double(shots.count))
        }

        var output = finish(accumulator, width: width, height: height)
        output.depthRange = depth.range
        return output
    }

    // MARK: - Geometry of one shot

    private struct ShotGeometry {
        let worldToCamera: simd_double3x3
        let position: SIMD3<Double>
        let centre: SIMD3<Double>
        let fx, fy, cx, cy: Double
        let photoWidth, photoHeight: Int
        let forward: SIMD3<Double>
        /// Half the photo's diagonal field of view, in degrees, plus a margin for parallax.
        let reach: Double

        init(shot: CaptureShot, photo: RGBAImage, centre: SIMD3<Double>) {
            worldToCamera = shot.rotation.transpose
            position = shot.position
            self.centre = centre
            // Intrinsics describe the recorded size; scale them if the photo was stored smaller.
            let sx = Double(photo.width) / Double(max(shot.width, 1))
            let sy = Double(photo.height) / Double(max(shot.height, 1))
            fx = shot.fx * sx
            fy = shot.fy * sy
            cx = (shot.cx + 0.5) * sx - 0.5
            cy = (shot.cy + 0.5) * sy - 0.5
            photoWidth = photo.width
            photoHeight = photo.height
            forward = shot.forward
            let halfDiagonal = (Double(photo.width * photo.width + photo.height * photo.height)).squareRoot() / 2
            reach = atan(halfDiagonal / min(fx, fy)) * 180 / .pi + 10
        }

        /// Pixel position in this photo of the surface point `radius` metres from the capture
        /// centre in direction `d`, if the photo sees it.
        @inline(__always)
        func project(_ d: SIMD3<Double>, radius: Double) -> (Double, Double)? {
            let point = centre + radius * d
            let c = worldToCamera * (point - position)
            guard c.z < -1e-4 else { return nil }
            let inv = -1 / c.z
            let u = fx * c.x * inv + cx
            let v = cy - fy * c.y * inv
            guard u >= 0, v >= 0, u <= Double(photoWidth - 1), v <= Double(photoHeight - 1) else { return nil }
            return (u, v)
        }

        /// 1 in the middle of the photo, falling to 0 at its edges.
        @inline(__always)
        func edgeWeight(_ u: Double, _ v: Double) -> Float {
            let halfW = Double(photoWidth - 1) / 2, halfH = Double(photoHeight - 1) / 2
            let wx = min(u, Double(photoWidth - 1) - u) / halfW
            let wy = min(v, Double(photoHeight - 1) - v) / halfH
            return Float(max(0, min(1, wx)) * max(0, min(1, wy)))
        }

        /// Bilinear sample, RGB in 0…255.
        @inline(__always)
        func sample(_ pixels: UnsafePointer<UInt8>, _ u: Double, _ v: Double) -> SIMD3<Float> {
            let x0 = min(Int(u), photoWidth - 2), y0 = min(Int(v), photoHeight - 2)
            let fx = Float(u - Double(x0)), fy = Float(v - Double(y0))
            func px(_ x: Int, _ y: Int) -> SIMD3<Float> {
                let o = (y * photoWidth + x) * 4
                return SIMD3(Float(pixels[o]), Float(pixels[o + 1]), Float(pixels[o + 2]))
            }
            let top = px(x0, y0) * (1 - fx) + px(x0 + 1, y0) * fx
            let bottom = px(x0, y0 + 1) * (1 - fx) + px(x0 + 1, y0 + 1) * fx
            return top * (1 - fy) + bottom * fy
        }

        /// The block of output rows and (wrapping) columns this photo can touch.
        func window(width: Int, height: Int) -> (rows: ClosedRange<Int>, firstColumn: Int, columnCount: Int) {
            let (yaw, pitch) = PanoramaMath.angles(of: forward)
            let top = min(90, pitch + reach), bottom = max(-90, pitch - reach)
            let firstRow = max(0, Int((90 - top) / 180 * Double(height)) - 1)
            let lastRow = min(height - 1, Int((90 - bottom) / 180 * Double(height)) + 1)
            if top >= 89 || bottom <= -89 {
                return (firstRow...lastRow, 0, width)
            }
            let steepest = max(abs(top), abs(bottom)) * .pi / 180
            let halfYaw = min(180, reach / max(cos(steepest), 0.01))
            if halfYaw >= 180 { return (firstRow...lastRow, 0, width) }
            var first = Int(((yaw - halfYaw) / 360 * Double(width)).rounded(.down)) - 1
            first = ((first % width) + width) % width
            let count = min(width, Int((2 * halfYaw / 360 * Double(width)).rounded(.up)) + 3)
            return (firstRow...lastRow, first, count)
        }
    }

    /// Surface distance for every output pixel, precomputed at quarter resolution (the depth
    /// estimate is smooth, so nearest lookup is plenty).
    private struct RadiusMap {
        let values: [Double]
        let mapWidth: Int

        init(_ depth: RoomDepth, width: Int, height: Int) {
            mapWidth = width / 4
            let mapHeight = height / 4
            var values = [Double](repeating: 0, count: mapWidth * mapHeight)
            for y in 0..<mapHeight {
                let pitch = 90 - (Double(y) + 0.5) / Double(mapHeight) * 180
                for x in 0..<mapWidth {
                    values[y * mapWidth + x] = depth.radius(yaw: (Double(x) + 0.5) / Double(mapWidth) * 360, pitch: pitch)
                }
            }
            self.values = values
        }

        @inline(__always)
        func radius(_ x: Int, _ y: Int) -> Double { values[(y >> 2) * mapWidth + (x >> 2)] }
    }

    // MARK: - Exposure

    /// Brightness ratio between what's already blended and this photo, over their overlap,
    /// sampled on a sparse grid. 1 when there's no meaningful overlap yet.
    private static func exposureGain(_ g: ShotGeometry,
                                     _ window: (rows: ClosedRange<Int>, firstColumn: Int, columnCount: Int),
                                     _ acc: UnsafeMutablePointer<Float>, _ pixels: UnsafePointer<UInt8>, _ width: Int,
                                     _ radii: RadiusMap, _ yawCos: [Double], _ yawSin: [Double],
                                     _ pitchCos: [Double], _ pitchSin: [Double]) -> Float {
        var blended: Double = 0, photo: Double = 0, count = 0
        for y in stride(from: window.rows.lowerBound, through: window.rows.upperBound, by: 4) {
            for c in stride(from: 0, to: window.columnCount, by: 4) {
                let x = (window.firstColumn + c) % width
                let o = (y * width + x) * 4
                let w = acc[o + 3]
                guard w > 0.05 else { continue }
                let d = SIMD3(pitchCos[y] * yawCos[x], pitchSin[y], pitchCos[y] * yawSin[x])
                guard let (u, v) = g.project(d, radius: radii.radius(x, y)), g.edgeWeight(u, v) > 0.05 else { continue }
                let rgb = g.sample(pixels, u, v)
                blended += Double((acc[o] + acc[o + 1] + acc[o + 2]) / w)
                photo += Double(rgb.x + rgb.y + rgb.z)
                count += 1
            }
        }
        guard count >= 200, photo > 1 else { return 1 }
        return Float(min(1.4, max(0.7, blended / photo)))
    }

    // MARK: - Finish

    /// Normalises the blend and fills anything no photo covered with a soft colour taken from
    /// the same height in the room, so missing areas never show as black.
    private static func finish(_ acc: [Float], width: Int, height: Int) -> Output {
        var rowAverage = [SIMD3<Float>?](repeating: nil, count: height)
        var covered = 0
        for y in 0..<height {
            var sum = SIMD3<Float>.zero
            var n = 0
            for x in 0..<width {
                let o = (y * width + x) * 4
                let w = acc[o + 3]
                if w > 1e-30 {
                    sum += SIMD3(acc[o], acc[o + 1], acc[o + 2]) / w
                    n += 1
                }
            }
            covered += n
            if n > width / 20 { rowAverage[y] = sum / Float(n) }
        }

        // Rows with no photo borrow from the nearest row that has one, then the fill colours are
        // smoothed vertically so they fade instead of banding.
        var previous = [Int?](repeating: nil, count: height), next = previous
        var seen: Int? = nil
        for y in 0..<height { if rowAverage[y] != nil { seen = y }; previous[y] = seen }
        seen = nil
        for y in stride(from: height - 1, through: 0, by: -1) { if rowAverage[y] != nil { seen = y }; next[y] = seen }
        var fill = [SIMD3<Float>](repeating: SIMD3(128, 128, 128), count: height)
        for y in 0..<height {
            let candidates = [previous[y], next[y]].compactMap { $0 }
            if let nearest = candidates.min(by: { abs($0 - y) < abs($1 - y) }), let avg = rowAverage[nearest] {
                fill[y] = avg
            }
        }
        let radius = max(1, height / 60)
        var smoothed = fill
        for y in 0..<height {
            var sum = SIMD3<Float>.zero
            let range = max(0, y - radius)...min(height - 1, y + radius)
            for k in range { sum += fill[k] }
            smoothed[y] = sum / Float(range.count)
        }

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBufferPointer { out in
            acc.withUnsafeBufferPointer { accBuf in
                let outBase = out.baseAddress!, accBase = accBuf.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    for x in 0..<width {
                        let o = (y * width + x) * 4
                        let w = accBase[o + 3]
                        let rgb = w > 1e-30 ? SIMD3(accBase[o], accBase[o + 1], accBase[o + 2]) / w : smoothed[y]
                        outBase[o] = UInt8(max(0, min(255, rgb.x.rounded())))
                        outBase[o + 1] = UInt8(max(0, min(255, rgb.y.rounded())))
                        outBase[o + 2] = UInt8(max(0, min(255, rgb.z.rounded())))
                    }
                }
            }
        }

        let image = RGBAImage(width: width, height: height, pixels: pixels).cgImage()!
        return Output(image: image, coverage: Double(covered) / Double(width * height), depthRange: 0...0)
    }

    // MARK: - Encoding

    static func jpegData(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
