import Foundation
import simd

// Pure Swift (Foundation + simd) so Tools/StitchCheck can compile it on a Mac.

/// A coarse, smooth guess at how far the room's surfaces are from the capture spot in every
/// direction, used by the stitcher to undo parallax.
///
/// People turn their body, not the phone, so neighbouring photos are taken from points about
/// 20 cm apart. Where two photos overlap, only the right distance makes them agree, so for each
/// patch of the sphere we try a range of distances and keep the one where overlapping photos
/// match best. Flat, featureless patches (plain walls) don't vote; they inherit from their
/// neighbours, which is fine because plain surfaces don't show misalignment anyway.
///
/// Everything works in inverse distance (1/metres), because that's what parallax is
/// proportional to: evenly spaced candidates and smoothing in that space treat near and far
/// errors fairly.
struct RoomDepth {
    static let yawCells = 16
    static let pitchCells = 6
    /// Inverse distances from 1/8 m to 1/0.5 m, evenly spaced.
    static let candidates: [Double] = (0..<48).map { (index: Int) -> Double in
        let step: Double = (2.0 - 0.125) / 47
        return 0.125 + Double(index) * step
    }

    /// 1 / distance in metres, per cell; rows run from the ceiling band down, columns by yaw.
    var inverse: [Double]

    static func uniform(_ radius: Double) -> RoomDepth {
        RoomDepth(inverse: [Double](repeating: 1 / radius, count: yawCells * pitchCells))
    }

    var range: ClosedRange<Double> {
        (1 / (inverse.max() ?? 1))...(1 / (inverse.min() ?? 1))
    }

    /// Distance in a direction, interpolated smoothly between cell centres (yaw wraps around).
    func radius(yaw: Double, pitch: Double) -> Double {
        let fx = yaw / 360 * Double(Self.yawCells) - 0.5
        let fy = (90 - pitch) / 180 * Double(Self.pitchCells) - 0.5
        let x0 = Int(floor(fx)), y0 = Int(floor(fy))
        let tx = fx - floor(fx), ty = fy - floor(fy)
        func cell(_ x: Int, _ y: Int) -> Double {
            let xx = ((x % Self.yawCells) + Self.yawCells) % Self.yawCells
            let yy = max(0, min(Self.pitchCells - 1, y))
            return inverse[yy * Self.yawCells + xx]
        }
        let top = cell(x0, y0) * (1 - tx) + cell(x0 + 1, y0) * tx
        let bottom = cell(x0, y0 + 1) * (1 - tx) + cell(x0 + 1, y0 + 1) * tx
        return 1 / (top * (1 - ty) + bottom * ty)
    }

    static func cellIndex(of direction: SIMD3<Double>) -> Int {
        let (yaw, pitch) = PanoramaMath.angles(of: direction)
        let x = min(yawCells - 1, Int(yaw / 360 * Double(yawCells)))
        let y = min(pitchCells - 1, max(0, Int((90 - pitch) / 180 * Double(pitchCells))))
        return y * yawCells + x
    }

    // MARK: - Estimation

    /// Estimates distances. Measured `points` win wherever a patch has enough of them; patches
    /// without points fall back to comparing small copies of the photos (about 480 px wide).
    static func estimate(shots: [CaptureShot], photos: [RGBAImage], centre: SIMD3<Double>,
                         points: [SIMD3<Float>] = []) -> RoomDepth {
        let cellCount = yawCells * pitchCells
        let k = candidates.count
        var views = zip(shots, photos).map { View(shot: $0, photo: $1) }
        let gains = exposureGains(views, centre: centre)
        for i in views.indices { views[i].gain = gains[i] }

        // Each shot is compared with the shots that overlap it; work per shot runs in parallel
        // with its own tallies, merged afterwards.
        var errors = [[Double]](repeating: [Double](repeating: 0, count: cellCount * k), count: views.count)
        var weights = errors
        errors.withUnsafeMutableBufferPointer { errorsBuf in
            weights.withUnsafeMutableBufferPointer { weightsBuf in
                let eBase = errorsBuf.baseAddress!, wBase = weightsBuf.baseAddress!
                DispatchQueue.concurrentPerform(iterations: views.count) { i in
                    let me = views[i]
                    let neighbours = views.indices.filter {
                        $0 != i && PanoramaMath.angle(between: me.forward, views[$0].forward) < 65
                    }.map { views[$0] }
                    guard !neighbours.isEmpty else { return }
                    var err = [Double](repeating: 0, count: cellCount * k), wsum = err
                    let step = 8, margin = 4
                    for v in stride(from: margin, to: me.height - margin, by: step) {
                        for u in stride(from: margin, to: me.width - margin, by: step) {
                            let texture = me.gradient(u, v)
                            let w = Double(min(texture / 20, 1) + 0.02)
                            let colour = me.pixel(u, v) * me.gain
                            let ray = me.ray(Double(u), Double(v))
                            // The patch is fixed by the viewing direction, so every candidate
                            // distance is scored on the same samples.
                            let cell = cellIndex(of: ray)
                            let origin = me.position - centre
                            let b = simd_dot(origin, ray)
                            let c = simd_length_squared(origin)
                            for (ki, q) in candidates.enumerated() {
                                let rho = 1 / q
                                let disc = b * b - (c - rho * rho)
                                guard disc > 0 else { continue }
                                let world = centre + origin + (-b + disc.squareRoot()) * ray
                                for other in neighbours {
                                    guard let (ou, ov) = other.project(world) else { continue }
                                    let diff = simd_reduce_add(simd_abs(colour - other.sample(ou, ov) * other.gain)) / 3
                                    err[cell * k + ki] += Double(diff) * w
                                    wsum[cell * k + ki] += w
                                }
                            }
                        }
                    }
                    eBase[i] = err
                    wBase[i] = wsum
                }
            }
        }

        var err = [Double](repeating: 0, count: cellCount * k), wsum = err
        for i in views.indices {
            for j in 0..<(cellCount * k) {
                err[j] += errors[i][j]
                wsum[j] += weights[i][j]
            }
        }

        // The whole room's best distance is the fallback and a gentle pull for every cell.
        var globalCost = [Double](repeating: 0, count: k)
        for ki in 0..<k {
            var e = 0.0, w = 0.0
            for cell in 0..<cellCount { e += err[cell * k + ki]; w += wsum[cell * k + ki] }
            globalCost[ki] = w > 0 ? e / w : .infinity
        }
        let measured = pointCells(points, centre: centre)
        guard let global = measured.global ?? bestInverse(globalCost) else { return .uniform(2.5) }
        if ProcessInfo.processInfo.environment["STITCH_DEBUG"] != nil {
            print("depth: global \(String(format: "%.2f", 1 / global)) m; cost",
                  globalCost.map { String(format: "%.1f", $0) }.joined(separator: " "))
        }

        // A patch only overrides the room's distance when its own evidence clearly says so.
        let globalIndex = candidates.indices.min { abs(candidates[$0] - global) < abs(candidates[$1] - global) } ?? 0
        let lambda = 4.0   // pull toward the room's distance, per 1/m
        let margin = 1.0   // how much better a patch's own answer must score to override it
        var cells = [Double?](repeating: nil, count: cellCount)
        for cell in 0..<cellCount {
            var cost = [Double](repeating: .infinity, count: k)
            var enough: Bool
            var valid = 0
            for ki in 0..<k {
                let w = wsum[cell * k + ki]
                guard w >= 30 else { continue }  // too little overlap at this distance to judge
                valid += 1
                cost[ki] = err[cell * k + ki] / w + lambda * abs(candidates[ki] - global)
            }
            enough = valid >= k / 2 && cost[globalIndex].isFinite
            guard enough, let best = cost.min(), cost[globalIndex] - best > margin || cost[globalIndex] == best else { continue }
            cells[cell] = bestInverse(cost)
        }

        for cell in 0..<cellCount { if let m = measured.cells[cell] { cells[cell] = m } }

        if ProcessInfo.processInfo.environment["STITCH_DEBUG"] != nil {
            for y in 0..<pitchCells {
                print("  " + (0..<yawCells).map { x in cells[y * yawCells + x].map { String(format: "%4.2f", 1 / $0) } ?? "  - " }.joined(separator: " "))
            }
        }
        // Ceiling and floor bands are flat surfaces: one value each. Gaps take the room's value.
        var result = cells.map { $0 ?? global }
        for band in [0, pitchCells - 1] {
            let known = (0..<yawCells).compactMap { cells[band * yawCells + $0] }.sorted()
            let value = known.isEmpty ? global : known[known.count / 2]
            for x in 0..<yawCells { result[band * yawCells + x] = value }
        }

        // Drop lone outliers (3×3 median), then smooth so the distance never jumps between cells.
        var median = result
        for y in 0..<pitchCells {
            for x in 0..<yawCells {
                var around: [Double] = []
                for dy in -1...1 where y + dy >= 0 && y + dy < pitchCells {
                    for dx in -1...1 { around.append(result[(y + dy) * yawCells + ((x + dx) % yawCells + yawCells) % yawCells]) }
                }
                around.sort()
                median[y * yawCells + x] = around[around.count / 2]
            }
        }
        result = median
        for _ in 0..<1 {
            var next = result
            for y in 0..<pitchCells {
                for x in 0..<yawCells {
                    var sum = 0.0, n = 0.0
                    for dy in -1...1 {
                        let yy = y + dy
                        guard yy >= 0, yy < pitchCells else { continue }
                        for dx in -1...1 {
                            let xx = ((x + dx) % yawCells + yawCells) % yawCells
                            let weight = dx == 0 && dy == 0 ? 2.0 : 1.0
                            sum += result[yy * yawCells + xx] * weight
                            n += weight
                        }
                    }
                    next[y * yawCells + x] = sum / n
                }
            }
            result = next
        }
        return RoomDepth(inverse: result)
    }

    /// Median inverse distance of the measured points in each patch (patches with at least 6),
    /// and over all points (when there are at least 30).
    private static func pointCells(_ points: [SIMD3<Float>], centre: SIMD3<Double>) -> (cells: [Double?], global: Double?) {
        var perCell = [[Double]](repeating: [], count: yawCells * pitchCells)
        var all: [Double] = []
        for point in points {
            let offset = SIMD3<Double>(point) - centre
            let distance = simd_length(offset)
            guard distance > 0.3, distance < 15, distance.isFinite else { continue }
            perCell[cellIndex(of: offset)].append(1 / distance)
            all.append(1 / distance)
        }
        func median(_ values: [Double]) -> Double { let s = values.sorted(); return s[s.count / 2] }
        let cells = perCell.map { $0.count >= 6 ? median($0) : nil }
        return (cells, all.count >= 30 ? median(all) : nil)
    }

    /// The candidate with the lowest cost, refined between its neighbours with a parabola.
    private static func bestInverse(_ cost: [Double]) -> Double? {
        guard let best = cost.indices.min(by: { cost[$0] < cost[$1] }), cost[best].isFinite else { return nil }
        guard best > 0, best < cost.count - 1, cost[best - 1].isFinite, cost[best + 1].isFinite else { return candidates[best] }
        let a = cost[best - 1], b = cost[best], c = cost[best + 1]
        let denominator = a - 2 * b + c
        guard denominator > 1e-9 else { return candidates[best] }
        let offset = max(-0.5, min(0.5, 0.5 * (a - c) / denominator))
        return candidates[best] + offset * (candidates[1] - candidates[0])
    }

    /// Brightness multiplier per photo so overlapping photos match, relative to the first photo.
    /// Compared at a typical room distance; exposure ratios barely depend on exact alignment.
    private static func exposureGains(_ views: [View], centre: SIMD3<Double>) -> [Float] {
        var logRatios: [(Int, Int, Double)] = []
        for i in views.indices {
            for j in views.indices where j > i && PanoramaMath.angle(between: views[i].forward, views[j].forward) < 65 {
                var sumI: Double = 0, sumJ: Double = 0, n = 0
                for v in stride(from: 4, to: views[i].height - 4, by: 6) {
                    for u in stride(from: 4, to: views[i].width - 4, by: 6) {
                        let world = centre + 2.5 * views[i].ray(Double(u), Double(v)) + (views[i].position - centre)
                        guard let (ou, ov) = views[j].project(world) else { continue }
                        sumI += Double(simd_reduce_add(views[i].pixel(u, v)))
                        sumJ += Double(simd_reduce_add(views[j].sample(ou, ov)))
                        n += 1
                    }
                }
                if n > 100, sumI > 1, sumJ > 1 { logRatios.append((i, j, log(sumI / sumJ))) }
            }
        }
        // log g_j − log g_i = log(mean_i / mean_j); solve by repeated averaging, first photo fixed.
        var logGain = [Double](repeating: 0, count: views.count)
        for _ in 0..<60 {
            var next = logGain, count = [Double](repeating: 0, count: views.count), sum = next
            for i in sum.indices { sum[i] = 0 }
            for (i, j, r) in logRatios {
                sum[j] += logGain[i] + r; count[j] += 1
                sum[i] += logGain[j] - r; count[i] += 1
            }
            for i in views.indices where i > 0 && count[i] > 0 { next[i] = sum[i] / count[i] }
            logGain = next
        }
        return logGain.map { Float(exp(max(-0.4, min(0.4, $0)))) }
    }

    /// One small capture photo with its camera.
    private struct View {
        let width, height: Int
        let pixels: [UInt8]
        let rotation: simd_double3x3
        let worldToCamera: simd_double3x3
        let position: SIMD3<Double>
        let forward: SIMD3<Double>
        let fx, fy, cx, cy: Double
        var gain: Float = 1

        init(shot: CaptureShot, photo: RGBAImage) {
            width = photo.width
            height = photo.height
            pixels = photo.pixels
            rotation = shot.rotation
            worldToCamera = shot.rotation.transpose
            position = shot.position
            forward = shot.forward
            let sx = Double(photo.width) / Double(max(shot.width, 1))
            let sy = Double(photo.height) / Double(max(shot.height, 1))
            // Pixel centres shift by half a pixel when an image is shrunk by box-averaging.
            fx = shot.fx * sx
            fy = shot.fy * sy
            cx = (shot.cx + 0.5) * sx - 0.5
            cy = (shot.cy + 0.5) * sy - 0.5
        }

        func ray(_ u: Double, _ v: Double) -> SIMD3<Double> {
            simd_normalize(rotation * SIMD3((u - cx) / fx, -(v - cy) / fy, -1))
        }

        func project(_ world: SIMD3<Double>) -> (Double, Double)? {
            let c = worldToCamera * (world - position)
            guard c.z < -1e-4 else { return nil }
            let u = fx * c.x / -c.z + cx, v = cy - fy * c.y / -c.z
            guard u >= 2, v >= 2, u <= Double(width - 3), v <= Double(height - 3) else { return nil }
            return (u, v)
        }

        func pixel(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let o = (y * width + x) * 4
            return SIMD3(Float(pixels[o]), Float(pixels[o + 1]), Float(pixels[o + 2]))
        }

        func sample(_ u: Double, _ v: Double) -> SIMD3<Float> {
            let x0 = Int(u), y0 = Int(v)
            let tx = Float(u - Double(x0)), ty = Float(v - Double(y0))
            let top = pixel(x0, y0) * (1 - tx) + pixel(x0 + 1, y0) * tx
            let bottom = pixel(x0, y0 + 1) * (1 - tx) + pixel(x0 + 1, y0 + 1) * tx
            return top * (1 - ty) + bottom * ty
        }

        /// How much detail there is around a pixel (featureless areas can't tell distances apart).
        func gradient(_ x: Int, _ y: Int) -> Float {
            let dx = simd_reduce_add(simd_abs(pixel(min(x + 2, width - 1), y) - pixel(max(x - 2, 0), y)))
            let dy = simd_reduce_add(simd_abs(pixel(x, min(y + 2, height - 1)) - pixel(x, max(y - 2, 0))))
            return (dx + dy) / 6
        }
    }
}

extension RGBAImage {
    /// A softened copy (box blur of the given radius, run twice). Matching on softened photos
    /// gives smooth cost curves, so the best distance isn't missed between candidates.
    func blurred(radius r: Int) -> RGBAImage {
        guard r > 0 else { return self }
        var src = pixels.map(Float.init)
        var tmp = src
        let span = Float(2 * r + 1)
        for _ in 0..<2 {
            for y in 0..<height {
                for x in 0..<width {
                    var sum = SIMD3<Float>.zero
                    for k in -r...r {
                        let o = (y * width + min(width - 1, max(0, x + k))) * 4
                        sum += SIMD3(src[o], src[o + 1], src[o + 2])
                    }
                    let o = (y * width + x) * 4
                    tmp[o] = sum.x / span; tmp[o + 1] = sum.y / span; tmp[o + 2] = sum.z / span
                }
            }
            for y in 0..<height {
                for x in 0..<width {
                    var sum = SIMD3<Float>.zero
                    for k in -r...r {
                        let o = (min(height - 1, max(0, y + k)) * width + x) * 4
                        sum += SIMD3(tmp[o], tmp[o + 1], tmp[o + 2])
                    }
                    let o = (y * width + x) * 4
                    src[o] = sum.x / span; src[o + 1] = sum.y / span; src[o + 2] = sum.z / span
                }
            }
        }
        return RGBAImage(width: width, height: height, pixels: src.map { UInt8(max(0, min(255, $0.rounded()))) })
    }

    /// A smaller copy, each output pixel the average of a `factor`×`factor` block.
    func downscaled(by factor: Int) -> RGBAImage {
        guard factor > 1 else { return self }
        let w = width / factor, h = height / factor
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let area = Float(factor * factor)
        for y in 0..<h {
            for x in 0..<w {
                var sum = SIMD3<Float>.zero
                for dy in 0..<factor {
                    let row = (y * factor + dy) * width
                    for dx in 0..<factor {
                        let o = (row + x * factor + dx) * 4
                        sum += SIMD3(Float(pixels[o]), Float(pixels[o + 1]), Float(pixels[o + 2]))
                    }
                }
                let o = (y * w + x) * 4
                out[o] = UInt8((sum.x / area).rounded())
                out[o + 1] = UInt8((sum.y / area).rounded())
                out[o + 2] = UInt8((sum.z / area).rounded())
            }
        }
        return RGBAImage(width: w, height: h, pixels: out)
    }
}
