import Foundation
import simd

struct AlpineTravel {
    private(set) var distance: Double = 0
    private(set) var speed: Double = 0

    /// An illustrative cycling speed in metres per second.
    static func estimate(watts: Int?, cadence: Double?) -> Double? {
        guard let watts else { return nil }
        guard watts > 0, cadence != 0 else { return 0 }
        return min(13.5, 6.4 * cbrt(Double(watts) / 100))
    }

    mutating func advance(for elapsed: TimeInterval, toward target: Double?) {
        guard let target else {
            speed = 0
            return
        }
        let time = max(0, elapsed)
        let decay = exp(-time / 0.85)
        distance = distance + target * time + (speed - target) * 0.85 * (1 - decay)
        speed = target + (speed - target) * decay
        if target == 0 && speed < 0.045 { speed = 0 }
    }
}

struct AlpineRoute {
    static let length = 24_000.0
    static let sampleStep: Double = 8
    static let sectionCount = 64
    let lapOffset: SIMD3<Float>
    var sectionSize: Float { lapOffset.z / Float(Self.sectionCount) }
    static func lapPosition(_ metres: Double) -> Double {
        metres - floor(metres / length) * length
    }
    static let lakeElevation: Float = 845
    static let lakeOffset: Float = 153

    struct Point {
        let x: Float
        let y: Float
        let z: Float
        let distance: Double

        var position: SIMD3<Float> { SIMD3(x, y, z) }
    }

    struct Landscape {
        let valley: Float
        let wall: Float
        let forest: Float
    }

    struct RoadCut {
        let center: Float
        let height: Float
        let distance: Double
        let landscape: Landscape
    }

    private static let elevations: [(Double, Double)] = [
        (0, 320), (1800, 380), (4200, 470), (6500, 600), (9200, 760),
        (11900, 910), (14200, 1010), (16600, 955), (18400, 860),
        (20500, 740), (22500, 410), (24000, 320)
    ]

    private let points: [Point]

    init() {
        let start = 0.0
        let end = Self.length
        var data: [Point] = []
        data.reserveCapacity(Int((end - start) / Self.sampleStep) + 1)
        var px: Double = 0
        var pz = start
        for distance in stride(from: start, through: end, by: Self.sampleStep) {
            data.append(Point(x: Float(px), y: Float(Self.elevation(distance)), z: Float(pz), distance: distance))
            let heading = Self.heading(distance + Self.sampleStep / 2)
            px += sin(heading) * Self.sampleStep
            pz += cos(heading) * Self.sampleStep
        }
        points = data
        lapOffset = SIMD3(data.last!.x, 0, data.last!.z)
    }

    func point(at distance: Double) -> Point {
        let lap = floor(distance / Self.length)
        let index = Self.lapPosition(distance) / Self.sampleStep
        let lower = min(points.count - 2, Int(index))
        let point = Self.mix(points[lower], points[lower + 1], Float(index - Double(lower)))
        let offset = lapOffset * Float(lap)
        return Point(x: point.x + offset.x, y: point.y, z: point.z + offset.z, distance: distance)
    }

    func road(atZ worldZ: Float) -> RoadCut {
        let lap = floor(worldZ / lapOffset.z)
        let z = worldZ - lap * lapOffset.z
        var start = 0
        var end = points.count - 1
        while start + 1 < end {
            let middle = (start + end) / 2
            if points[middle].z <= z { start = middle } else { end = middle }
        }
        let fraction = min(1, max(0, (z - points[start].z) / (points[end].z - points[start].z)))
        let road = Self.mix(points[start], points[end], fraction)
        return RoadCut(center: road.x + lap * lapOffset.x, height: road.y, distance: road.distance + Double(lap) * Self.length, landscape: landscape(at: road.distance))
    }

    func direction(at distance: Double) -> SIMD3<Float> {
        let ahead = point(at: distance + 3).position
        let behind = point(at: distance - 3).position
        return simd_normalize(SIMD3<Float>(ahead.x - behind.x, 0, ahead.z - behind.z))
    }

    func landscape(at distance: Double) -> Landscape {
        let s = Float(Self.lapPosition(distance))
        // A wooded approach, a close limestone gorge, an exposed pass, then a broader valley.
        let gorge = smooth(2800, 5100, s) * (1 - smooth(8600, 10900, s))
        let pass = smooth(9000, 12000, s) * (1 - smooth(16000, 18500, s))
        let basin = smooth(15500, 18100, s) * (1 - smooth(20500, 22800, s))
        return Landscape(valley: 535 - 305 * gorge + 185 * basin,
                         wall: 1 + 0.14 * gorge + 0.32 * pass - 0.14 * basin,
                         forest: 0.90 - 0.64 * pass - 0.15 * gorge + 0.12 * basin)
    }

    func ground(x: Float, z: Float, cut: RoadCut) -> Float {
        let lap = floor(z / lapOffset.z)
        let localZ = z - lap * lapOffset.z
        let localX = x - lap * lapOffset.x
        let delta = x - cut.center
        let height = ground(localX, localZ, delta, cut)
        let blend = smooth(lapOffset.z - 450, lapOffset.z, localZ)
        if blend == 0 { return height }
        let next = ground(localX - lapOffset.x, localZ - lapOffset.z, delta, cut)
        return height + blend * (next - height)
    }

    private func ground(_ x: Float, _ z: Float, _ delta: Float, _ cut: RoadCut) -> Float {
        let side: Float = delta < 0 ? -1 : 1
        let offset = abs(delta)
        let grass = smooth(11, 135, offset)
        let meadow = (noise(x / 86, z / 100) - 0.43) * 83
            + (noise(x / 31, z / 35) - 0.5) * 10
        let shelves = (noise(x / 362 + 4.1, z / 402) - 0.48) * 144
        let ridgeBase = cut.landscape.valley + 128 * sin(z / 645 + side * 0.9)
        let ridge = exp(-pow((offset - max(212, ridgeBase + 205)) / 238, 2))
        let ridgeHeight = 158 + 295 * noise(x / 440 + side * 5, z / 450)
            + 175 * pow(1 - abs(2 * noise(x / 230, z / 193) - 1), 2.8)
        let farRidge = exp(-pow((offset - 1450 - 410 * sin(z / 1460 + side)) / 625, 2))
        let alpine = noise(x / 625 - 7, z / 790 + 2)
        let pillars = pow(1 - abs(2 * noise(x / 420 + 11, z / 320) - 1), 3)
        let peaks = farRidge * (385 + alpine * 590 + pillars * 425)
        let outer = exp(-pow((offset - 3400 - 270 * cos(z / 1090)) / 1100, 2))
        let horizon = outer * (300 + 530 * noise(x / 885, z / 870) + 240 * pillars)
        let talus = smooth(27, 180, offset) * (noise(x / 71 + 3, z / 76) - 0.5) * (24 + ridge * 43 + farRidge * 45)
        let ledge = smooth(92, 250, offset) * (noise(x / 29, z / 34) - 0.50) * (10 + ridge * 25 + farRidge * 12)
        // Lower foothills open the sight lines to the separately modelled massifs.
        let gorge = smooth(3400, 5100, Float(cut.distance)) * (1 - smooth(8600, 10100, Float(cut.distance)))
        let shelf = side < 0 ? -118 * smooth(15, 300, offset) : 0
        let land = meadow * 0.66 + shelves * 0.38 + shelf
            + ridge * ridgeHeight * (0.19 + gorge * 0.49) * cut.landscape.wall
            + peaks * 0.21 + horizon * 0.26 + talus * 0.38 + ledge * (0.22 + gorge * 0.53)

        // Drainage channels run down the faces and taper into the foothills.
        let cliff = smooth(165, 380, offset) * min(1, ridge * 1.22 + farRidge * 0.79)
        let runoff = noise(z / 54 + 0.43 * sin(x / 147), x / 185 + side * 7)
        let gully = 1 - smooth(0.06, 0.45, abs(runoff * 2 - 1))
        let erosion = cliff * gully * gully * (9 + ridge * 8 + farRidge * 14)
        let roadClearance = 0.26 + 0.52 * (1 - smooth(5, 11, offset))
        let height = AlpineViaduct.carve(height: cut.height - roadClearance + grass * (land - erosion),
                                         offset: delta, cut: cut, route: self)
        let waterWidth = lakeHalfWidth(at: cut.distance)
        guard waterWidth > 0 else { return height }
        let shore = abs(delta + Self.lakeOffset) / waterWidth
        let depth = 1 - smooth(0.83, 1.14, shore)
        let bank = smooth(11, 54, -delta) * (1 - smooth(0, 1.85, shore))
        let lowered = height + (min(height, cut.height - 4) - height) * bank
        return lowered + (Self.lakeElevation - 13 - lowered) * depth
    }

    func lakeHalfWidth(at distance: Double) -> Float {
        let progress = (distance - 17_260) / 1_490
        guard (0...1).contains(progress) else { return 0 }
        return 132 * Float(pow(sin(progress * .pi), 0.82))
    }

    func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    func noise(_ x: Float, _ z: Float) -> Float {
        let px = floor(x)
        let pz = floor(z)
        let ix = Int32(px)
        let iz = Int32(pz)
        let u = smooth(0, 1, x - px)
        let v = smooth(0, 1, z - pz)
        let a = random(ix, iz)
        let b = random(ix &+ 1, iz)
        let c = random(ix, iz &+ 1)
        let d = random(ix &+ 1, iz &+ 1)
        let top = a + (b - a) * u
        return top + ((c + (d - c) * u) - top) * v
    }

    func random(_ x: Int32, _ z: Int32) -> Float {
        var bits = UInt32(bitPattern: x) &* 0x94d049bb ^ UInt32(bitPattern: z) &* 0x369dea0f &+ 0x27d4eb2d
        bits = (bits ^ (bits >> 16)) &* 0x45d9f3b
        bits = (bits ^ (bits >> 16)) &* 0x45d9f3b
        return Float((bits ^ (bits >> 16)) & 0x00ff_ffff) / 16_777_215
    }

    private static func mix(_ from: Point, _ to: Point, _ t: Float) -> Point {
        Point(x: from.x + (to.x - from.x) * t,
              y: from.y + (to.y - from.y) * t,
              z: from.z + (to.z - from.z) * t,
              distance: from.distance + (to.distance - from.distance) * Double(t))
    }

    private static func heading(_ s: Double) -> Double {
        let longBend = 0.64 * sin(s / 340 + 0.34)
        let hairpins = 0.27 * sin(s / 104 + 0.71)
        let sweeps = 0.24 * sin(s / 842 - 0.12)
        let usual = longBend + hairpins + sweeps
        // The opening shelf turns toward the split spire before unwinding into the valley.
        if s >= length - 400 {
            let t = (s - (length - 400)) / 400
            return usual * (1 - t*t*(3-2*t)) + heading(s - length) * t*t*(3-2*t)
        }
        if (580...1340).contains(s) {
            // Follow the lip of the ravine, then swing across its mouth.
            func turn(_ a: Double, _ b: Double) -> Double {
                let t = min(1, max(0, (s - a) / (b - a)))
                return t*t*(3-2*t)
            }
            var bearing = usual + (-0.36 - usual) * turn(580, 730)
            bearing += (1.18 + 0.36) * turn(785, 943)
            bearing -= 1.75 * turn(1020, 1200)
            return bearing + (usual - bearing) * turn(1200, 1340)
        }
        if s < -200 || s > 580 { return usual }
        let t = max(0, min(1, (s - 320) / 260))
        let blend = t * t * (3 - 2 * t)
        let opening = -0.15 - 0.42 * tanh((s - 55) / 44) + 0.36 * tanh((s - 190) / 66)
        return opening * (1 - blend) + usual * blend
    }

    private static func elevation(_ s: Double) -> Double {
        let base: Double
        if s <= 0 {
            base = elevations[0].1
        } else if let index = elevations.indices.dropFirst().first(where: { elevations[$0].0 >= s }) {
            let (a, y0) = elevations[index - 1]
            let (b, y1) = elevations[index]
            let t = (s - a) / (b - a)
            base = y0 + (y1 - y0) * t * t * (3 - 2 * t)
        } else {
            base = elevations.last?.1 ?? 675
        }
        let w = max(0, min(1, (s - length + 320) / 320))
        let u = w*w*(3-2*w)
        let waves = (8 * sin(s / 212) + 1.1 * sin(s / 45)) * (1-u)
        let overlook = 13 * exp(-pow((s - 740) / 103, 2)) + 12 * exp(-pow((s - 1190) / 100, 2))
        return base + overlook + waves + u * (8 * sin((s-length) / 212) + 1.1 * sin((s-length) / 45))
    }
}
