import FoundationEssentials
import WASILibc

// The project in one HTML file to look at: the light is worked out in small pieces (the page shows how far it got),
// then the package is made and put in the page with its script

extension Session {
    nonisolated(unsafe) static var viewer: ProjectViewer.Job?
}

extension Bridge {
    private struct ViewerIn: Decodable {
        var state: LightingState?
        var points: Int?
        var ms: Double?
    }

    private struct PageIn: Decodable {
        var title: String
        var script: String
        var packed: String
    }

    private struct ViewerProgress: Encodable { var progress: Double }

    private static func viewerJob() throws -> ProjectViewer.Job {
        guard let job = Session.viewer else { throw Refusal(tr("Start the export again", "ابدأ التصدير من جديد")) }
        return job
    }

    static func registerViewer(_ t: inout [String: Handler]) {
        t["viewer.start"] = { data in
            let q = try decode(ViewerIn.self, data)
            let job = ProjectViewer.Job(plan: Session.exportPlan, design: Session.design, photometry: Session.photometry,
                                        points: min(max(q.points ?? 90_000, 4_000), 250_000), reuse: Session.baker)
            Session.viewer = job
            return try json(ViewerProgress(progress: job.progress))
        }
        t["viewer.step"] = { data in
            let q = try decode(ViewerIn.self, data)
            return try json(ViewerProgress(progress: viewerJob().step(seconds: min(max(q.ms ?? 30, 2), 500) / 1000)))
        }
        // The package, once all is worked out; the job is let go
        t["viewer.package"] = { data in
            let q = try decode(ViewerIn.self, data)
            let job = try viewerJob()
            job.finishAll()
            let out = ProjectViewer.package(job, plan: Session.exportPlan, design: Session.design, stamp: Session.stamp,
                                            state: q.state ?? LightingState())
            Session.viewer = nil
            return .bytes(out)
        }
        t["viewer.page"] = { data in
            let q = try decode(PageIn.self, data)
            return .bytes(Data(ProjectViewer.page(title: q.title, script: q.script, packed: q.packed).utf8))
        }
    }
}
