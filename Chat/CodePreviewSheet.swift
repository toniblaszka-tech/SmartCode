import SwiftUI
import WebKit

/// Live preview of HTML / SVG code blocks in an isolated, non-persistent web view.
struct CodePreviewSheet: View {
    let code: String
    let language: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HTMLPreview(html: language == "svg"
                        ? "<!doctype html><meta name=viewport content='width=device-width,initial-scale=1'><body style='margin:0;display:grid;place-items:center;min-height:100vh'>\(code)</body>"
                        : code)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(String(localized: "Preview"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }
}

struct HTMLPreview: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()   // no cookies/storage shared with anything
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        view.loadHTMLString(html, baseURL: nil)
    }
}
