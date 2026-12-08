import SwiftUI

struct ExportSheet: View {
    let project: Project

    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var isPacking = false
    @State private var zipURL: URL?
    @State private var showShare = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    item("cube", "Model OBJ / USDA / GLB", "Walls, openings and columns only; imports directly into Blender and AI 3D tools")
                    item("photo.stack", "AI image assets", "For each photo angle: site photo, empty-room render and depth map")
                    item("doc.richtext", "Floor plan PNG / PDF", "In mm, with room names, areas and door/window sizes")
                    item("curlybraces", "scene.json structured data", "Rooms: \(project.plan.rooms.count) · Walls: \(project.plan.walls.count) · Doors & windows: \(project.plan.openings.count)")
                    item("photo.on.rectangle", "Photos: \(project.photoCount)", "With camera positions, linked to notes")
                    if !project.design.isEmpty {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("Trades: elements, routes and quantities", "التخصصات: العناصر والمسارات والحصر"))
                                Text(tr("trades/ folder: takeoff.xlsx, elements.csv, routes.csv, trades_plan.pdf",
                                        "مجلد trades: حصر Excel وقائمة العناصر والمسارات ورسومات التخصصات PDF"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "square.stack.3d.up") }
                    }
                    item("chevron.left.forwardslash.chevron.right", "Blender script + AI guide", "build_whitebox.py · AI_README.md")
                } header: {
                    Text("Package contents")
                } footer: {
                    Text("Everything is packed into one zip. AirDrop it to your Mac or save it to Files, then give the whole folder to AI and have it read AI_README.md first.")
                }

                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    pack()
                } label: {
                    HStack {
                        if isPacking { ProgressView().tint(.white) }
                        Label(isPacking ? String(localized: "Packaging…") : String(localized: "Package and share"), systemImage: "doc.zipper")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isPacking)
                .padding()
                .background(.bar)
            }
            .navigationTitle(EL("Workspace.export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showShare) {
                if let zipURL { ShareSheet(items: [zipURL]) }
            }
        }
    }

    private func item(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func pack() {
        isPacking = true
        errorText = nil
        let project = self.project
        let dir = store.directory(for: project.id)
        Task.detached(priority: .userInitiated) {
            do {
                let url = try ExportPackager.makePackage(project: project, projectDir: dir)
                await MainActor.run {
                    zipURL = url
                    isPacking = false
                    showShare = true
                }
            } catch {
                await MainActor.run {
                    errorText = String(localized: "Packaging failed: \(error.localizedDescription)")
                    isPacking = false
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
