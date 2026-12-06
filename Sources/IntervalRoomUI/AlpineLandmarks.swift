import Metal
import simd

/// Each summit has a fixed footprint, a front and back slope and a common crest.
/// The painted surface follows both slopes of the relief.
struct AlpineMassif {
    let center: SIMD3<Float>
    let radius: Float
    let mesh: AlpineMesh

    static func range(route: AlpineRoute, atlas: MTLTexture) -> [AlpineMassif] {
        let width = atlas.width
        let height = atlas.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes {
            atlas.getBytes($0.baseAddress!, bytesPerRow: width * 4,
                           from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        // Crops stop above the atlas gutters. Sample the opaque crest for each mesh column.
        let crops: [SIMD4<Float>] = [
            SIMD4(0.004, 0.013, 0.493, 0.459), SIMD4(0.502, 0.04, 0.996, 0.460),
            SIMD4(0.004, 0.491, 0.493, 0.953), SIMD4(0.502, 0.608, 0.996, 0.953)
        ]
        let profiles = crops.map { crop in
            (0...120).map { i -> Float in
                let u = crop.x + (crop.z - crop.x) * Float(i) / 120
                let x = min(width - 1, Int(u * Float(width)))
                let end = Int(crop.w * Float(height))
                var y = Int(crop.y * Float(height))
                while y < end && pixels[(y * width + x) * 4 + 3] < 165 { y += 1 }
                return min(crop.w, Float(y + 1) / Float(height))
            }
        }
        // Road chainage, cross-valley displacement, width, height and silhouette.
        let sites: [(Double, Float, Float, Float, Int)] = [
            (2450, -1350, 2400, 1000, 0), (4100, 1660, 3000, 1130, 3),
            (5900, -2000, 3200, 1210, 2), (8350, 1150, 1770, 770, 1),
            (10000, -1420, 2150, 1050, 3), (12450, 1600, 2900, 1220, 0),
            (15100, -1780, 2780, 1360, 1), (15900, 560, 1340, 920, 2), (16600, 1980, 3000, 1220, 1),
            (19100, -1850, 2900, 1190, 3), (21000, 1500, 2300, 900, 1),
            (23100, -1680, 2400, 1060, 2), (23750, 940, 1510, 870, 3)
        ]
        return sites.map { distance, offset, span, rise, kind in
            let road = route.point(at: distance).position
            let center = road + SIMD3(offset, -225, 0)
            // The base extends down into the foothills and the crest stands behind its talus fan.
            let observer = route.point(at: distance - 2180).position
            let front = simd_normalize(SIMD3(observer.x - center.x, 0, observer.z - center.z))
            let across = SIMD3(front.z, 0, -front.x)
            let crop = crops[kind]
            let profile = profiles[kind]
            var mesh = AlpineMesh()
            let rows = 20
            for i in profile.indices {
                let u = Float(i) / Float(profile.count - 1)
                let crest = max(0.007, (crop.w - profile[i]) / (crop.w - crop.y))
                let rib = 0.82 + 0.13 * sin(u * 36) + 0.05 * cos(u * 71)
                for j in 0...rows {
                    let along = Float(j) / Float(rows) * 2 - 1
                    let h = pow(1 - abs(along), 0.64)
                    let depth = -along * span * 0.31 * (0.16 + crest * 0.84) * rib
                    var position = center + across * ((u - 0.5) * span) + front * depth
                        + SIMD3(0, h * crest * rise, 0)
                    let cut = route.road(atZ: position.z)
                    let clearance = route.smooth(50, 310, abs(position.x-cut.center))
                    position.y = min(position.y, cut.height-8) * (1-clearance) + position.y * clearance
                    let uv = SIMD4(crop.x + u * (crop.z - crop.x), crop.w - h * (crop.w - profile[i]),
                                   1 - max(0, along) * 0.20, 9)
                    mesh.vertices.append(AlpineVertex(position: position, normal: SIMD3(0, 1, 0), paint: uv))
                    if i > 0 && j > 0 {
                        let d = UInt32(mesh.vertices.count - 1)
                        let b = d - UInt32(rows + 1)
                        mesh.indices.append(contentsOf: [b-1, d-1, d, b-1, d, b])
                    }
                }
            }
            return AlpineMassif(center: center, radius: span * 0.7, mesh: mesh)
        }
    }
}

struct AlpineCrag {
    let sectionIndex: Int
    let mesh: AlpineMesh
    private let bounds: Footprint
    private let faces: [Footprint]

    private struct Footprint {
        let lower: SIMD2<Float>
        let upper: SIMD2<Float>

        func touches(_ point: SIMD2<Float>, radius: Float) -> Bool {
            let closest = simd_clamp(point, lower, upper)
            return simd_distance_squared(point, closest) <= radius * radius
        }
    }

    private init(sectionIndex: Int, mesh: AlpineMesh) {
        self.sectionIndex = sectionIndex
        self.mesh = mesh
        var lower = SIMD2<Float>(repeating: .infinity)
        var upper = -lower
        var footprints: [Footprint] = []
        footprints.reserveCapacity(mesh.indices.count / 3)
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i + 1])].position
            let c = mesh.vertices[Int(mesh.indices[i + 2])].position
            let lo = simd_min(a, simd_min(b, c))
            let hi = simd_max(a, simd_max(b, c))
            let face = Footprint(lower: SIMD2(lo.x, lo.z), upper: SIMD2(hi.x, hi.z))
            footprints.append(face)
            lower = simd_min(lower, face.lower)
            upper = simd_max(upper, face.upper)
        }
        bounds = Footprint(lower: lower, upper: upper)
        faces = footprints
    }

    func blocksPlant(at base: SIMD3<Float>, radius: Float, lapOffset: SIMD3<Float>) -> Bool {
        let midZ = (bounds.lower.y + bounds.upper.y) * 0.5
        let lap = round((base.z - midZ) / lapOffset.z)
        let point = SIMD2(base.x - lap * lapOffset.x, base.z - lap * lapOffset.z)
        return bounds.touches(point, radius: radius) && faces.contains { $0.touches(point, radius: radius) }
    }

    static func layout(on route: AlpineRoute) -> [Self] {
        // One owner per outcrop keeps the same fracture through section and lap boundaries.
        let sites: [(Double, Double, Float, Float)] = [
            (-48, 112, 1, 19), (2300, 2500, -1, 24), (5050, 5410, 1, 47),
            (7350, 7620, 1, 39), (8150, 8380, -1, 38), (12630, 12800, 1, 23),
            (14300, 14500, -1, 24), (17970, 18080, 1, 17), (21500, 21780, 1, 29)
        ]
        return sites.map { a, b, side, height in
            let index = Int(floor(route.point(at: max(0, a)).z / route.sectionSize))
            let section = AlpineSection(route: route, index: index)
            let cliff = RoadsideCrag(section: section, start: a, length: Float(b-a), side: side, height: height)
            var mesh = AlpineMesh()
            cliff.build(into: &mesh)
            return Self(sectionIndex: index, mesh: mesh)
        }
    }
}

/// Fracture the entire exposed face into shared convex polygons in chainage/elevation
/// space. Recess the common joints and cut a different bevel on each block.
private struct RoadsideCrag {
    let section: AlpineSection
    let start: Double
    let length: Float
    let side: Float
    let height: Float
    private var route: AlpineRoute { section.route }

    private func site(_ col: Int, _ row: Int) -> SIMD2<Float> {
        let seed = Int32(col * 731 + row * 457 + Int(start))
        return SIMD2(Float(col) + 0.13 + 0.74 * route.random(seed, 6),
                     Float(row) + 0.13 + 0.74 * route.random(seed, 11))
    }

    // Clip a convex cell to the half-plane nearer its own fracture seed.
    private func clip(_ polygon: [SIMD2<Float>], midpoint: SIMD2<Float>,
                      axis: SIMD2<Float>) -> [SIMD2<Float>] {
        guard var previous = polygon.last else { return [] }
        var result: [SIMD2<Float>] = []
        var ahead = simd_dot(previous - midpoint, axis)
        for point in polygon {
            let next = simd_dot(point - midpoint, axis)
            if (ahead < 0) != (next < 0) {
                result.append(previous + (point-previous) * (ahead / (ahead-next)))
            }
            if next <= 0 { result.append(point) }
            previous = point
            ahead = next
        }
        return result
    }

    private func envelope(_ x: Float) -> Float {
        route.smooth(0, min(32, length * 0.19), x) *
            (1 - route.smooth(length - min(34, length * 0.22), length, x))
    }

    private func vertex(_ uv: SIMD2<Float>, cols: Float, rows: Float, depth: Float) -> SIMD3<Float> {
        let u = uv.x / cols, v = uv.y / rows
        let x = u * length
        let swell = route.noise(x/15.7, Float(start)/71)
        let crown = 0.70 + 0.46 * swell + 0.12 * sin(x/4.9 + Float(start))
        let y = -2.2 + v * height * crown * envelope(x)
        let shear = sin(u * .pi) * (v-0.5) * 5.4
        let relief = route.noise(x/11.3, v*2.7) * 3.6 + 2.4 * swell
        let setback = 8.7 + relief + (1 - envelope(x)) * 4.6 + v * (1.6 - 2.8*swell) + depth
        return section.roadPoint(start + Double(x + shear), lateral: side * setback, lift: y)
    }

    func build(into mesh: inout AlpineMesh) {
        let columns = max(4, Int(length / 8.2))
        let bands = max(3, Int(height / 5.7))
        let cols = Float(columns), rows = Float(bands)
        for c in -1...columns {
            for r in -1...bands {
                let origin = site(c,r)
                var polygon = [SIMD2<Float>(0,0),SIMD2(cols,0),SIMD2(cols,rows),SIMD2(0,rows)]
                for i in (c-2)...(c+2) {
                    for j in (r-2)...(r+2) where i != c || j != r {
                        let other = site(i,j)
                        polygon = clip(polygon, midpoint: (other+origin)*0.5, axis: other-origin)
                    }
                }
                guard polygon.count >= 3 else { continue }
                let center = polygon.reduce(SIMD2<Float>.zero,+) / Float(polygon.count)
                let seed = Int32(c * 71 + r * 859 + Int(start))
                let exposure = route.random(seed, 8)
                let protrusion = 0.7 + 1.8 * exposure
                let face = SIMD4<Float>(0.60 + 0.22*exposure, 0.44 + 0.23*exposure, 0.32 + 0.24*exposure, 10)
                let seam = SIMD4<Float>(face.x*0.67,face.y*0.68,face.z*0.73,10)
                let bevel = 0.09 + 0.20 * route.random(seed, 12)
                func outer(_ p: SIMD2<Float>) -> SIMD3<Float> {
                    vertex(p, cols: cols, rows: rows, depth: 0.3)
                }
                func inner(_ p: SIMD2<Float>) -> SIMD3<Float> {
                    let q = p + (center - p) * bevel
                    let tilt = (q.x-center.x) * (exposure-0.5) * 1.7 + (q.y-center.y) * 0.64
                    return vertex(q, cols: cols, rows: rows, depth: -protrusion + tilt)
                }
                let nose = vertex(center, cols: cols, rows: rows, depth: -protrusion - 0.28)
                for i in polygon.indices {
                    let a = polygon[i], b = polygon[(i+1) % polygon.count]
                    let l = inner(a), r = inner(b)
                    mesh.face(l,r,nose,paint:face)
                    mesh.quad(outer(a),outer(b),r,l,paint:seam)
                    if abs(a.y - rows) < 0.001 && abs(b.y - rows) < 0.001 {
                        let topA = vertex(a, cols:cols, rows:rows, depth:6)
                        let topB = vertex(b, cols:cols, rows:rows, depth:6)
                        mesh.quad(outer(a),outer(b),topB,topA,paint:face)
                        let baseA = section.roadPoint(start + Double(a.x/cols*length), lateral:side*36, lift:-4)
                        let baseB = section.roadPoint(start + Double(b.x/cols*length), lateral:side*36, lift:-4)
                        mesh.quad(topA,topB,baseB,baseA,paint:face)
                    }
                }
            }
        }

        for i in 0..<Int(length * 0.41) {
            let tag = Int32(i * 71 + Int(start))
            let x = route.random(tag, 2) * length
            let fall = route.noise(x / 8, 3)
            guard fall > 0.28 else { continue }
            let size = 0.23 + route.random(tag,8) * (0.3 + 1.3*fall)
            let at = section.roadPoint(start + Double(x), lateral: side * (5.9 + route.random(tag,5)*5.2), lift:-0.43)
            section.rock(at:at,radius:size,seed:tag,into:&mesh)
        }
    }
}

// Seven limestone arches carry the existing road across the first valley ravine.
enum AlpineViaduct {
    static let start = 890.0
    static let span = 24.0
    static let count = 7
    static var end: Double { start + span * Double(count) }

    static func onDeck(_ distance: Double) -> Bool {
        (start...end).contains(AlpineRoute.lapPosition(distance))
    }

    static func carve(height: Float, offset: Float, cut: AlpineRoute.RoadCut, route: AlpineRoute) -> Float {
        let d = Float(AlpineRoute.lapPosition(cut.distance))
        guard d > 650 && d < 1300 else { return height }
        let across = d - Float((start + end) / 2) - offset * 0.24 * route.smooth(8, 50, abs(offset))
        let hollow = 1 - route.smooth(58, 84, abs(across))
        let banks = 1 - route.smooth(140, 290, abs(offset))
        let flank = route.smooth(7, 46, abs(offset)) * (1 - route.smooth(150, 300, abs(offset)))
        let vista = route.smooth(665, 845, d) * (1 - route.smooth(1090, 1260, d))
        return height - 32 * hollow * banks - 34 * flank * vista
    }

    static func build(section: AlpineSection, from lower: Double, to upper: Double, mesh: inout AlpineMesh) {
        let wall = SIMD4<Float>(0.53, 0.45, 0.35, 12)
        let coping = SIMD4<Float>(0.67, 0.60, 0.48, 12)
        func point(_ distance: Double, _ offset: Float, _ lift: Float) -> SIMD3<Float> {
            section.roadPoint(distance, lateral: offset, lift: lift)
        }
        for arch in 0..<count {
            let center = start + (Double(arch) + 0.5) * span
            // Vertical inner jambs, a semicircular opening and a straight coping.
            var profile: [(Double, Float)] = [(center-12,-48), (center-10,-48), (center-10,-14)]
            for wedge in 1...20 {
                let a = Double(wedge) * .pi / 20
                profile.append((center - 10 * cos(a), -14 + 10 * Float(sin(a))))
            }
            profile += [(center+10,-48), (center+12,-48)]
            for (i, pair) in zip(profile, profile.dropFirst()).enumerated() {
                let (a, b) = pair
                // Assign each short strip once, including strips at a terrain-section boundary.
                guard (lower..<upper).contains((a.0 + b.0) / 2) else { continue }
                mesh.quad(point(a.0,-4.35,a.1), point(b.0,-4.35,b.1), point(b.0,4.35,b.1),
                          point(a.0,4.35,a.1), paint: wall)
                if a.0 < b.0 {
                    mesh.quad(point(a.0,-4.35,-0.14), point(b.0,-4.35,-0.14),
                              point(b.0,4.35,-0.14), point(a.0,4.35,-0.14), paint: wall)
                }
                for sign: Float in [-1, 1] {
                    let side = sign * 4.35
                    mesh.quad(point(a.0,side,a.1), point(a.0,side,0.73), point(b.0,side,0.73),
                              point(b.0,side,b.1), paint: wall)
                    guard a.0 < b.0 else { continue }
                    let inner = sign * 3.95
                    mesh.quad(point(a.0,inner,-0.10), point(b.0,inner,-0.10), point(b.0,inner,0.73),
                              point(a.0,inner,0.73), paint: wall)
                    mesh.quad(point(a.0,inner,0.73), point(b.0,inner,0.73), point(b.0,side,0.73),
                              point(a.0,side,0.73), paint: coping)
                    if (2..<22).contains(i) {
                        let ring = coping * SIMD4<Float>(repeating: i.isMultiple(of: 3) ? 0.89 : 1)
                        let facing = side + sign * 0.04
                        let oa = center + (a.0-center) * 1.12, ob = center + (b.0-center) * 1.12
                        mesh.quad(point(a.0,facing,a.1), point(oa,facing,(a.1+14)*1.12-14),
                                  point(ob,facing,(b.1+14)*1.12-14), point(b.0,facing,b.1),
                                  paint: SIMD4(ring.x,ring.y,ring.z,12))
                    }
                }
            }
        }
    }
}

/// A wayside chapel with an open belfry on the limestone-gorge approach.
enum AlpineChapel {
    static let distance = 5_400.0

    static func site(on route: AlpineRoute) -> SIMD3<Float> {
        let p = route.point(at: distance).position
        let lane = route.direction(at: distance)
        return p + SIMD3(lane.z, 0, -lane.x) * -20
    }

    static func needsClearing(_ p: SIMD3<Float>, near distance: Double, radius: Float, on route: AlpineRoute) -> Bool {
        guard abs(distance - self.distance) < 95 else { return false }
        let center = site(on: route)
        return simd_distance(SIMD2(p.x, p.z), SIMD2(center.x, center.z)) < 15 + radius
    }

    static func build(in section: AlpineSection, mesh: inout AlpineMesh) {
        var center = site(on: section.route)
        guard Int(floor(center.z / section.route.sectionSize)) == section.index else { return }
        center.y = section.terrainHeight(x: center.x, z: center.z, mesh: mesh)
        let lane = section.route.direction(at: distance)
        let across = SIMD3(lane.z, 0, -lane.x)
        func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
            center + across * x + SIMD3(0,y,0) + lane * z
        }
        let limestone = SIMD4<Float>(0.72, 0.61, 0.44, 12)
        let trim = SIMD4<Float>(0.82, 0.72, 0.55, 12)
        let bronze = SIMD4<Float>(0.24, 0.14, 0.055, 2)
        let copper = SIMD4<Float>(0.115, 0.30, 0.25, 2)
        let tile = SIMD4<Float>(0.46, 0.16, 0.085, 2)
        func block(_ x: ClosedRange<Float>, _ y: ClosedRange<Float>, _ z: ClosedRange<Float>, _ color: SIMD4<Float>) {
            let a = p(x.lowerBound,y.lowerBound,z.lowerBound), b = p(x.upperBound,y.lowerBound,z.lowerBound)
            let c = p(x.upperBound,y.lowerBound,z.upperBound), d = p(x.lowerBound,y.lowerBound,z.upperBound)
            let rise = SIMD3<Float>(0,y.upperBound-y.lowerBound,0)
            for (from,to) in [(a,b),(b,c),(c,d),(d,a)] { mesh.quad(from,from+rise,to+rise,to,paint: color) }
            mesh.quad(a+rise,d+rise,c+rise,b+rise,paint: color)
        }

        block(-3...3, -9...5, -4...7, limestone)
        for z: Float in [-4,7] {
            mesh.face(p(-3,5,z),p(0,7.5,z),p(3,5,z),paint: limestone)
        }
        for side: Float in [-1,1] {
            mesh.quad(p(0,7.5,-4.5),p(0,7.5,7.5),p(side*3.65,4.45,7.5),p(side*3.65,4.45,-4.5),paint: tile)
        }
        for z: Float in [0,3.6] {
            for x: Float in [-3.04,3.04] {
                block((x-0.02)...(x+0.02), 1.8...3.7, (z-0.42)...(z+0.42), bronze)
            }
        }
        block(-2.1...2.1, -9...9, -8.2 ... -4, limestone)
        block(-0.86...0.86, -0.5...2.3, -8.25 ... -8.20, bronze)
        for i in 0..<16 {
            let a = Float(i) * .pi / 8, b = Float(i + 1) * .pi / 8
            mesh.face(p(0,6.65,-8.23),p(cos(a),6.65+sin(a),-8.23),
                      p(cos(b),6.65+sin(b),-8.23),paint: trim)
        }
        block(-0.06...0.06, 6.60...7.38, -8.27 ... -8.24, bronze)
        block(0...0.53, 6.60...6.71, -8.27 ... -8.24, bronze)
        block(-2.3...2.3, 8.7...9.1, -8.4 ... -3.8, trim)
        for x: Float in [-1.76,1.76] {
            for z: Float in [-7.85,-4.35] {
                block((x-0.34)...(x+0.34), 9.1...12.3, (z-0.34)...(z+0.34), limestone)
            }
        }
        block(-2.3...2.3,12.3...12.7,-8.4 ... -3.8,trim)
        block(-0.15...0.15,10.8...12.3,-6.25 ... -5.95,bronze)
        for i in 0..<12 {
            func bell(_ j: Int, _ radius: Float, _ y: Float) -> SIMD3<Float> {
                let a = Float(j) * .pi / 6
                return p(radius*cos(a), y, -6.1+radius*sin(a))
            }
            mesh.quad(bell(i,0.77,9.9),bell(i,0.33,11.05),bell(i+1,0.33,11.05),bell(i+1,0.77,9.9),paint: bronze)
        }
        let eaves = [p(-2.55,12.7,-8.65),p(2.55,12.7,-8.65),p(2.55,12.7,-3.55),p(-2.55,12.7,-3.55)]
        for i in eaves.indices { mesh.face(eaves[i],p(0,20,-6.1),eaves[(i+1)%4],paint: copper) }
    }
}
