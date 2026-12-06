import XCTest
import simd
@testable import IntervalRoomUI

final class AlpineLoopTests: XCTestCase {
    func testSpeedAndOvershootCarryAcrossLaps() throws {
        let target = try XCTUnwrap(AlpineTravel.estimate(watts: 100, cadence: 80))
        var ride = AlpineTravel()
        ride.advance(for: 3750, toward: target)
        XCTAssertLessThan(ride.distance, AlpineRoute.length)
        let before = ride.distance
        ride.advance(for: 2, toward: target)
        XCTAssertEqual(ride.speed, target, accuracy: 0.00001)
        XCTAssertEqual(AlpineRoute.lapPosition(ride.distance), before + 2 * target - AlpineRoute.length, accuracy: 0.00001)
        let beyondStart = ride.distance
        ride.advance(for: 120, toward: nil)
        XCTAssertEqual(ride.distance, beyondStart)
        ride.advance(for: 7502, toward: target)
        XCTAssertGreaterThan(ride.distance, 3 * AlpineRoute.length)
        XCTAssertEqual(ride.speed, target, accuracy: 0.00001)
    }

    func testRoadAndTerrainJoinAtTheOpening() {
        let route = AlpineRoute()
        for distance in [-30.0, -0.25, 0, 0.25, 13370, 23999] {
            let repeated = route.point(at: distance + AlpineRoute.length).position - route.lapOffset
            XCTAssertLessThan(simd_distance(route.point(at: distance).position, repeated), 0.005)
        }
        XCTAssertGreaterThan(simd_dot(route.direction(at: -1), route.direction(at: 1)), 0.999)
        for x: Float in [-1200, -180, 0, 220, 2500] {
            let end = route.lapOffset
            let past = route.ground(x: x + end.x, z: end.z - 0.01, cut: route.road(atZ: end.z - 0.01))
            let start = route.ground(x: x, z: 0, cut: route.road(atZ: 0))
            XCTAssertEqual(past, start, accuracy: 0.2)
        }
    }

    func testRoadsideCliffsKeepFoliageClearOnTheFullLoop() throws {
        let route = AlpineRoute()
        let crags = AlpineCrag.layout(on: route)
        let opening = try XCTUnwrap(crags.first)
        let section = AlpineSection(route: route, index: 0)
        let oldPine = section.roadPoint(47, lateral: 10.2, lift: -0.36)
        for lap: Float in [-1, 0, 1] {
            XCTAssertTrue(opening.blocksPlant(at: oldPine + lap * route.lapOffset, radius: 7, lapOffset: route.lapOffset))
        }
        let clearing = section.roadPoint(33, lateral: -10.2, lift: -0.36)
        XCTAssertFalse(opening.blocksPlant(at: clearing, radius: 7, lapOffset: route.lapOffset))

        for index in 0..<AlpineRoute.sectionCount {
            let section = AlpineSection(route: route, index: index)
            let mesh = section.mesh(crags: crags)
            let plants = mesh.vertices.filter {
                ($0.paint.w == 8 || $0.paint.w == 11) && $0.normal.x < 0 && $0.normal.y > 0
            }
            // Probe the indexed terrain independently of the placement calculation.
            let terrain = mesh.vertices.prefix { $0.paint.w == 0 }
            let columns = terrain.prefix { $0.position.z == terrain[0].position.z }.count
            for tree in plants where tree.paint.w == 8 && tree.normal.y > 2 {
                let root = tree.position
                let row = min(terrain.count / columns - 2, max(0, Int((root.z - terrain[0].position.z)
                    / (terrain[columns].position.z - terrain[0].position.z))))
                var surface: Float?
                for r in max(0,row-1)...min(terrain.count / columns - 2,row+1) where surface == nil {
                    let start = r * (columns - 1) * 6
                    for i in stride(from: start, to: start + (columns - 1) * 6, by: 3) {
                        let a = terrain[Int(mesh.indices[i])].position
                        let b = terrain[Int(mesh.indices[i+1])].position - a
                        let c = terrain[Int(mesh.indices[i+2])].position - a
                        let d = root - a
                        let det = b.x*c.z - c.x*b.z
                        let u = (d.x*c.z - c.x*d.z) / det
                        let v = (b.x*d.z - d.x*b.z) / det
                        if u >= -0.00001 && v >= -0.00001 && u+v <= 1.00001 {
                            surface = a.y + u*b.y + v*c.y
                            break
                        }
                    }
                }
                XCTAssertEqual(root.y + 0.14, try XCTUnwrap(surface), accuracy: 0.012)
            }
            let flowers = plants.filter {
                $0.paint.w == 8 && $0.paint.x == AlpinePlant.wildflowers.crop.x
                    && $0.paint.y == AlpinePlant.wildflowers.crop.y
            }
            XCTAssertFalse(flowers.isEmpty, "Expected wildflowers in section \(index)")
            XCTAssertFalse(flowers.contains { !(Float(0.33)...0.83).contains($0.normal.y) })
            XCTAssertFalse(plants.filter { $0.paint.w == 11 }.isEmpty, "Expected shrubs in section \(index)")
            XCTAssertFalse(plants.contains { plant in
                crags.contains {
                    $0.blocksPlant(at: plant.position, radius: abs(plant.normal.x), lapOffset: route.lapOffset)
                }
            }, "Found foliage touching an outcrop in section \(index)")
        }
    }
}
