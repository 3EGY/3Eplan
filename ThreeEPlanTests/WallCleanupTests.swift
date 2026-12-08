import XCTest
@testable import ThreeEPlan

final class WallCleanupTests: XCTestCase {
    private func wall(_ id: String, _ a: Vec2, _ b: Vec2, h: Double = 2.7) -> FloorPlanData.Wall {
        .init(id: id, roomIds: ["R1"], start: a, end: b, length: 0, height: h, thickness: 0.12,
              outward: Vec2(0, 0), measuredLength: nil, isCurved: false)
    }

    private func plan(walls: [FloorPlanData.Wall], openings: [FloorPlanData.Opening] = []) -> FloorPlanData {
        var p = FloorPlanData(schemaVersion: 1, meta: .make(projectName: "test"),
                              rooms: [.init(id: "R1", name: "R", category: "x",
                                            floorPolygon: [Vec2(0, 0), Vec2(6, 0), Vec2(6, 4), Vec2(0, 4)], height: 2.7, area: 0)],
                              walls: walls, openings: openings, fixtures: [], annotations: [])
        p.recomputeDerived()
        return p
    }

    private func angleOK(_ w: FloorPlanData.Wall) -> Bool {
        let a = atan2(w.end.y - w.start.y, w.end.x - w.start.x)
        let r = a.truncatingRemainder(dividingBy: .pi / 2)
        return min(abs(r), abs(abs(r) - .pi / 2)) < 0.001
    }

    /// 6×4 room: south wall split in two (to merge), a 1 cm noise segment in the east wall (to remove), north wall skewed 3° (to straighten), a freestanding column in the middle
    func testStraightenMergeNoiseAndFreestanding() {
        let tilt = tan(3.0 * .pi / 180) * 6
        var p = plan(walls: [
            wall("S1", Vec2(0, 0), Vec2(2.5, 0)), wall("S2", Vec2(2.5, 0), Vec2(6, 0)),
            wall("E1", Vec2(6, 0), Vec2(6, 2)), wall("EN", Vec2(6, 2), Vec2(6.005, 2.008)), wall("E2", Vec2(6.005, 2.008), Vec2(6, 4)),
            wall("N", Vec2(6, 4), Vec2(0, 4 + tilt)), wall("W", Vec2(0, 4 + tilt), Vec2(0, 0)),
            wall("C1", Vec2(3, 2), Vec2(3.5, 2)), wall("C2", Vec2(3.5, 2), Vec2(3.5, 2.5)),
            wall("C3", Vec2(3.5, 2.5), Vec2(3, 2.5)), wall("C4", Vec2(3, 2.5), Vec2(3, 2)),
        ], openings: [.init(id: "D1", kind: .door, wallId: "S2", centerOffset: 1.0, width: 0.9, height: 2.1, sillHeight: 0, isOpen: nil)])

        let r = WallCleanup.run(&p)
        XCTAssertEqual(r.removed, 1)
        XCTAssertEqual(r.merged, 2)
        XCTAssertEqual(r.freestanding, 1)
        XCTAssertEqual(r.pilasters, 0, "A freestanding column must not also count as a pilaster")
        XCTAssertEqual(p.walls.count, 8)
        XCTAssertTrue(p.walls.allSatisfy(angleOK), "All walls should be straightened")
        // The door stays where it was (x = 3.5)
        let d = p.openings[0]
        let w = p.wall(d.wallId)!
        XCTAssertEqual((w.start + w.direction * d.centerOffset).x, 3.5, accuracy: 0.01)
    }

    /// A 600×300 column sticks out of the wall; one of its faces was scanned 20° off
    func testPilasterWithCrookedSide() {
        let skew = tan(20.0 * .pi / 180) * 0.3
        var p = plan(walls: [
            wall("A", Vec2(0, 0), Vec2(2, 0)),
            wall("S1", Vec2(2, 0), Vec2(2, 0.3)),
            wall("F", Vec2(2, 0.3), Vec2(2.6, 0.3)),
            wall("S2", Vec2(2.6, 0.3), Vec2(2.6 + skew, 0)),
            wall("B", Vec2(2.6 + skew, 0), Vec2(6, 0)),
            wall("E", Vec2(6, 0), Vec2(6, 4)), wall("N", Vec2(6, 4), Vec2(0, 4)), wall("W", Vec2(0, 4), Vec2(0, 0)),
        ])
        let r = WallCleanup.run(&p)
        XCTAssertEqual(r.pilasters, 1)
        XCTAssertEqual(r.removed, 0, "Column faces must not be removed as noise")
        XCTAssertTrue(p.walls.allSatisfy(angleOK))
        let c = p.columns[0]
        XCTAssertEqual(c.kind, .pilaster)
        // The skewed face is straightened about its midpoint, halving the error: a 20° skew over 30 cm shifts the width by about 5 cm
        XCTAssertEqual(c.width, 0.6, accuracy: 0.06)
        XCTAssertEqual(c.depth, 0.3, accuracy: 0.03)
        XCTAssertEqual(Set(c.wallIds), ["S1", "F", "S2"])
    }

    func testCleanupIsIdempotent() {
        var p = SampleData.plan()
        WallCleanup.run(&p)
        let once = p
        let r = WallCleanup.run(&p)
        XCTAssertEqual(r.snapped, 0)
        XCTAssertEqual(p.walls.count, once.walls.count)
        for (a, b) in zip(p.walls, once.walls) {
            XCTAssertLessThan((a.start - b.start).length, 1e-9)
            XCTAssertLessThan((a.end - b.end).length, 1e-9)
        }
    }

    func testManualColumnBecomesGeometry() {
        let p = SampleData.plan()
        let wb = WhiteboxBuilder.build(p)
        XCTAssertEqual(wb.columns.count, p.columns.filter { $0.wallIds.isEmpty }.count)
        XCTAssertFalse(wb.columns.isEmpty)
    }

    func testGLBIsValid() throws {
        let p = SampleData.plan()
        let glb = GLBExporter.export(p, whitebox: WhiteboxBuilder.build(p))
        XCTAssertEqual(String(data: glb.prefix(4), encoding: .ascii), "glTF")
        XCTAssertEqual(glb.count % 4, 0)
        let jsonLength = Int(glb.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: UInt32.self) })
        let json = try JSONSerialization.jsonObject(with: glb.subdata(in: 20..<(20 + jsonLength))) as? [String: Any]
        XCTAssertNotNil(json?["meshes"])
    }
}
