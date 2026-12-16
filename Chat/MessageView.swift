import SwiftUI
import UIKit
import SmartCodeKit

struct MessageView: View {
    let message: StoredMessage
    let isLast: Bool
    let showRouting: Bool
    let onRegenerate: () -> Void
    let onEdit: () -> Void
    let onBranch: () -> Void
    let onRemember: () -> Void
    var liveStatus: String? = nil
    @State private var showReason = false

    var body: some View {
        if message.role == .user {
            userBubble
        } else {
            assistantBlock
        }
    }

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: DS.Spacing.s) {
                AttachmentStrip(parts: message.attachments)
                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, DS.Spacing.l)
                        .padding(.vertical, DS.Spacing.m)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
                }
            }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label(String(localized: "Copy"), systemImage: "doc.on.doc") }
            Button(action: onEdit) { Label(String(localized: "Edit"), systemImage: "pencil") }
            Button(action: onBranch) { Label(String(localized: "Branch from here"), systemImage: "arrow.triangle.branch") }
            Button(action: onRemember) { Label(String(localized: "Remember this"), systemImage: "brain") }
        }
    }

    private var assistantBlock: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            if message.text.isEmpty && !message.isComplete {
                HStack(spacing: DS.Spacing.s) {
                    TypingIndicator()
                    if let liveStatus {
                        Text(liveStatus).font(.footnote).foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                }
            } else {
                MarkdownView(text: message.text)
            }
            if let error = message.errorMessage {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if message.isComplete {
                HStack(spacing: DS.Spacing.l) {
                    Button { UIPasteboard.general.string = message.text; Haptics.tap() } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel(String(localized: "Copy"))
                    ShareLink(item: message.text) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel(String(localized: "Share"))
                    Button { SpeechSynthesizer.shared.toggle(message.text) } label: { Image(systemName: "speaker.wave.2") }
                        .accessibilityLabel(String(localized: "Read aloud"))
                    if isLast {
                        Button(action: onRegenerate) { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel(String(localized: "Regenerate"))
                    }
                    Spacer()
                    if let model = message.modelName {
                        Button {
                            if showRouting && message.routingReason != nil { showReason.toggle() }
                        } label: {
                            HStack(spacing: 2) {
                                Text(model)
                                if showRouting && message.routingReason != nil { Image(systemName: "info.circle") }
                            }
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showReason) {
                            Text(message.routingReason ?? "")
                                .font(.footnote)
                                .padding()
                                .presentationCompactAdaptation(.popover)
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: message.isComplete)
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label(String(localized: "Copy"), systemImage: "doc.on.doc") }
            Button(action: onBranch) { Label(String(localized: "Branch from here"), systemImage: "arrow.triangle.branch") }
            if isLast { Button(action: onRegenerate) { Label(String(localized: "Regenerate"), systemImage: "arrow.clockwise") } }
        }
    }
}

struct AttachmentStrip: View {
    let parts: [ContentPart]

    var body: some View {
        if !parts.isEmpty {
            HStack(spacing: DS.Spacing.s) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .image(let data, _):
                        if let img = UIImage(data: data) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: 88, height: 88)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    case .file(let name, _, _):
                        Label(name, systemImage: "doc").font(.caption)
                            .padding(DS.Spacing.s)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    case .text:
                        EmptyView()
                    }
                }
            }
        }
    }
}
