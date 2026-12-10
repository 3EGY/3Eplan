import Foundation

/// Whitebox → Wavefront OBJ.
/// Written Y up as is customary for OBJ (x, z, -y); Blender's default import settings (forward -Z, up Y) restore Z up,
/// so imported coordinates match scene.json exactly.
enum OBJExporter {
    static func export(_ plan: FloorPlanData, whitebox wb: Whitebox, stamp: ExportStamp? = nil) -> (obj: String, mtl: String) {
        let stamp = stamp ?? ExportStamp(plan: plan)
        let header = stamp.commentLines.map { "# " + $0 + "\n" }.joined()
        var out = "# 3Eplan whitebox — \(plan.meta.projectName)\n" + header
            + "# Units: meters. Written Y-up; Blender's default OBJ import restores the Z-up coordinates of scene.json\n"
        out += "mtllib whitebox.mtl\n"
        var vertexCount = 0

        func v(_ p: Vec3) -> String { String(format: "v %.4f %.4f %.4f\n", p.x, p.z, -p.y) }

        func writeBox(_ box: WhiteboxBox, material: String) {
            out += "o \(box.name)\nusemtl \(material)\n"
            for c in box.corners() { out += v(c) }
            let b = vertexCount + 1
            for f in [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] {
                out += "f " + f.map { String(b + $0) }.joined(separator: " ") + "\n"
            }
            vertexCount += 8
        }

        func writeSlab(_ slab: WhiteboxSlab, material: String, facingUp: Bool) {
            out += "o \(slab.name)\nusemtl \(material)\n"
            for p in slab.polygon { out += v(Vec3(p.x, p.y, slab.z)) }
            let b = vertexCount + 1
            for tri in Geo.triangulate(slab.polygon) {
                let ordered = facingUp ? tri : tri.reversed()
                out += "f " + ordered.map { String(b + $0) }.joined(separator: " ") + "\n"
            }
            vertexCount += slab.polygon.count
        }

        for box in wb.walls { writeBox(box, material: "Wall") }
        for slab in wb.floors { writeSlab(slab, material: "Floor", facingUp: true) }
        for slab in wb.ceilings { writeSlab(slab, material: "Ceiling", facingUp: false) }
        for box in wb.columns { writeBox(box, material: "Wall") }
        for box in wb.stairs { writeBox(box, material: "Floor") }

        let mtl = "# 3Eplan whitebox material\n" + header + """
        newmtl Wall
        Kd 0.95 0.95 0.95
        newmtl Floor
        Kd 0.80 0.80 0.80
        newmtl Ceiling
        Kd 0.98 0.98 0.98
        
        """
        return (out, mtl)
    }
}
