import Foundation
import simd

struct AlpineVertex {
    let position: SIMD3<Float>
    let normal: SIMD3<Float>
    /// Linear RGB and a material index.
    let paint: SIMD4<Float>
}

struct AlpineMesh {
    var vertices: [AlpineVertex] = []
    var indices: [UInt32] = []

    mutating func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, paint: SIMD4<Float>) {
        let cross = simd_cross(b - a, c - a)
        guard simd_length_squared(cross) > 1e-12 else { return }
        let normal = simd_normalize(cross)
        let index = UInt32(vertices.count)
        vertices.append(AlpineVertex(position: a, normal: normal, paint: paint))
        vertices.append(AlpineVertex(position: b, normal: normal, paint: paint))
        vertices.append(AlpineVertex(position: c, normal: normal, paint: paint))
        indices.append(contentsOf: [index, index + 1, index + 2])
    }

    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, paint: SIMD4<Float>) {
        face(a, b, c, paint: paint)
        face(a, c, d, paint: paint)
    }
}

enum AlpinePlant {
    case spruce, larch, pine, wildflowers
    case juniper, alder, rhododendron

    static let shrubs: [Self] = [.juniper, .alder, .rhododendron]

    // Left, top, right, bottom in the corresponding painted atlas.
    var crop: SIMD4<Float> {
        switch self {
        case .spruce: SIMD4(0.003, 0.001, 0.497, 0.560)
        case .larch: SIMD4(0.503, 0.001, 0.997, 0.554)
        case .pine: SIMD4(0.003, 0.574, 0.497, 0.976)
        case .wildflowers: SIMD4(0.503, 0.574, 0.997, 0.997)
        case .juniper: SIMD4(0.003, 0.371, 0.330, 0.751)
        case .alder: SIMD4(0.340, 0.264, 0.662, 0.762)
        case .rhododendron: SIMD4(0.669, 0.344, 0.998, 0.748)
        }
    }

    var isShrub: Bool {
        switch self {
        case .juniper, .alder, .rhododendron: true
        default: false
        }
    }
}

struct AlpineSection {
    private static let offsets: [Float] = {
        let half: [Float] = [3, 6, 10, 14, 19, 24, 31, 39, 48, 58, 70, 83, 98]
            + Array(stride(from: 116, through: 397, by: 13))
            + Array(stride(from: 409, through: 990, by: 19))
            + Array(stride(from: 1035, through: 2380, by: 45))
            + Array(stride(from: 2450, through: 4600, by: 90))
        return half.reversed().map(-) + [0] + half
    }()

    let route: AlpineRoute
    let index: Int

    func mesh(crags: [AlpineCrag]) -> AlpineMesh {
        let beginZ = Float(index) * route.sectionSize
        let endZ = Float(index + 1) * route.sectionSize
        let start = route.road(atZ: beginZ).distance
        let end = route.road(atZ: endZ).distance
        var mesh = landscape(from: beginZ)
        road(from: start, to: end, into: &mesh)
        if start < AlpineViaduct.end, end > AlpineViaduct.start {
            AlpineViaduct.build(section: self, from: start, to: end, mesh: &mesh)
        }
        AlpineChapel.build(in: self, mesh: &mesh)
        tarn(from: beginZ, to: endZ, into: &mesh)
        scenery(from: beginZ, to: endZ, crags: crags, into: &mesh)
        for crag in crags where crag.sectionIndex == index {
            let base = UInt32(mesh.vertices.count)
            mesh.vertices.append(contentsOf: crag.mesh.vertices)
            mesh.indices.append(contentsOf: crag.mesh.indices.map { $0 + base })
        }
        return mesh
    }

    private static let terrainRows = 40

    // Query the triangles the rider actually sees. The road curves between rows,
    // so the column lookup is relative to the interpolated left edge of the grid.
    func terrainHeight(x: Float, z: Float, mesh: AlpineMesh) -> Float {
        let columns = Self.offsets.count
        let step = route.sectionSize / Float(Self.terrainRows)
        let row = min(Self.terrainRows - 1, max(0, Int(floor((z - mesh.vertices[0].position.z) / step))))
        let first = row * columns
        let a = mesh.vertices[first].position
        let b = mesh.vertices[first + columns].position
        let v = min(1, max(0, (z - a.z) / (b.z - a.z)))
        let offset = x - (a.x + (b.x - a.x) * v) + Self.offsets[0]
        let col = min(columns - 2, max(0, (Self.offsets.firstIndex { $0 > offset } ?? columns) - 1))
        let u = min(1, max(0, (offset - Self.offsets[col]) / (Self.offsets[col + 1] - Self.offsets[col])))
        let i = first + col
        let left = mesh.vertices[i].position.y, right = mesh.vertices[i + 1].position.y
        let farLeft = mesh.vertices[i + columns].position.y
        if u + v <= 1 { return left + u * (right - left) + v * (farLeft - left) }
        let farRight = mesh.vertices[i + columns + 1].position.y
        return farRight + (1 - u) * (farLeft - farRight) + (1 - v) * (right - farRight)
    }

    private func landscape(from start: Float) -> AlpineMesh {
        let offsets = Self.offsets
        let rows = Self.terrainRows
        let columns = offsets.count
        let interval = route.sectionSize / Float(rows)
        // A sample beyond each boundary keeps terrain normals consistent across sections.
        let grid: [[SIMD3<Float>]] = (-1...rows + 1).map { row in
            let z = start + Float(row) * interval
            let cut = route.road(atZ: z)
            return offsets.map { offset in
                let x = cut.center + offset
                return SIMD3<Float>(x, route.ground(x: x, z: z, cut: cut), z)
            }
        }
        var mesh = AlpineMesh()
        mesh.vertices.reserveCapacity((rows + 1) * columns)
        mesh.indices.reserveCapacity(rows * (columns - 1) * 6)
        let terrain = SIMD4<Float>(0.20, 0.30, 0.10, 0)

        for row in 0...rows {
            let line = row + 1
            for column in offsets.indices {
                let slopeX = grid[line][min(columns - 1, column + 1)] - grid[line][max(0, column - 1)]
                let slopeZ = grid[line + 1][column] - grid[line - 1][column]
                let normal = simd_normalize(simd_cross(slopeZ, slopeX))
                mesh.vertices.append(AlpineVertex(position: grid[line][column], normal: normal, paint: terrain))
                if row < rows, column < columns - 1 {
                    let a = UInt32(row * columns + column)
                    let b = a + UInt32(columns)
                    mesh.indices.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1])
                }
            }
        }
        return mesh
    }

    private func road(from start: Double, to end: Double, into mesh: inout AlpineMesh) {
        guard end > start else { return }
        let ramp = SIMD4<Float>(0.155, 0.162, 0.157, 1)
        let shoulder = SIMD4<Float>(0.27, 0.23, 0.17, 5)
        let paint = SIMD4<Float>(0.77, 0.74, 0.64, 4)
        strip(from: start, to: end, left: -3.45, right: 3.45, lift: 0, paint: ramp, into: &mesh)
        strip(from: start, to: end, left: -4.8, right: -3.45, lift: -0.025, paint: shoulder, into: &mesh)
        strip(from: start, to: end, left: 3.45, right: 4.8, lift: -0.025, paint: shoulder, into: &mesh)
        strip(from: start, to: end, left: -3.29, right: -3.24, lift: 0.032, paint: paint, into: &mesh)
        strip(from: start, to: end, left: 3.24, right: 3.29, lift: 0.032, paint: paint, into: &mesh)

        for mark in stride(from: floor(start / 12) * 12, to: end, by: 12) {
            let begin = max(start, mark)
            let finish = min(end, mark + 3.6)
            if finish > begin {
                strip(from: begin, to: finish, left: -0.075, right: 0.075, lift: 0.034, paint: paint, into: &mesh)
            }
        }
        // Own each post by its offset position, which can cross a section or lap seam.
        let z0 = Float(index) * route.sectionSize
        let z1 = Float(index + 1) * route.sectionSize
        for lap in Int(floor((start - 20) / AlpineRoute.length))...Int(floor((end + 20) / AlpineRoute.length)) {
            let shift = Double(lap) * AlpineRoute.length
            let first = ceil(max(0, start - 20 - shift) / 23) * 23
            for local in stride(from: first, to: min(AlpineRoute.length, end + 20 - shift), by: 23) {
                guard !AlpineViaduct.onDeck(local) else { continue }
                let side: Float = Int(local / 23).isMultiple(of: 2) ? 5.4 : -5.4
                var marker = roadPoint(local + shift, lateral: side, lift: 0)
                guard marker.z >= z0 && marker.z < z1 else { continue }
                marker.y = terrainHeight(x: marker.x, z: marker.z, mesh: mesh) - 0.12
                post(at: marker, into: &mesh)
            }
        }
    }

    private func tarn(from start: Float, to end: Float, into mesh: inout AlpineMesh) {
        let water = SIMD4<Float>(0.04, 0.22, 0.23, 6)
        var previous: (left: SIMD3<Float>, right: SIMD3<Float>)?
        for row in 0...40 {
            let z = start + (end - start) * Float(row) / 40
            let cut = route.road(atZ: z)
            let width = route.lakeHalfWidth(at: cut.distance)
            let center = cut.center - AlpineRoute.lakeOffset
            let edge = (left: SIMD3(center - width, AlpineRoute.lakeElevation, z),
                        right: SIMD3(center + width, AlpineRoute.lakeElevation, z))
            if let previous {
                if edge.left != edge.right { mesh.face(previous.left, edge.left, edge.right, paint: water) }
                if previous.left != previous.right { mesh.face(previous.left, edge.right, previous.right, paint: water) }
            }
            previous = edge
        }
    }

    private func strip(from start: Double, to end: Double, left: Float, right: Float,
                       lift: Float, paint: SIMD4<Float>, into mesh: inout AlpineMesh) {
        let steps = max(1, Int(ceil((end - start) / 4)))
        var a = roadPoint(start, lateral: left, lift: lift)
        var b = roadPoint(start, lateral: right, lift: lift)
        for i in 1...steps {
            let at = start + (end - start) * Double(i) / Double(steps)
            let nextA = roadPoint(at, lateral: left, lift: lift)
            let nextB = roadPoint(at, lateral: right, lift: lift)
            mesh.quad(a, nextA, nextB, b, paint: paint)
            a = nextA
            b = nextB
        }
    }

    func roadPoint(_ distance: Double, lateral: Float, lift: Float) -> SIMD3<Float> {
        let point = route.point(at: distance).position
        let tangent = route.direction(at: distance)
        var offset = lateral
        if abs(lateral) == 4.8 {
            let variation = route.noise(Float(AlpineRoute.lapPosition(distance)) / 7, lateral)
            offset = (lateral < 0 ? -1 : 1) * (3.95 + variation * 0.67)
        }
        return point + SIMD3(offset * tangent.z, lift, -offset * tangent.x)
    }

    private func post(at position: SIMD3<Float>, into mesh: inout AlpineMesh) {
        let paint = SIMD4<Float>(0.64, 0.62, 0.52, 4)
        let band = SIMD4<Float>(0.052, 0.063, 0.059, 4)
        let corners: [SIMD3<Float>] = [
            position + SIMD3(-0.10, 0, -0.075), position + SIMD3(0.10, 0, -0.075),
            position + SIMD3(0.10, 0, 0.075), position + SIMD3(-0.10, 0, 0.075)
        ]
        for i in corners.indices {
            let a = corners[i]
            let b = corners[(i + 1) % corners.count]
            mesh.quad(a, b, b + SIMD3(0, 0.69, 0), a + SIMD3(0, 0.69, 0), paint: paint)
            mesh.quad(a + SIMD3(0, 0.69, 0), b + SIMD3(0, 0.69, 0),
                      b + SIMD3(0, 0.84, 0), a + SIMD3(0, 0.84, 0), paint: band)
            mesh.quad(a + SIMD3(0, 0.84, 0), b + SIMD3(0, 0.84, 0),
                      b + SIMD3(0, 0.96, 0), a + SIMD3(0, 0.96, 0), paint: paint)
        }
    }

    private func scenery(from start: Float, to end: Float, crags: [AlpineCrag], into mesh: inout AlpineMesh) {
        let seed = Int32(index * 479)
        if index == 0 {
            for (d, offset, height) in [(33.0, Float(-10.2), Float(13)), (129.0, 12.5, 15.8)] {
                let point = roadPoint(d, lateral: offset, lift: -0.36)
                tree(at: point, height: height, seed: Int32(d), crags: crags, into: &mesh)
            }
            understory(at: 16, lateral: -7.4, plant: .juniper, height: 0.61,
                       seed: 16, crags: crags, into: &mesh)
            understory(at: 42, lateral: -8.8, plant: .rhododendron, height: 0.88,
                       seed: 42, crags: crags, into: &mesh)
        }
        for i in 0..<700 {
            let tag = seed + Int32(i) * 3
            let z = start + (end - start) * route.random(tag, 4)
            let cut = route.road(atZ: z)
            let side: Float = i.isMultiple(of: 2) ? 1 : -1
            let spread = route.random(tag, 5)
            let distance = 15 + 690 * spread * spread
            let x = cut.center + side * distance
            let height = route.ground(x: x, z: z, cut: cut)
            let stand = route.noise(x / 115 + 2, z / 154)
            guard height > AlpineRoute.lakeElevation || distance < 17
                    || route.lakeHalfWidth(at: cut.distance) == 0 || side > 0,
                  height < cut.height + 280, stand > 0.45,
                  route.random(tag, 2) < cut.landscape.forest else { continue }
            let scale = 5.2 + 12.6 * route.random(tag, 6)
            tree(at: SIMD3(x, height, z), height: scale, seed: tag, crags: crags, into: &mesh)
        }

        for i in 0..<15 {
            let tag = seed + Int32(i)
            let z = start + (end - start) * route.random(tag, 8)
            let cut = route.road(atZ: z)
            let side: Float = i.isMultiple(of: 2) ? 1 : -1
            let spread = route.random(tag, 9)
            let x = cut.center + side * (9 + 116 * spread * spread)
            let y = route.ground(x: x, z: z, cut: cut)
            let r = 0.45 + (1.4 + spread * 6) * route.random(tag, 10)
            if AlpineChapel.needsClearing(SIMD3(x,y,z), near: cut.distance, radius: r * 1.3, on: route) { continue }
            rock(at: SIMD3(x, y - r * 0.2, z), radius: r, seed: tag, into: &mesh)
        }

        for i in 0..<620 {
            let tag = seed + Int32(i) * 7
            let z = start + (end - start) * route.random(tag, 21)
            let cut = route.road(atZ: z)
            let side: Float = i.isMultiple(of: 2) ? 1 : -1
            let spread = route.random(tag, 22)
            let offset = 6.2 + 25 * spread * spread
            let patch = route.noise((cut.center + side * offset) / 23, z / 16)
            guard patch > 0.49 else { continue }
            let variation = route.random(tag, 23)
            let shrub = route.random(tag, 28)
            let plant: AlpinePlant = shrub < 0.13
                ? AlpinePlant.shrubs[min(2, Int(route.random(tag, 29) * 3))]
                : .wildflowers
            let size = plant.isShrub ? 0.48 + variation * 0.55 : 0.33 + variation * 0.49
            understory(at: cut.distance, lateral: side * offset, plant: plant, height: size,
                       seed: tag, crags: crags, into: &mesh)
        }
    }

    private func understory(at distance: Double, lateral: Float, plant: AlpinePlant, height: Float,
                             seed: Int32, crags: [AlpineCrag], into mesh: inout AlpineMesh) {
        var base = roadPoint(distance, lateral: lateral, lift: 0)
        let cut = route.road(atZ: base.z)
        base.y = route.ground(x: base.x, z: base.z, cut: cut)
        if route.lakeHalfWidth(at: cut.distance) > 0 && base.y <= AlpineRoute.lakeElevation { return }
        base.y -= 0.09
        foliage(at: base, height: height, plant: plant, seed: seed, crags: crags, into: &mesh)
    }

    private func tree(at base: SIMD3<Float>, height: Float, seed: Int32, crags: [AlpineCrag], into mesh: inout AlpineMesh) {
        let species = route.random(seed, 11)
        let plant: AlpinePlant = species < 0.61 ? .spruce : (species < 0.82 ? .larch : .pine)
        var rooted = base
        rooted.y = terrainHeight(x: base.x, z: base.z, mesh: mesh) - 0.14
        foliage(at: rooted, height: plant == .pine ? height * 0.58 : height,
                plant: plant, seed: seed, crags: crags, into: &mesh)
    }

    // The vertex shader turns each painted plant around its own vertical trunk.
    private func foliage(at base: SIMD3<Float>, height: Float, plant: AlpinePlant, seed: Int32,
                         crags: [AlpineCrag], into mesh: inout AlpineMesh) {
        let cut = route.road(atZ: base.z)
        if abs(base.x - cut.center) < 34 && AlpineViaduct.onDeck(cut.distance) { return }
        let crop = plant.crop
        let atlasAspect: Float = plant.isShrub ? 3 : 1
        let halfWidth = height * atlasAspect * (crop.z - crop.x) / (2 * (crop.w - crop.y))
        if AlpineChapel.needsClearing(base, near: cut.distance, radius: halfWidth, on: route) { return }
        // Test the whole crown because the painted foliage turns to face the camera.
        guard !crags.contains(where: {
            $0.blocksPlant(at: base, radius: halfWidth + 0.25, lapOffset: route.lapOffset)
        }) else { return }
        let tint = 0.78 + route.random(seed, 19) * 0.36
        let material: Float = plant.isShrub ? 11 : 8
        let rect = [SIMD4<Float>(-halfWidth, 0, crop.x, crop.w), SIMD4(-halfWidth, height, crop.x, crop.y),
                    SIMD4(halfWidth, height, crop.z, crop.y), SIMD4(halfWidth, 0, crop.z, crop.w)]
        let first = UInt32(mesh.vertices.count)
        for v in rect {
            mesh.vertices.append(AlpineVertex(position: base, normal: SIMD3(v.x, v.y, 0),
                                               paint: SIMD4(v.z, v.w, tint, material)))
        }
        mesh.indices.append(contentsOf: [first, first+1, first+2, first, first+2, first+3])
    }

    func rock(at base: SIMD3<Float>, radius: Float, seed: Int32, into mesh: inout AlpineMesh) {
        let phase = route.random(seed, 6) * 2 * .pi
        let paint = SIMD4<Float>(0.43, 0.39, 0.32, 3)
        let top = base + SIMD3(radius * 0.26, radius * (0.7 + route.random(seed, 7)), -radius * 0.22)
        let rings: [[SIMD3<Float>]] = [0, 1].map { ring in
            (0..<7).map { index in
                let variation = route.random(seed &+ Int32(index), 15 &+ Int32(ring))
                let a = phase + Float(index) * (2 * .pi / 7) + Float(ring) * 0.15
                let width = radius * (ring == 0 ? 1.05 : 0.67) * (0.75 + 0.4 * variation)
                return base + SIMD3(width * cos(a), Float(ring) * radius * (0.55 + variation * 0.27), width * sin(a))
            }
        }
        for i in rings[0].indices {
            let next = (i + 1) % rings[0].count
            mesh.quad(rings[0][i], rings[1][i], rings[1][next], rings[0][next], paint: paint)
            mesh.face(rings[1][i], top, rings[1][next], paint: paint)
        }
    }
}
