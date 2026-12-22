import Foundation

/// Something to share that is created when the user asks for it (shown with `ActivityShareSheet`).
struct SharedItem: Identifiable {
    let id = UUID()
    let content: Any
    init(_ content: Any) { self.content = content }
}
