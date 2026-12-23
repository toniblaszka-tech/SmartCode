import SwiftUI

/// Short built-in guides. Progress is saved in the settings and can be reset.
struct Tutorial: Identifiable, Hashable {
    struct Step: Hashable {
        let icon: String
        let title: String
        let text: String
    }
    let id: String
    let title: String
    let icon: String
    let tint: Color
    let minutes: Int
    let steps: [Step]

    static var all: [Tutorial] {
        [
            Tutorial(id: "start-chat", title: String(localized: "Start a chat"), icon: "bubble.left.and.bubble.right.fill", tint: .blue, minutes: 1, steps: [
                Step(icon: "square.and.pencil", title: String(localized: "New chat"),
                     text: String(localized: "Tap the pencil icon at the top right. Every chat is saved and appears in the side menu (☰).")),
                Step(icon: "keyboard", title: String(localized: "Ask your question"),
                     text: String(localized: "Type in the field at the bottom and tap the round send button. You can also tap the microphone to dictate.")),
                Step(icon: "stop.circle", title: String(localized: "Watch or stop"),
                     text: String(localized: "While the AI works, one line above the answer shows what it is doing and for how long. Tap the line to see every step, or the small ✕ to stop.")),
            ]),
            Tutorial(id: "choose-model", title: String(localized: "Choose a model"), icon: "cpu", tint: .purple, minutes: 1, steps: [
                Step(icon: "chevron.down.circle", title: String(localized: "Open the model menu"),
                     text: String(localized: "Tap the name at the top of the chat (e.g. \"SmartCode\").")),
                Step(icon: "sparkles", title: String(localized: "Auto mode"),
                     text: String(localized: "Auto picks a suitable connected model for each task – fast models for quick questions, strong ones for code. The model used is shown at the top while it answers.")),
                Step(icon: "hand.tap", title: String(localized: "Pick one yourself"),
                     text: String(localized: "Choose a specific model to always use it in this chat. Connect more models under Settings › AI Providers.")),
            ]),
            Tutorial(id: "attachments", title: String(localized: "Attach images and files"), icon: "paperclip", tint: .green, minutes: 1, steps: [
                Step(icon: "plus.circle", title: String(localized: "Tap +"),
                     text: String(localized: "Next to the text field. Choose Photos, Camera or Files (PDF, text and code files).")),
                Step(icon: "eye", title: String(localized: "Check before sending"),
                     text: String(localized: "Attachments appear above the text field with a preview or the file name. Tap ✕ to remove one.")),
                Step(icon: "exclamationmark.triangle", title: String(localized: "If a model can't read it"),
                     text: String(localized: "SmartCode tells you before sending, e.g. when a model can't read PDFs, so nothing is silently dropped.")),
            ]),
            Tutorial(id: "explain-code", title: String(localized: "Explain and improve code"), icon: "chevron.left.forwardslash.chevron.right", tint: .orange, minutes: 1, steps: [
                Step(icon: "sparkles", title: String(localized: "Explain button"),
                     text: String(localized: "Every code block has an \"Explain\" button. Touch and hold it for Improve, Write tests and Find bugs.")),
                Step(icon: "doc.on.doc", title: String(localized: "Copy"),
                     text: String(localized: "Tap \"Copy\" in the code block header to copy the code.")),
                Step(icon: "stethoscope", title: String(localized: "Error help"),
                     text: String(localized: "Paste an error message. SmartCode recognises it and answers with cause, fix and prevention.")),
            ]),
            Tutorial(id: "files", title: String(localized: "Open and download files"), icon: "arrow.down.doc.fill", tint: .teal, minutes: 1, steps: [
                Step(icon: "doc.text", title: String(localized: "File cards"),
                     text: String(localized: "When the AI creates files, they appear as cards with name and type below the answer.")),
                Step(icon: "eye", title: String(localized: "Preview"),
                     text: String(localized: "Tap a card to open it. Files iOS can show open in a preview; others show their content.")),
                Step(icon: "square.and.arrow.down", title: String(localized: "Save to Files"),
                     text: String(localized: "Tap the download icon and choose \"Save to Files\" – or share the file with another app. Websites can also be downloaded as a ZIP.")),
            ]),
            Tutorial(id: "projects", title: String(localized: "Projects and ZIP import"), icon: "folder.fill", tint: .indigo, minutes: 2, steps: [
                Step(icon: "doc.zipper", title: String(localized: "Import your code"),
                     text: String(localized: "In a chat tap + › \"Add project files or ZIP\". The chat becomes a project and the AI knows your files.")),
                Step(icon: "pencil.and.list.clipboard", title: String(localized: "Review changes"),
                     text: String(localized: "Proposed changes appear below the answer. Tap a file to see the differences and accept them one by one.")),
                Step(icon: "hand.raised", title: String(localized: "See what is sent"),
                     text: String(localized: "The hand icon below an answer shows exactly which data went to which provider.")),
            ]),
        ]
    }
}

struct TutorialsView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        let done = Set(settings.data.completedTutorials ?? [])
        let all = Tutorial.all
        List {
            SCSection {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "\(done.intersection(all.map(\.id)).count) of \(all.count) completed"))
                        .font(.subheadline.weight(.semibold))
                    ProgressView(value: Double(done.intersection(all.map(\.id)).count), total: Double(all.count))
                }
                .padding(.vertical, 4)
            }
            SCSection {
                ForEach(all) { t in
                    NavigationLink { TutorialDetailView(tutorial: t) } label: {
                        HStack(spacing: DS.Spacing.m) {
                            Image(systemName: t.icon)
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 32, height: 32)
                                .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title)
                                Text(String(localized: "\(t.steps.count) steps · \(t.minutes) min"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if done.contains(t.id) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    .accessibilityLabel(String(localized: "Completed"))
                            }
                        }
                    }
                    .accessibilityIdentifier("tutorial-\(t.id)")
                }
            }
            SCSection {
                Button(String(localized: "Reset progress"), role: .destructive) {
                    settings.data.completedTutorials = []
                    Haptics.tap()
                }
                .disabled(done.isEmpty)
            }
        }
        .themedBackground(settings.data.theme)
        .scScreen()
        .navigationTitle(String(localized: "Tutorials"))
    }
}

struct TutorialDetailView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let tutorial: Tutorial
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(tutorial.steps.enumerated()), id: \.offset) { index, step in
                    VStack(spacing: DS.Spacing.l) {
                        Spacer()
                        Image(systemName: step.icon)
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(tutorial.tint)
                            .frame(width: 96, height: 96)
                            .background(tutorial.tint.opacity(0.14), in: Circle())
                        Text(step.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        Text(step.text)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, DS.Spacing.xl)
                        Spacer()
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < tutorial.steps.count - 1 {
                    AnimationManager.animate(.page) { page += 1 }
                } else {
                    var done = app.settings.data.completedTutorials ?? []
                    if !done.contains(tutorial.id) { done.append(tutorial.id) }
                    app.settings.data.completedTutorials = done
                    Haptics.success()
                    dismiss()
                }
            } label: {
                Text(page < tutorial.steps.count - 1 ? String(localized: "Next") : String(localized: "Done"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.primaryPill)
            .padding()
            .accessibilityIdentifier("tutorialNext")
        }
        .scScreen()
        .navigationTitle(tutorial.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
