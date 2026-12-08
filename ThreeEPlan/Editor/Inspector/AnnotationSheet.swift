import PhotosUI
import SwiftUI

struct AnnotationSheet: View {
    let projectId: UUID
    @State var annotation: FloorPlanData.Annotation
    let isNew: Bool
    var onSave: (FloorPlanData.Annotation, [UIImage]) -> Void
    var onDelete: () -> Void

    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var newImages: [UIImage] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCamera = false

    init(projectId: UUID, annotation: FloorPlanData.Annotation, isNew: Bool,
         onSave: @escaping (FloorPlanData.Annotation, [UIImage]) -> Void, onDelete: @escaping () -> Void) {
        self.projectId = projectId
        _annotation = State(initialValue: annotation)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            Form {
                if annotation.kind == .measurement, let d = annotation.distance {
                    Section("Measure") {
                        LabeledContent("Distance", value: "\(Fmt.mm(d)) \(L10n.millimeter)")
                    }
                }

                Section("Note") {
                    TextField(annotation.kind == .note ? String(localized: "e.g. TV cabinet on this wall, 3 outlets") : String(localized: "What is this measurement for? (optional)"),
                              text: $annotation.text, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("Photos") {
                    if !annotation.photos.isEmpty || !newImages.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(annotation.photos, id: \.self) { rel in
                                    thumbnail(UIImage(contentsOfFile: store.photoURL(projectId: projectId, relativePath: rel).path)) {
                                        annotation.photos.removeAll { $0 == rel }
                                    }
                                }
                                ForEach(newImages.indices, id: \.self) { i in
                                    thumbnail(newImages[i]) { newImages.remove(at: i) }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    HStack {
                        PhotosPicker(selection: $pickerItems, matching: .images) {
                            Label("Choose from library", systemImage: "photo.on.rectangle")
                        }
                        Spacer()
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                showCamera = true
                            } label: {
                                Label("Take photo", systemImage: "camera")
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                }

                Section {
                    let p = annotation.position
                    LabeledContent("Position", value: String(localized: "x \(Fmt.mm(p.x))  y \(Fmt.mm(p.y))  height \(Fmt.mm(p.z))"))
                } footer: {
                    Text("In mm, with the floor at 0. This is included in the export for AI.")
                }

                if !isNew {
                    Section {
                        Button("Delete this annotation", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? String(localized: "New note") : (annotation.kind == .note ? String(localized: "Note \(annotation.number)") : String(localized: "Measurement \(annotation.number)")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(annotation, newImages)
                        dismiss()
                    }
                }
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                            newImages.append(img)
                        }
                    }
                    pickerItems = []
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { newImages.append($0) }
                    .ignoresSafeArea()
            }
        }
    }

    private func thumbnail(_ image: UIImage?, onRemove: @escaping () -> Void) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color(.secondarySystemBackground)
                }
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.borderless)
            .padding(4)
            .accessibilityLabel("Remove photo")
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
