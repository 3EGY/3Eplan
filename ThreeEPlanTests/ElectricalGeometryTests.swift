import XCTest
@testable import ThreeEPlan

final class ElectricalGeometryTests: XCTestCase {
    func testGridAndOrthogonalPath() {
        let p = ElectricalGeometry.grid(Vec2(-0.126,1.226),step:0.05)
        XCTAssertEqual(p.x,-0.15,accuracy:1e-8)
        XCTAssertEqual(p.y,1.25,accuracy:1e-8)
        let path = ElectricalGeometry.path([Vec2(0,0),Vec2(3,4),Vec2(-1,2)],orthogonal:true)
        XCTAssertEqual(path.first,Vec2(0,0))
        XCTAssertEqual(path.last,Vec2(-1,2))
        XCTAssertTrue(zip(path,path.dropFirst()).allSatisfy { a,b in abs(a.x-b.x)<1e-8 || abs(a.y-b.y)<1e-8 })
    }
    func testRotatedWallProjection() {
        let w = FloorPlanData.Wall(id:"w",roomIds:[],start:Vec2(0,0),end:Vec2(3,4),length:5,height:3,thickness:0.2,outward:Vec2(-0.8,0.6),measuredLength:nil,isCurved:false)
        let p = ElectricalGeometry.project(Vec2(1.4,2),onto:w,step:0.5)
        XCTAssertEqual(p.x,1.5,accuracy:1e-8)
        XCTAssertEqual(p.y,2,accuracy:1e-8)
        XCTAssertEqual(ElectricalGeometry.project(Vec2(8,9),onto:w),w.end)
    }
}
