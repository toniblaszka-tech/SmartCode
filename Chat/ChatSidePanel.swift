import SwiftUI
import SmartCodeKit

/// Right panel (docked on iPad, sheet on iPhone): live summary, files of this chat, context.
struct ChatSidePanel: View {
    @Environment(AppState.self) private var app
    @Bindable var vm: ChatViewModel
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Summary").tag(0)
                Text("Files").tag(1)
                Text("Context").tag(2)
            }
            .pickerStyle(.segmented)
            .padding()
            switch tab {
            case 0:
                ActivitySummaryView(entries: { vm.isGenerating ? vm.activity : (lastAnswer?.activity ?? []) },
                                    answerText: { lastAnswer?.text ?? "" },
                                    isLive: { vm.isGenerating },
                                    showsCloseButton: false)
            case 1:
                filesTab
            default:
                contextTab
            }
        }
        .accessibilityIdentifier("chatSidePanel")
    }

    private var lastAnswer: StoredMessage? { vm.messages.last { $0.role == .assistant } }

    /// Every file the AI wrote in this chat (newest version per path).
    private var filesTab: some View {
        var seen = Set<String>()
        var files: [GeneratedFile] = []
        for m in vm.messages.reversed() where m.role == .assistant && m.isComplete {
            for f in ProjectExport.files(in: m.text) where seen.insert(f.path).inserted { files.append(f) }
        }
        return Group {
            if files.isEmpty {
                ContentUnavailableView(String(localized: "No files yet"), systemImage: "doc",
                                       description: Text("Files the AI creates in this chat appear here."))
            } else {
                ScrollView {
                    LazyVStack(spacing: DS.Spacing.s) {
                        ForEach(files, id: \.path) { FileCardRow(file: $0) }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private var contextTab: some View {
        let report = lastAnswer?.sendReport
        return List {
            SCSection(String(localized: "Model")) {
                LabeledContent(String(localized: "Selection"), value: vm.selectionTitle)
                if let name = vm.activeModelName ?? lastAnswer?.modelName {
                    LabeledContent(String(localized: "Last used"), value: name)
                }
                if let report {
                    LabeledContent(String(localized: "Server"), value: report.host)
                }
            }
            if let project = vm.project {
                SCSection(String(localized: "Project")) {
                    LabeledContent(project.name, value: String(localized: "\(project.files.count) files"))
                    if let included = report?.projectFiles, !included.isEmpty {
                        ForEach(included.prefix(20), id: \.self) { Text($0).font(.caption.monospaced()) }
                    }
                }
            }
            SCSection(String(localized: "Prompt Intelligence")) {
                LabeledContent(String(localized: "Mode"), value: PromptModeInfo.title(app.settings.data.promptMode))
                if let opt = vm.messages.last(where: { $0.role == .user })?.promptOptimization {
                    LabeledContent(String(localized: "Last message"), value: opt.statusTitle)
                }
            }
            let connectors = app.connectors.connected.filter(\.enabled)
            if !connectors.isEmpty {
                SCSection(String(localized: "Connectors")) {
                    ForEach(connectors) { Text($0.name) }
                }
            }
            if let report {
                SCSection(String(localized: "Last request")) {
                    LabeledContent(String(localized: "Chat messages"), value: "\(report.messages)")
                    LabeledContent(String(localized: "Text"), value: String(localized: "\(report.characters) characters"))
                    if report.memoryItems > 0 { LabeledContent(String(localized: "Memory entries"), value: "\(report.memoryItems)") }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}
