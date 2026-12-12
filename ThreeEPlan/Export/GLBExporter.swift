import Foundation

/// Whitebox → binary glTF (.glb). Web viewers and most AI 3D tools accept this format.
/// glTF is Y up in metres, so coordinates are written as (x, z, -y); no normals are written, viewers compute flat shading.
enum GLBExporter {
    private struct MeshData {
        var name: String
        var material: Int
        var positions: [Float] = []
        var indices: [UInt32] = []
    }

    static func export(_ plan: FloorPlanData, whitebox wb: Whitebox, stamp: ExportStamp? = nil) -> Data {
        let stamp = stamp ?? ExportStamp(plan: plan)
        var meshes: [MeshData] = []
        let boxFaces: [[Int]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]

        func push(_ p: Vec3, into m: inout MeshData) {
            m.positions += [Float(p.x), Float(p.z), Float(-p.y)]
        }
        func box(_ b: WhiteboxBox, material: Int) -> MeshData {
            var m = MeshData(name: b.name, material: material)
            b.corners().forEach { push($0, into: &m) }
            for f in boxFaces {
                m.indices += [f[0], f[1], f[2], f[0], f[2], f[3]].map(UInt32.init)
            }
            return m
        }
        func slab(_ s: WhiteboxSlab, material: Int, up: Bool) -> MeshData {
            var m = MeshData(name: s.name, material: material)
            s.polygon.forEach { push(Vec3($0.x, $0.y, s.z), into: &m) }
            for t in Geo.triangulate(s.polygon) {
                m.indices += (up ? t : t.reversed()).map(UInt32.init)
            }
            return m
        }

        meshes += wb.walls.map { box($0, material: 0) }
        meshes += wb.columns.map { box($0, material: 0) }
        meshes += wb.stairs.map { box($0, material: 1) }
        meshes += wb.floors.map { slab($0, material: 1, up: true) }
        meshes += wb.ceilings.map { slab($0, material: 2, up: false) }
        meshes.removeAll { $0.indices.isEmpty }

        // All data goes into one buffer: one vertex range and one index range per mesh
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var gltfMeshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []

        func align4() { while bin.count % 4 != 0 { bin.append(0) } }

        for (i, m) in meshes.enumerated() {
            align4()
            let posOffset = bin.count
            m.positions.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) }
            bufferViews.append(["buffer": 0, "byteOffset": posOffset, "byteLength": m.positions.count * 4, "target": 34962])
            var mn = [Float](repeating: .greatestFiniteMagnitude, count: 3), mx = [Float](repeating: -.greatestFiniteMagnitude, count: 3)
            for v in 0..<(m.positions.count / 3) {
                for k in 0..<3 {
                    mn[k] = min(mn[k], m.positions[v * 3 + k])
                    mx[k] = max(mx[k], m.positions[v * 3 + k])
                }
            }
            accessors.append(["bufferView": bufferViews.count - 1, "componentType": 5126, "count": m.positions.count / 3,
                              "type": "VEC3", "min": mn, "max": mx])
            let posAccessor = accessors.count - 1

            align4()
            let idxOffset = bin.count
            m.indices.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) }
            bufferViews.append(["buffer": 0, "byteOffset": idxOffset, "byteLength": m.indices.count * 4, "target": 34963])
            accessors.append(["bufferView": bufferViews.count - 1, "componentType": 5125, "count": m.indices.count, "type": "SCALAR"])

            gltfMeshes.append(["name": m.name, "primitives": [["attributes": ["POSITION": posAccessor],
                                                              "indices": accessors.count - 1, "material": m.material]]])
            nodes.append(["name": m.name, "mesh": i])
        }
        align4()

        func mat(_ name: String, _ c: Double) -> [String: Any] {
            ["name": name, "doubleSided": true,
             "pbrMetallicRoughness": ["baseColorFactor": [c, c, c, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.85]]
        }
        let json: [String: Any] = [
            "asset": ["version": "2.0", "generator": stamp.appLine, "copyright": "3Eplan · " + stamp.projectName,
                      "extras": stamp.info] as [String: Any],
            "scene": 0,
            "scenes": [["name": plan.meta.projectName, "nodes": Array(nodes.indices)]],
            "nodes": nodes,
            "meshes": gltfMeshes,
            "materials": [mat("Wall", 0.95), mat("Floor", 0.8), mat("Ceiling", 0.98)],
            "accessors": accessors,
            "bufferViews": bufferViews,
            "buffers": [["byteLength": bin.count]],
        ]

        var jsonData = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data("{}".utf8)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }

        var out = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        u32(0x4654_6C67)                                   // "glTF"
        u32(2)
        u32(UInt32(12 + 8 + jsonData.count + 8 + bin.count))
        u32(UInt32(jsonData.count)); u32(0x4E4F_534A)       // JSON
        out.append(jsonData)
        u32(UInt32(bin.count)); u32(0x004E_4942)            // BIN
        out.append(bin)
        return out
    }
}
