import SwiftUI
import SmartCodeKit

/// What SmartCode sent with one request – shown to the user for full transparency.
struct SendReport: Codable, Hashable {
    var date: Date
    var provider: String
    var model: String
    var accessMode: String
    var host: String
    var messages: Int
    var characters: Int
    var images: Int
    var files: Int
    var projectName: String?
    var projectFiles: [String]
    var memoryItems: Int
    var personalInstructions: Bool
    var connectors: [String]
    var webSearch: Bool
    /// Fast model of the same provider that optimised the prompt (Prompt Intelligence).
    var promptOptimizer: String? = nil
    /// Thinking level in the request (nil = none was sent, the model used its default).
    var thinkingLevel: String? = nil

    static func host(for provider: ProviderID) -> String {
        switch provider {
        case .openAI: return "api.openai.com"
        case .anthropic: return "api.anthropic.com"
        case .apple: return String(localized: "This iPhone (nothing is sent)")
        default: return provider.compatibleBaseURL?.host ?? provider.displayName
        }
    }
}

extension StoredMessage {
    var sendReport: SendReport? {
        get { sentInfoRaw.flatMap { try? JSONDecoder().decode(SendReport.self, from: $0) } }
        set { sentInfoRaw = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
}

struct SendReportView: View {
    let report: SendReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                SCSection {
                    LabeledContent(String(localized: "Provider"), value: report.provider)
                    LabeledContent(String(localized: "Model"), value: report.model)
                    LabeledContent(String(localized: "Thinking level"),
                                   value: report.thinkingLevel.flatMap(ReasoningEffort.init(rawValue:))?.title ?? String(localized: "Model default"))
                    LabeledContent(String(localized: "Server"), value: report.host)
                    LabeledContent(String(localized: "Billing"), value: report.provider == ProviderID.apple.displayName
                                   ? String(localized: "Free, on the device")
                                   : report.accessMode == AccessMode.subscription.rawValue
                                   ? String(localized: "Your subscription") : String(localized: "Your API key (metered)"))
                    LabeledContent(String(localized: "Time"), value: report.date.formatted(date: .abbreviated, time: .standard))
                } header: { Text("Sent to") }

                SCSection {
                    LabeledContent(String(localized: "Chat messages"), value: "\(report.messages)")
                    LabeledContent(String(localized: "Text"), value: String(localized: "\(report.characters) characters"))
                    if report.images > 0 { LabeledContent(String(localized: "Images"), value: "\(report.images)") }
                    if report.files > 0 { LabeledContent(String(localized: "Attached files"), value: "\(report.files)") }
                    LabeledContent(String(localized: "Personal instructions"), value: report.personalInstructions ? String(localized: "Yes") : String(localized: "No"))
                    LabeledContent(String(localized: "Memory entries"), value: "\(report.memoryItems)")
                    if report.webSearch { LabeledContent(String(localized: "Web search"), value: String(localized: "Yes")) }
                    if let optimizer = report.promptOptimizer {
                        LabeledContent(String(localized: "Prompt optimised by"), value: optimizer)
                    }
                } header: { Text("Content") }

                if let project = report.projectName {
                    SCSection {
                        if report.projectFiles.isEmpty {
                            Text("Only the file list, no file contents.").foregroundStyle(.secondary)
                        }
                        ForEach(report.projectFiles, id: \.self) { Text($0).font(.footnote.monospaced()) }
                    } header: { Text("Project \(project)") }
                }
                if !report.connectors.isEmpty {
                    SCSection {
                        ForEach(report.connectors, id: \.self) { Text($0) }
                    } header: { Text("Connectors the AI could use") } footer: {
                        Text("Connector tokens stay on this iPhone. The AI only sees tool names and results.")
                    }
                }
                SCSection {
                    Text("API keys and sign-in tokens are stored in the iOS Keychain and are only sent to their own provider. They are never part of the chat.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scScreen()
            .navigationTitle(String(localized: "Sent data"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }
}
