import SwiftUI
import WebKit

/// The project viewer file opened in the app, as a browser shows it, with a button to share it
struct ViewerPreview: View {
    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    var body: some View {
        NavigationStack {
            ViewerWebView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(tr("Project viewer", "ملف عرض المشروع"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("Done", "تم")) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { sharing = true } label: {
                            Label(tr("Share", "مشاركة"), systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .sheet(isPresented: $sharing) { ShareSheet(items: [url]) }
        }
    }
}

private struct ViewerWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.isOpaque = false
        view.backgroundColor = UIColor(red: 0.047, green: 0.059, blue: 0.086, alpha: 1)
        view.scrollView.backgroundColor = view.backgroundColor
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
