import SwiftUI

/// Asks before a connector tool changes something (e.g. creating a GitHub issue).
struct ToolApprovalSheet: View {
    let request: ChatViewModel.ToolApprovalRequest
    let onDecision: (ChatViewModel.ToolApprovalDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.l) {
            HStack(spacing: DS.Spacing.m) {
                ConnectorIcon(icon: request.connectorIcon, colorHex: request.destructive ? "DC2626" : "2563EB", size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title ?? String(localized: "Allow \(request.connectorName) action?"))
                        .font(.headline)
                    Text(request.toolName).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                }
            }
            if !request.toolDescription.isEmpty {
                Text(request.toolDescription).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
            }
            ScrollView {
                Text(request.argumentsPreview)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.m)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 220)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if request.destructive {
                Label(String(localized: "This action can change or delete data."), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            VStack(spacing: DS.Spacing.s) {
                Button { onDecision(.allowOnce) } label: {
                    Text(String(localized: "Allow")).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.primaryPill)
                .accessibilityIdentifier("approveTool")
                HStack(spacing: DS.Spacing.s) {
                    Button { onDecision(.deny) } label: { Text(String(localized: "Deny")).frame(maxWidth: .infinity).padding(.vertical, 6) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("denyTool")
                    if request.allowAlwaysOffered {
                        Button { onDecision(.allowAlways) } label: { Text(String(localized: "Always allow")).frame(maxWidth: .infinity).padding(.vertical, 6) }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(DS.Spacing.xl)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
