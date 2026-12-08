import XCTest
@testable import ThreeEPlan

final class ElectricalDesignTests: XCTestCase {
    private func fixture() -> (ElectricalDesign, ElectricalPoint, ElectricalPoint, ElectricalRoute) {
        var d = ElectricalDesign()
        let a = ElectricalPoint(code:d.newPointCode(),kind:.panel,layer:.power,position:Vec3(0,0,1),wallId:nil,roomId:nil)
        d.put(a)
        let b = ElectricalPoint(code:d.newPointCode(),kind:.socket,layer:.power,position:Vec3(3,4,0.5),wallId:nil,roomId:nil)
        d.put(b)
        let r = ElectricalRoute(code:d.newRouteCode(),layer:.power,startId:a.id,endId:b.id,waypoints:[Vec2(3,0)],elevation:2.5,diameterMM:20,quantity:2)
        d.put(r)
        return (d,a,b,r)
    }
    func testLengthBendsQuantityAndEndpointEdit() {
        var (d,_,b,r) = fixture()
        XCTAssertEqual(r.length(in:d),10.5,accuracy:1e-9)
        XCTAssertEqual(r.bendCount(in:d),3)
        XCTAssertEqual(d.totalPipeMeters,21,accuracy:1e-9)
        XCTAssertEqual(d.pipeMeters(diameter:20),21,accuracy:1e-9)
        XCTAssertTrue(d.warning(r))
        b.position.z=1.5; d.put(b)
        XCTAssertEqual(r.length(in:d),9.5,accuracy:1e-9)
        XCTAssertEqual(d.points.count,2)
        d.removePoint(b.id)
        XCTAssertTrue(d.routes.isEmpty)
    }
    func testSeparationAndDigits() {
        let (d,a,b,_) = fixture()
        XCTAssertTrue(d.canConnect(a,b,layer:.power))
        XCTAssertFalse(d.canConnect(a,b,layer:.data))
        XCTAssertFalse(d.canConnect(a,a,layer:.power))
        XCTAssertEqual(ElectricalDesign.millimeters("٤١٨٠"),4180)
        XCTAssertEqual(ElectricalDesign.millimeters("۰"),0)
        XCTAssertNil(ElectricalDesign.millimeters("-12"))
        XCTAssertNil(ElectricalDesign.millimeters("1.2"))
    }
    func testPersistenceAndLegacyProject() throws {
        let (d,_,_,_) = fixture()
        let date=Date(timeIntervalSince1970:0)
        var p=Project(id:UUID(),name:"Test",createdAt:date,updatedAt:date,plan:SampleData.plan())
        let legacy=try JSONCoding.encoder.encode(p)
        let legacyProject = try JSONCoding.decoder.decode(Project.self,from:legacy)
        XCTAssertNil(legacyProject.electrical)
        p.electrical=d
        let restored=try JSONCoding.decoder.decode(Project.self,from:JSONCoding.encoder.encode(p))
        XCTAssertEqual(restored.electrical,d)
        XCTAssertEqual(restored.plan,legacyProject.plan)
    }
    func testCSV() {
        var (d,a,_,_) = fixture()
        a.notes="=1+1";d.put(a)
        XCTAssertTrue(d.pointCSV().contains("'=1+1"))
        XCTAssertTrue(d.routeCSV().contains("10.500"))
        XCTAssertTrue(d.quantitiesCSV().contains("21.000"))
    }
}
