import SwiftUI
import SmartCodeKit

extension PromptOptimization {
    /// Short status for the message badge and the comparison sheet.
    var statusTitle: String {
        switch outcome {
        case .optimized: return String(localized: "Optimised")
        case .unchanged: return String(localized: "Already clear")
        case .skipped: return String(localized: "Sent directly")
        case .failed: return String(localized: "Original sent")
        case .rejected: return String(localized: "Original kept")
        case .declined: return String(localized: "You chose the original")
        }
    }

    var modeTitle: String { PromptModeInfo.title(mode) }

    /// Shown at the message when the engine actually looked at it.
    var isWorthShowing: Bool { outcome != .skipped }
}

enum PromptModeInfo {
    static func title(_ mode: PromptMode) -> String {
        switch mode {
        case .off: return String(localized: "Off")
        case .fast: return "Fast"
        case .smart: return "Smart"
        case .advanced: return "Advanced"
        case .auto: return "Auto"
        }
    }

    static func detail(_ mode: PromptMode) -> String {
        switch mode {
        case .off: return String(localized: "Messages are sent exactly as you type them.")
        case .fast: return String(localized: "Quick fixes for spelling, grammar and structure.")
        case .smart: return String(localized: "Also uses the relevant chat history, project and attachments to make the request precise.")
        case .advanced: return String(localized: "Thorough requirements analysis; structures complex tasks into goal, requirements, constraints and result.")
        case .auto: return String(localized: "Chooses for each message: nothing for greetings, Fast for short questions, Smart with context, Advanced for complex tasks.")
        }
    }
}

/// Word-level comparison: removed words red and struck through, added words green.
enum PromptDiff {
    static func attributed(from old: String, to new: String) -> AttributedString {
        let a = old.split(whereSeparator: \.isWhitespace).joined(separator: "\n")
        let b = new.split(whereSeparator: \.isWhitespace).joined(separator: "\n")
        let diff = LineDiff(old: a, new: b)
        var out = AttributedString()
        for op in diff.ops {
            var piece: AttributedString
            switch op {
            case .equal(let w):
                piece = AttributedString(w + " ")
            case .delete(let w):
                piece = AttributedString(w)
                piece.foregroundColor = .red
                piece.strikethroughStyle = .single
                piece += AttributedString(" ")
            case .insert(let w):
                piece = AttributedString(w)
                piece.foregroundColor = .green
                piece.backgroundColor = .green.opacity(0.12)
                piece += AttributedString(" ")
            }
            out += piece
        }
        return out
    }
}

/// Original, the prompt actually sent, and a comparison – with copy buttons.
struct PromptComparisonSheet: View {
    let optimization: PromptOptimization
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 1
    @State private var copied: Int?

    private var other: String { optimization.usedOptimized ? optimization.sent : (optimization.suggestion ?? optimization.sent) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.l) {
                    statusCard
                    Picker("", selection: $tab) {
                        Text("Original").tag(0)
                        Text(optimization.usedOptimized ? String(localized: "Sent") : String(localized: "Suggestion")).tag(1)
                        Text("Compare").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Group {
                        switch tab {
                        case 0: textCard(optimization.original, index: 0)
                        case 1: textCard(other, index: 1)
                        default:
                            Text(PromptDiff.attributed(from: optimization.original, to: other))
                                .font(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(DS.Spacing.m)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding()
            }
            .scScreen()
            .navigationTitle(String(localized: "Prompt Intelligence"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(optimization.statusTitle, systemImage: optimization.usedOptimized ? "sparkles" : "text.bubble")
                .font(.subheadline.weight(.semibold))
            if let intent = optimization.intent {
                Text(intent).font(.footnote)
            }
            Text([optimization.modeTitle, optimization.modelName, optimization.milliseconds > 0 ? "\(optimization.milliseconds) ms" : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            if let reason = optimization.reason {
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Spacing.m)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func textCard(_ text: String, index: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            MarkdownView(text: text)
            Button {
                UIPasteboard.general.string = text
                copied = index
                Haptics.tap()
            } label: {
                Label(copied == index ? String(localized: "Copied") : String(localized: "Copy"),
                      systemImage: copied == index ? "checkmark" : "doc.on.doc")
            }
            .font(.footnote)
            .accessibilityIdentifier("copyPrompt\(index)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Spacing.m)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Shown before sending when "Confirm optimised prompts" is on.
struct PromptReviewSheet: View {
    let request: PromptReviewRequest
    let onDecision: (PromptReviewDecision) -> Void
    @State private var edited: String
    @State private var showCompare = false

    init(request: PromptReviewRequest, onDecision: @escaping (PromptReviewDecision) -> Void) {
        self.request = request
        self.onDecision = onDecision
        _edited = State(initialValue: request.optimization.sent)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let intent = request.optimization.intent {
                    SCSection { Text(intent) } header: { Text("Understood as") }
                }
                SCSection {
                    TextEditor(text: $edited)
                        .frame(minHeight: 160)
                        .font(.callout)
                        .accessibilityIdentifier("reviewPromptEditor")
                } header: { Text("Optimised prompt (editable)") }
                SCSection {
                    DisclosureGroup(String(localized: "Compare with your message"), isExpanded: $showCompare) {
                        Text(PromptDiff.attributed(from: request.optimization.original, to: edited)).font(.footnote)
                    }
                }
                SCSection {
                    Button {
                        onDecision(.optimized(edited))
                    } label: {
                        Label(String(localized: "Send optimised"), systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .disabled(edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("sendOptimized")
                    Button {
                        onDecision(.original)
                    } label: {
                        Label(String(localized: "Send my original"), systemImage: "text.bubble").frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("sendOriginal")
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Check prompt"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { onDecision(.cancel) }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

/// Settings › Prompt Intelligence.
struct PromptIntelligenceSettingsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            SCSection {
                ForEach([PromptMode.auto, .fast, .smart, .advanced, .off]) { mode in
                    Button {
                        settings.data.promptMode = mode
                        Haptics.tap()
                    } label: {
                        HStack(alignment: .top, spacing: DS.Spacing.m) {
                            Image(systemName: settings.data.promptMode == mode ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(settings.data.promptMode == mode ? Color.primary : .secondary)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(PromptModeInfo.title(mode)).foregroundStyle(.primary)
                                    + Text(mode == .auto ? "  " + String(localized: "Recommended") : "").font(.caption).foregroundStyle(.secondary)
                                Text(PromptModeInfo.detail(mode)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("promptMode-\(mode.rawValue)")
                }
            } header: { Text("Mode") } footer: {
                Text("Your message stays visible in the chat exactly as you wrote it. Tap the ✦ under a message to see and compare the prompt that was sent.")
            }

            SCSection {
                TextEditor(text: Binding(get: { settings.data.promptCustomInstructions ?? "" },
                                         set: { settings.data.promptCustomInstructions = $0 }))
                    .frame(minHeight: 90)
                    .accessibilityIdentifier("promptCustomInstructions")
            } header: { Text("Your optimisation instructions") } footer: {
                Text("For example: \"Always ask for TypeScript\" or \"Keep prompts short\". They never override your actual request.")
            }

            SCSection {
                Toggle(String(localized: "Confirm optimised prompts before sending"),
                       isOn: Binding(get: { settings.data.promptConfirm ?? false }, set: { settings.data.promptConfirm = $0 }))
                    .accessibilityIdentifier("promptConfirmToggle")
            }

            SCSection {
                Label(String(localized: "Uses a fast model of the same provider as your chat – your messages never go to another provider."),
                      systemImage: "lock.shield")
                Label(String(localized: "Pasted code and error messages are never changed or sent to the optimiser."),
                      systemImage: "chevron.left.forwardslash.chevron.right")
                Label(String(localized: "Numbers, file paths, names and settings are checked. If anything would change, your original is sent."),
                      systemImage: "checkmark.shield")
                Label(String(localized: "If it takes too long or fails, your original is sent automatically."),
                      systemImage: "bolt")
                Label(String(localized: "With a ChatGPT subscription it costs nothing extra; with an API key a tiny amount per message, shown under Usage & Costs."),
                      systemImage: "creditcard")
            } header: { Text("How it works") }
            .font(.footnote)
        }
        .themedBackground(settings.data.theme)
        .scScreen()
        .navigationTitle(String(localized: "Prompt Intelligence"))
    }
}
