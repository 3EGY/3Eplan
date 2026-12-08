import SwiftUI

/// Site photo wall: grouped by room; tap to view full size and delete bad shots
struct SitePhotoGallery: View {
    let projectId: UUID
    let plan: FloorPlanData
    var onDelete: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    private var groups: [(title: String, photos: [FloorPlanData.SitePhoto])] {
        var result: [(String, [FloorPlanData.SitePhoto])] = plan.rooms.map { room in
            (room.name, plan.sitePhotos.filter { $0.roomId == room.id })
        }
        result.append((String(localized: "Other"), plan.sitePhotos.filter { p in p.roomId == nil || plan.room(p.roomId!) == nil }))
        return result.filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if plan.sitePhotos.isEmpty {
                    ContentUnavailableView("No site photos yet", systemImage: "photo.on.rectangle",
                                           description: Text("Turn on “Auto photo” while scanning, or tap “Photo here”"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(groups, id: \.title) { group in
                                Text("\(group.title) · \(group.photos.count)").font(.headline).padding(.horizontal)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                                    ForEach(group.photos) { photo in
                                        NavigationLink {
                                            SitePhotoViewer(projectId: projectId, photo: photo, plan: plan, onDelete: onDelete)
                                        } label: {
                                            PhotoThumb(projectId: projectId, path: photo.path)
                                        }
                                    }
                                }
                                .padding(.horizontal, 4)
                            }
                        }
                        .padding(.vertical)
                    }
                }
            }
            .navigationTitle("Site photos \(plan.sitePhotos.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct PhotoThumb: View {
    let projectId: UUID
    let path: String
    @EnvironmentObject private var store: ProjectStore
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: path) {
                let url = store.photoURL(projectId: projectId, relativePath: path)
                image = await Task.detached {
                    UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: 240, height: 320))
                }.value
            }
    }
}

struct SitePhotoViewer: View {
    let projectId: UUID
    let photo: FloorPlanData.SitePhoto
    let plan: FloorPlanData
    var onDelete: (String) -> Void

    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var info: String {
        var parts: [String] = []
        if let r = photo.roomId.flatMap({ plan.room($0) }) { parts.append(r.name) }
        if let w = photo.wallId { parts.append(String(localized: "Shows wall \(w)")) }
        parts.append(photo.isAuto ? String(localized: "Automatic") : String(localized: "Manual"))
        parts.append(String(localized: "\(Fmt.mm(photo.cameraPosition.z)) mm above floor"))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let image = UIImage(contentsOfFile: store.photoURL(projectId: projectId, relativePath: photo.path).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
            } else {
                ContentUnavailableView("Photo file is missing", systemImage: "photo")
            }
            Text(info)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding()
        }
        .navigationTitle(photo.id)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                onDelete(photo.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
