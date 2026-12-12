import FoundationEssentials
import WASILibc

// Exported files and project packages

extension Bridge {
    private struct Opened: Encodable { var project: Project; var files: [String] }

    static func registerFiles(_ t: inout [String: Handler]) {
        t["export.dxf"] = { _ in
            .bytes(try DXFExport.data(PlanDrawing.build(plan: Session.exportPlan, design: Session.design, stamp: Session.stamp)))
        }
        // The building with every element and run. ":view" leaves the stamp out (for the 3D view on the page)
        t["export.glb"] = { _ in
            let stamp: ExportStamp? = argument == "view" ? nil : Session.stamp
            return .bytes(Model3D.project(Session.exportPlan, design: Session.design, stamp: stamp).glb(stamp: stamp))
        }
        t["export.obj"] = { _ in
            let stamp = Session.stamp
            let model = Model3D.project(Session.exportPlan, design: Session.design, stamp: stamp)
            let files = model.obj(materialFile: stamp.fileBase + "_3D.mtl", stamp: stamp)
            return try json(["obj": files.obj, "mtl": files.mtl])
        }
        t["export.xlsx"] = { _ in
            .bytes(TakeoffWorkbook.data(plan: Session.exportPlan, design: Session.design, settings: Session.settings, stamp: Session.stamp))
        }
        t["export.csv"] = { _ in
            var out: [String: String] = [:]
            if !Session.design.items.isEmpty { out["items"] = Session.design.itemCSV(plan: Session.exportPlan, stamp: Session.stamp) }
            if !Session.design.routes.isEmpty { out["routes"] = Session.design.routeCSV(stamp: Session.stamp) }
            return try json(out)
        }
        t["export.scene"] = { _ in .bytes(try Session.stamp.json(Session.exportPlan)) }
        t["export.trades"] = { _ in .bytes(try Session.stamp.json(Session.design)) }
        // The empty rooms, for AI and 3D tools
        t["export.whitebox"] = { _ in
            var plan = Session.exportPlan
            plan.fixtures = []
            let wb = WhiteboxBuilder.build(plan)
            let stamp = Session.stamp
            switch argument {
            case "glb": return .bytes(GLBExporter.export(plan, whitebox: wb, stamp: stamp))
            case "usda": return .bytes(Data(USDAExporter.export(plan, whitebox: wb, stamp: stamp).utf8))
            default:
                let files = OBJExporter.export(plan, whitebox: wb, stamp: stamp)
                return try json(["obj": files.obj, "mtl": files.mtl])
            }
        }

        // Collecting files, then one ZIP or one project file
        t["files.clear"] = { _ in
            Session.files = []
            return try json(Nothing())
        }
        t["files.add"] = { data in
            Session.files.append(ZipArchive.Entry(argument, data))
            return try json(Nothing())
        }
        t["files.zip"] = { _ in
            let data = try ZipArchive.make(Session.files, date: Date(), compress: false)
            Session.files = []
            return .bytes(data)
        }
        t["package.make"] = { _ in
            let data = try ProjectPackage.make(Session.project, files: Session.files, appVersion: DeviceInfo.appVersion)
            Session.files = []
            return .bytes(data)
        }
        // A 3EQTO file: the project, and the names of its other files (read with "package.file:<number>")
        t["package.open"] = { data in
            let opened = try ProjectPackage.open(data)
            Session.files = opened.files
            return try json(Opened(project: opened.project, files: opened.files.map(\.path)))
        }
        t["package.file"] = { _ in
            guard let i = Int(argument), Session.files.indices.contains(i) else { throw Refusal("No such file") }
            return .bytes(Session.files[i].data)
        }
    }
}
