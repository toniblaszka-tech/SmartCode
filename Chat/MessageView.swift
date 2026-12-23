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
    var onContinue: () -> Void = {}
    var project: Project? = nil
    var isGenerating = false
    /// Set while this answer is written.
    var live: LiveAnswer? = nil
    private var shownText: String { live?.text(for: message.id) ?? message.text }
    @State private var showSendReport = false
    @State private var showPrompt = false
    @Environment(\.appTheme) private var theme
    @Environment(\.readingSerif) private var readingSerif
    @State private var showReason = false

    var body: some View {
        // A message SwiftData is deleting must never be read (that crashes).
        if !message.isAlive {
            EmptyView()
        } else if message.role == .user {
            userBubble
        } else {
            assistantBlock
        }
    }

    private var interruptedRow: some View {
        HStack(spacing: DS.Spacing.m) {
            Label(message.text.isEmpty ? String(localized: "No answer – connection lost")
                                       : String(localized: "Answer interrupted"),
                  systemImage: "bolt.horizontal.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(action: onContinue) {
                Text(message.text.isEmpty ? String(localized: "Try again") : String(localized: "Continue"))
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("continueAnswerButton")
        }
        .transition(.opacity)
    }

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: DS.Spacing.s) {
                AttachmentStrip(parts: message.attachments)
                if !message.text.isEmpty {
                    SelectableTextView(text: NSAttributedString(string: message.text, attributes: [
                        .font: MarkdownAttributed.font(17, serif: false), .foregroundColor: UIColor.label]), hugsContent: true)
                        .padding(.horizontal, DS.Spacing.l)
                        .padding(.vertical, DS.Spacing.m)
                        .background(theme.userBubble, in: RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
                        .frame(maxWidth: 520, alignment: .trailing)
                    userActions
                }
                if let opt = message.promptOptimization, opt.isWorthShowing {
                    Button { showPrompt = true } label: {
                        Label(opt.statusTitle, systemImage: opt.usedOptimized ? "sparkles" : "text.bubble")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("promptBadge")
                }
            }
        }
        .sheet(isPresented: $showPrompt) {
            if let opt = message.promptOptimization { PromptComparisonSheet(optimization: opt) }
        }
    }

    /// User message actions (long-press now selects text natively).
    private var userActions: some View {
        Menu {
            Button { UIPasteboard.general.string = message.text; Haptics.tap() } label: { Label(String(localized: "Copy"), systemImage: "doc.on.doc") }
            if let opt = message.promptOptimization, opt.isWorthShowing {
                Button { showPrompt = true } label: { Label(String(localized: "Show optimised prompt"), systemImage: "sparkles") }
                if opt.usedOptimized {
                    Button { UIPasteboard.general.string = opt.sent } label: {
                        Label(String(localized: "Copy optimised prompt"), systemImage: "doc.on.doc.fill")
                    }
                }
            }
            Button(action: onEdit) { Label(String(localized: "Edit"), systemImage: "pencil") }
            Button(action: onBranch) { Label(String(localized: "Branch from here"), systemImage: "arrow.triangle.branch") }
            Button(action: onRemember) { Label(String(localized: "Remember this"), systemImage: "brain") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.textTertiary)
                .frame(width: 32, height: 22)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "Message actions"))
        .accessibilityIdentifier("userMessageActions")
    }

    private var assistantBlock: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            let research = message.research
            // DeepSearch: a compact result with details. While it collects sources, the working line above shows its progress.
            if let research, !(isLast && isGenerating && research.collectsSources) {
                ResearchCard(progress: research, answerText: shownText, live: false)
                    .transition(AnimationManager.appearTransition)
            }
            let answer = shownText
            if !answer.isEmpty {
                MarkdownView(text: research.map { ResearchCitations.linkify(answer, sources: $0.sources) } ?? answer,
                             streaming: !message.isComplete, selectable: true)
                    .fontDesign(readingSerif ? .serif : .default)
                if message.isComplete, let research, !research.sources.isEmpty {
                    ResearchSourcesView(progress: research)
                        .transition(AnimationManager.appearTransition)
                }
                if message.isComplete {
                    let files = ProjectExport.files(in: message.text)
                    if let project, !files.isEmpty {
                        // Project chat: changes to review and accept one by one.
                        ProjectChangesCard(text: message.text, project: project)
                            .transition(AnimationManager.appearTransition)
                    }
                    if !files.isEmpty {
                        GeneratedFilesView(files: files)
                            .transition(AnimationManager.appearTransition)
                    }
                }
            }
            // "Stopped" already stands in the working line above.
            if let error = message.errorMessage, message.activityRaw == nil || error != String(localized: "Stopped") {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if message.interruptedAt != nil && isLast && !isGenerating {
                interruptedRow
            }
            if message.isComplete && !message.text.isEmpty && !(isLast && isGenerating) {
                // Message actions live here; long-press on the text is native text selection.
                HStack(spacing: DS.Spacing.l) {
                    Button { UIPasteboard.general.string = message.text; Haptics.tap() } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel(String(localized: "Copy"))
                    if isLast {
                        Button(action: onRegenerate) { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel(String(localized: "Regenerate"))
                    }
                    Menu {
                        Button { UIPasteboard.general.string = message.text; Haptics.tap() } label: {
                            Label(String(localized: "Copy entire answer"), systemImage: "doc.on.doc")
                        }
                        ShareLink(item: message.text) { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
                        Button { SpeechSynthesizer.shared.toggle(message.text) } label: { Label(String(localized: "Read aloud"), systemImage: "speaker.wave.2") }
                        Button(action: onBranch) { Label(String(localized: "Branch from here"), systemImage: "arrow.triangle.branch") }
                        if isLast { Button(action: onRegenerate) { Label(String(localized: "Regenerate"), systemImage: "arrow.clockwise") } }
                        if message.sendReport != nil {
                            Button { showSendReport = true } label: { Label(String(localized: "Sent data"), systemImage: "hand.raised") }
                        }
                        if let model = message.modelName {
                            Section(String(localized: "Model")) {
                                Text(model)
                                if showRouting, let reason = message.routingReason { Text(reason) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(String(localized: "Message actions"))
                    .accessibilityIdentifier("messageActions")
                    Spacer()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .transition(AnimationManager.appearTransition)
            }
        }
        .motion(.appear, value: message.isComplete)
        .sheet(isPresented: $showSendReport) {
            if let report = message.sendReport { SendReportView(report: report) }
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
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }
}
