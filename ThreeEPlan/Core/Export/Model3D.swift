import Foundation

/// A 3D model made of named parts with colours and details. The same model is shown in the app and written as
/// binary glTF (.glb) and Wavefront OBJ, so what is seen is what is exported. Metres, Z up, floor at z = 0.
struct Model3D {
    struct Material: Equatable {
        var name: String
        var color: DrawingColor
        var opacity: Double = 1
    }

    struct Part {
        /// Name of the part, e.g. "E-12 Double socket"
        var name: String
        /// Collection the part belongs to, e.g. "Walls" or "Electrical/Power"
        var group: String
        var material: Int
        var positions: [Vec3] = []
        /// Triangles: three indices into positions each
        var indices: [Int] = []
        /// Details written with the part (glTF extras, OBJ comments) and shown when it is tapped
        var info: [(String, String)] = []

        init(name: String, group: String, material: Int, info: [(String, String)] = []) {
            self.name = name
            self.group = group
            self.material = material
            self.info = info
        }

        var isEmpty: Bool { indices.isEmpty }
    }

    var name: String
    var materials: [Material] = []
    var parts: [Part] = []
    /// Details of the whole model
    var info: [(String, String)] = []

    init(name: String) {
        self.name = name
    }

    var triangleCount: Int { parts.reduce(0) { $0 + $1.indices.count / 3 } }

    /// Collections in the order they first appear
    var groups: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in parts where !seen.contains(p.group) {
            seen.insert(p.group)
            out.append(p.group)
        }
        return out
    }

    /// The material with this name, added when new
    mutating func material(_ name: String, _ color: DrawingColor, opacity: Double = 1) -> Int {
        if let i = materials.firstIndex(where: { $0.name == name }) { return i }
        materials.append(Material(name: name, color: color, opacity: opacity))
        return materials.count - 1
    }

    mutating func add(_ part: Part) {
        if !part.isEmpty { parts.append(part) }
    }

    var bounds: (min: Vec3, max: Vec3)? {
        var lo = Vec3(Double.infinity, Double.infinity, Double.infinity)
        var hi = Vec3(-Double.infinity, -Double.infinity, -Double.infinity)
        for part in parts {
            for p in part.positions {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
        }
        return lo.x <= hi.x ? (lo, hi) : nil
    }
}

// MARK: - Shapes

private func cross3(_ a: Vec3, _ b: Vec3) -> Vec3 {
    Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

private func unit3(_ v: Vec3) -> Vec3 {
    let l = v.length
    return l > 0 ? v * (1 / l) : v
}

extension Model3D.Part {
    private static let boxFaces: [[Int]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]

    /// Eight corners: 0-3 one end, 4-7 the other, in the same turning order
    mutating func addBox(corners: [Vec3]) {
        guard corners.count == 8 else { return }
        let base = positions.count
        positions += corners
        for f in Self.boxFaces {
            indices += [base + f[0], base + f[1], base + f[2], base + f[0], base + f[2], base + f[3]]
        }
    }

    /// Box with x along `yaw` (radians), y across and z up
    mutating func addBox(center: Vec3, size: Vec3, yaw: Double) {
        guard size.x > 0, size.y > 0, size.z > 0 else { return }
        addBox(corners: WhiteboxBox(name: "", ownerId: "", center: center, size: size, yaw: yaw).corners())
    }

    /// A wall-like block over the plan segment a–b: `thickness` across it, from height z0 to z1, lengthened by `extend` at both ends
    mutating func addBeam(_ a: Vec2, _ b: Vec2, thickness: Double, z0: Double, z1: Double, extend: Double = 0) {
        let d = b - a
        let length = d.length
        guard length > 1e-9, z1 > z0, thickness > 0 else { return }
        let mid = (a + b) * 0.5
        addBox(center: Vec3(mid.x, mid.y, (z0 + z1) / 2), size: Vec3(length + 2 * extend, thickness, z1 - z0),
               yaw: atan2(d.y, d.x))
    }

    /// A square tube of side `width` from a to b, lengthened by half its width at each end so bends close
    mutating func addTube(_ a: Vec3, _ b: Vec3, width: Double) {
        let d = b - a
        let length = d.length
        guard length > 1e-9, width > 0 else { return }
        let u = d * (1 / length)
        let reference = abs(u.z) < 0.9 ? Vec3(0, 0, 1) : Vec3(1, 0, 0)
        let v = unit3(cross3(u, reference))
        let w = cross3(u, v)
        let h = width / 2
        let start = a - u * h
        let end = b + u * h
        var corners: [Vec3] = []
        for p in [start, end] {
            for (dv, dw) in [(-h, -h), (h, -h), (h, h), (-h, h)] {
                corners.append(p + v * dv + w * dw)
            }
        }
        addBox(corners: corners)
    }

    /// A plan outline pushed up from z0 to z1: slabs, columns and closed shapes
    mutating func addPrism(_ polygon: [Vec2], z0: Double, z1: Double) {
        var poly = polygon
        if poly.count > 3, let f = poly.first, let l = poly.last, (f - l).length < 1e-9 { poly.removeLast() }
        guard poly.count >= 3, z1 > z0 else { return }
        let triangles = Geo.triangulate(poly)
        let n = poly.count
        let base = positions.count
        positions += poly.map { Vec3($0.x, $0.y, z0) }
        positions += poly.map { Vec3($0.x, $0.y, z1) }
        for t in triangles where t.count == 3 {
            indices += [base + t[2], base + t[1], base + t[0]]
            indices += [base + n + t[0], base + n + t[1], base + n + t[2]]
        }
        for i in 0..<n {
            let j = (i + 1) % n
            indices += [base + i, base + j, base + n + j, base + i, base + n + j, base + n + i]
        }
    }

    /// A flat strip `width` wide lying at height z: plan lines on the floor
    mutating func addStrip(_ a: Vec2, _ b: Vec2, width: Double, z: Double) {
        let d = b - a
        let length = d.length
        guard length > 1e-9, width > 0 else { return }
        let side = d.perpendicular * (width / 2 / length)
        let base = positions.count
        positions += [a - side, b - side, b + side, a + side].map { Vec3($0.x, $0.y, z) }
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }
}

// MARK: - Files

extension Model3D {
    /// Names safe for OBJ and for programs that split names at spaces
    static func safeName(_ text: String) -> String {
        let cleaned = text.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." { return ch }
            return "_"
        }
        let out = String(cleaned)
        return out.isEmpty ? "_" : out
    }

    /// Binary glTF: one node per part inside one node per collection, each with its details as extras.
    /// glTF is Y up, so points are written as (x, z, -y).
    func glb(stamp: ExportStamp? = nil) -> Data {
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var meshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        var groupChildren: [String: [Int]] = [:]

        func align4() { while bin.count % 4 != 0 { bin.append(0) } }

        for part in parts where !part.isEmpty {
            var floats: [Float] = []
            floats.reserveCapacity(part.positions.count * 3)
            var lo: [Float] = [.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude]
            var hi: [Float] = [-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude]
            for p in part.positions {
                let v: [Float] = [Float(p.x), Float(p.z), Float(-p.y)]
                for k in 0..<3 {
                    lo[k] = min(lo[k], v[k])
                    hi[k] = max(hi[k], v[k])
                }
                floats += v
            }
            align4()
            let positionOffset = bin.count
            floats.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) }
            bufferViews.append(["buffer": 0, "byteOffset": positionOffset, "byteLength": floats.count * 4, "target": 34962])
            accessors.append(["bufferView": bufferViews.count - 1, "componentType": 5126, "count": part.positions.count,
                              "type": "VEC3", "min": lo.map { Double($0) }, "max": hi.map { Double($0) }])
            let positionAccessor = accessors.count - 1

            let indices: [UInt32] = part.indices.map { UInt32($0) }
            align4()
            let indexOffset = bin.count
            indices.withUnsafeBufferPointer { bin.append(Data(buffer: $0)) }
            bufferViews.append(["buffer": 0, "byteOffset": indexOffset, "byteLength": indices.count * 4, "target": 34963])
            accessors.append(["bufferView": bufferViews.count - 1, "componentType": 5125, "count": indices.count, "type": "SCALAR"])

            let primitive: [String: Any] = ["attributes": ["POSITION": positionAccessor], "indices": accessors.count - 1,
                                            "material": part.material]
            meshes.append(["name": part.name, "primitives": [primitive]])
            var extras: [String: String] = ["collection": part.group]
            for (key, value) in part.info { extras[key] = value }
            nodes.append(["name": part.name, "mesh": meshes.count - 1, "extras": extras])
            groupChildren[part.group, default: []].append(nodes.count - 1)
        }
        align4()

        var roots: [Int] = []
        for group in groups {
            guard let children = groupChildren[group] else { continue }
            nodes.append(["name": group, "children": children])
            roots.append(nodes.count - 1)
        }

        let gltfMaterials: [[String: Any]] = materials.map { m in
            var out: [String: Any] = [
                "name": m.name, "doubleSided": true,
                "pbrMetallicRoughness": ["baseColorFactor": [m.color.r, m.color.g, m.color.b, m.opacity],
                                         "metallicFactor": 0.0, "roughnessFactor": 0.8] as [String: Any],
            ]
            if m.opacity < 0.999 { out["alphaMode"] = "BLEND" }
            return out
        }
        var assetExtras: [String: String] = stamp?.info ?? [:]
        for (key, value) in info { assetExtras[key] = value }
        let json: [String: Any] = [
            "asset": ["version": "2.0", "generator": stamp?.appLine ?? "3Eplan", "copyright": "3Eplan · " + (stamp?.projectName ?? name),
                      "extras": assetExtras] as [String: Any],
            "scene": 0,
            "scenes": [["name": name, "nodes": roots]],
            "nodes": nodes,
            "meshes": meshes,
            "materials": gltfMaterials,
            "accessors": accessors,
            "bufferViews": bufferViews,
            "buffers": [["byteLength": bin.count]],
        ]
        var jsonData = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data("{}".utf8)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }

        var out = Data()
        func u32(_ value: UInt32) {
            var x = value.littleEndian
            withUnsafeBytes(of: &x) { out.append(contentsOf: $0) }
        }
        u32(0x4654_6C67)
        u32(2)
        u32(UInt32(12 + 8 + jsonData.count + 8 + bin.count))
        u32(UInt32(jsonData.count))
        u32(0x4E4F_534A)
        out.append(jsonData)
        u32(UInt32(bin.count))
        u32(0x004E_4942)
        out.append(bin)
        return out
    }

    /// Wavefront OBJ and its material file. Collections become groups (g), parts objects (o), and each part's details are
    /// written above it as comments. Written Y up (x, z, -y) like the whitebox OBJ.
    func obj(materialFile: String, stamp: ExportStamp? = nil) -> (obj: String, mtl: String) {
        let header = (stamp?.commentLines ?? []).map { "# " + $0 + "\n" }.joined()
        var out = "# 3Eplan 3D model — \(name)\n" + header + "# Units: metres. Written Y-up (x, z, -y)\n"
        for (key, value) in info { out += "# \(key): \(value)\n" }
        out += "mtllib \(materialFile)\n"
        var written = 0
        for group in groups {
            out += "g \(Self.safeName(group))\n"
            for part in parts where part.group == group && !part.isEmpty {
                out += "o \(Self.safeName(part.name))\n"
                for (key, value) in part.info {
                    out += "# \(key): \(value.replacingOccurrences(of: "\n", with: " "))\n"
                }
                out += "usemtl \(Self.safeName(materials[part.material].name))\n"
                for p in part.positions {
                    out += String(format: "v %.4f %.4f %.4f\n", p.x, p.z, -p.y)
                }
                var k = 0
                while k + 2 < part.indices.count {
                    out += "f \(written + part.indices[k] + 1) \(written + part.indices[k + 1] + 1) \(written + part.indices[k + 2] + 1)\n"
                    k += 3
                }
                written += part.positions.count
            }
        }
        var mtl = "# 3Eplan 3D model materials\n" + header
        for m in materials {
            mtl += "newmtl \(Self.safeName(m.name))\n"
            mtl += String(format: "Kd %.3f %.3f %.3f\n", m.color.r, m.color.g, m.color.b)
            mtl += String(format: "d %.3f\n", m.opacity)
            mtl += "illum 1\n"
        }
        return (out, mtl)
    }
}
