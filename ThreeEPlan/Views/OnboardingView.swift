import RoomPlan
import SwiftUI

/// How-to shown on first launch; can be reopened later from the menu at the top of the home screen
struct OnboardingView: View {
    var onDone: () -> Void

    @State private var page = 0

    private struct Page {
        var icon: String
        var title: LocalizedStringKey
        var text: LocalizedStringKey
    }

    private let pages = [
        Page(icon: "viewfinder", title: "Scan room by room",
             text: "Walk slowly around the room, aiming at corners, doors and windows. Name each room when you finish, scan the next, and they’re merged into your whole home."),
        Page(icon: "camera.aperture", title: "Hold still for auto photos",
             text: "While scanning, holding still takes a photo and records where and which way it was taken. For details, tap “Photo here”."),
        Page(icon: "ruler", title: "Model and dimensions, labeled",
             text: "Wall lengths, ceiling heights and door and window sizes are labeled. Measure, add notes and photos, and enter tape-measured values."),
        Page(icon: "bolt.circle", title: "Workspace.onboard.title", text: "Workspace.onboard.help"),
        Page(icon: "square.and.arrow.up", title: "Export for AI in one tap",
             text: "Pack the model (OBJ / USD), floor plan, photos and a Blender script, and hand them to AI on your computer for interior design."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    VStack(spacing: 20) {
                        Spacer()
                        Text(verbatim: "3Eplan").font(.headline).environment(\.layoutDirection, .leftToRight)
                        Image(systemName: pages[i].icon)
                            .font(.system(size: 64, weight: .regular))
                            .foregroundStyle(Color.accentColor)
                            .frame(height: 90)
                        Text(pages[i].title)
                            .font(.title2.bold())
                        Text(pages[i].text)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Spacer()
                        Spacer()
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            VStack(spacing: 10) {
                if !RoomCaptureSession.isSupported {
                    Text("This device has no LiDAR, so it can’t scan, but you can load the sample floor plan to try it out.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button {
                    if page < pages.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        onDone()
                    }
                } label: {
                    Text(page < pages.count - 1 ? String(localized: "Next") : String(localized: "Get started"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                if page < pages.count - 1 {
                    Button("Skip") { onDone() }
                        .font(.subheadline)
                }
            }
            .padding()
        }
    }
}
