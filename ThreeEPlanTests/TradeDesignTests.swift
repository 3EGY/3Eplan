import XCTest
@testable import ThreeEPlan

final class TradeDesignTests: XCTestCase {
    private func fixture() -> (TradeDesign, PlanItem, PlanItem, TradeRoute) {
        var d = TradeDesign()
        let a = PlanItem(code: d.newCode(for: .electrical), typeId: "el.db", position: Vec3(0, 0, 1))
        d.put(a)
        let b = PlanItem(code: d.newCode(for: .electrical), typeId: "el.so1", position: Vec3(3, 4, 0.5))
        d.put(b)
        let r = TradeRoute(code: d.newRouteCode(for: .power), layer: .power, startId: a.id, endId: b.id,
                           waypoints: [Vec2(3, 0)], elevation: 2.5, diameterMM: 20, quantity: 2)
        d.put(r)
        return (d, a, b, r)
    }

    func testRouteLengthBendsAndRemoval() {
        var (d, _, b, r) = fixture()
        XCTAssertEqual(r.length(in: d), 10.5, accuracy: 1e-9)
        XCTAssertEqual(r.bendCount(in: d), 3)
        XCTAssertEqual(d.totalPipeMeters, 21, accuracy: 1e-9)
        XCTAssertEqual(d.pipeMeters(diameter: 20), 21, accuracy: 1e-9)
        XCTAssertTrue(d.warning(r))
        b.position.z = 1.5
        d.put(b)
        XCTAssertEqual(r.length(in: d), 9.5, accuracy: 1e-9)
        d.removeItem(b.id)
        XCTAssertTrue(d.routes.isEmpty)
        XCTAssertEqual(d.items.count, 1)
    }

    func testCodesAndConnections() {
        let (d, a, b, _) = fixture()
        XCTAssertEqual(a.code, "E-001")
        XCTAssertEqual(b.code, "E-002")
        XCTAssertTrue(d.canConnect(a, b, layer: .power))
        XCTAssertFalse(d.canConnect(a, b, layer: .data))
        XCTAssertFalse(d.canConnect(a, a, layer: .power))
        XCTAssertEqual(TradeDesign.millimeters("٤١٨٠"), 4180)
        XCTAssertNil(TradeDesign.millimeters("-12"))
        XCTAssertEqual(parseCentimeters("١٢٠") ?? 0, 1.2, accuracy: 1e-9)
    }

    func testProjectRoundTripKeepsDesign() throws {
        let plan = SampleData.plan()
        let design = SampleData.design(for: plan)
        let date = Date(timeIntervalSince1970: 0)
        let p = Project(id: UUID(), name: "Test", createdAt: date, updatedAt: date, plan: plan, design: design,
                        spatial: SpatialAnchor(floorY: -1.2, worldMapFile: "worldmap.arexperience"))
        let restored = try JSONCoding.decoder.decode(Project.self, from: JSONCoding.encoder.encode(p))
        XCTAssertEqual(restored.design, design)
        XCTAssertEqual(restored.spatial, p.spatial)
    }

    func testSampleDesignFollowsRules() {
        let plan = SampleData.plan()
        let d = SampleData.design(for: plan)
        XCTAssertEqual(Set(d.items.map(\.code)).count, d.items.count, "codes are unique")
        for trade in [Trade.electrical, .plumbing, .carpentry, .furniture] {
            XCTAssertFalse(d.items(for: trade).isEmpty, "\(trade) has elements")
        }
        XCTAssertEqual(d.finishes.count, 3)
        // The proposed living-room switch is at the standard height, 20 cm beside door D1
        let sw = d.items.first { $0.typeId == "el.sw2" }
        XCTAssertEqual(sw?.position.z ?? 0, 1.2, accuracy: 1e-9)
        if let sw, let wall = plan.wall("W02"), let door = plan.opening("D1") {
            let x = PlacementEngine.offset(of: sw.position.xy, on: wall)
            let edge = min(abs(x - (door.centerOffset - door.width / 2)), abs(x - (door.centerOffset + door.width / 2)))
            XCTAssertEqual(edge, 0.2, accuracy: 1e-6)
        }
    }

    func testCSVGuardsFormulas() {
        var (d, a, _, _) = fixture()
        a.notes = "=1+1"
        d.put(a)
        XCTAssertTrue(d.itemCSV(plan: SampleData.plan()).contains("'=1+1"))
        XCTAssertTrue(d.routeCSV().contains("10.500"))
    }

    func testWorkbookIsAZipWithSheets() throws {
        let plan = SampleData.plan()
        let data = TakeoffWorkbook.data(plan: plan, design: SampleData.design(for: plan), settings: TradeSettings(),
                                     stamp: ExportStamp(projectName: "T & <T>", projectCreatedAt: Date()))
        XCTAssertEqual(Array(data.prefix(2)), [0x50, 0x4B])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(text.contains("T &amp; &lt;T&gt;"))
        XCTAssertEqual(XLSXWriter.column(0), "A")
        XCTAssertEqual(XLSXWriter.column(27), "AB")
        XCTAssertEqual(XLSXWriter.sheetName("a/b:c?"), "abc")
    }
}
