import SwiftUI
import SmartCodeKit

/// How much effort goes into an answer: a thinking level of one model, or a performance level of SmartCode's selection.
struct RunIntensity: Equatable {
    /// SmartCode's own model (automatic selection, agents); nil for a model chosen by the user.
    var tier: SmartTier?
    /// Level chosen for the model; nil = Auto.
    var choice: ReasoningEffort?

    /// nil = the request carries no level and the model uses its default.
    func effort(for model: AIModel, task: TaskProfile, deep: Bool) -> ReasoningEffort? {
        if let choice { return choice }
        if let tier, tier != .auto { return tier.effort(for: task) }
        guard model.thinkingSupport.autoChooses else { return nil }
        return AutoThinking.level(for: task, deep: deep)
    }
}

extension AppSettings {
    /// The choice for a model; also covers the setting for all models from before levels were chosen per model.
    func thinkingChoice(for modelID: String) -> ReasoningEffort? {
        (data.thinkingByModel?[modelID] ?? data.reasoningEffortRaw).flatMap(ReasoningEffort.init(rawValue:))
    }
    /// nil = Auto.
    func setThinkingChoice(_ level: ReasoningEffort?, for modelID: String) {
        data.thinkingByModel = (data.thinkingByModel ?? [:]).merging([modelID: level?.rawValue ?? "auto"]) { _, new in new }
    }

    var smartTier: SmartTier {
        get {
            if let t = data.smartTierRaw.flatMap(SmartTier.init(rawValue:)) { return t }
            // The earlier setting for all models: whoever wanted more thinking keeps it.
            return (data.reasoningEffortRaw.flatMap(ReasoningEffort.init(rawValue:)) ?? .low) >= .high ? .thinking : .auto
        }
        set { data.smartTierRaw = newValue.rawValue }
    }

    func intensity(for selection: ModelSelection) -> RunIntensity {
        switch selection {
        case .model(let id): return RunIntensity(tier: nil, choice: thinkingChoice(for: id))
        case .auto, .agent, .multiAgent, .work: return RunIntensity(tier: smartTier, choice: nil)
        case .deepResearch: return RunIntensity(tier: nil, choice: data.reasoningEffortRaw.flatMap(ReasoningEffort.init(rawValue:)))
        }
    }
}

// MARK: - Options

/// One row of the menu.
struct ThinkingOption: Identifiable, Equatable {
    var id: String
    var title: String
    /// Fits on the button.
    var shortTitle: String
    var icon: String
    var summary: String
    /// 1…4, relative within SmartCode; nil = depends on the task.
    var speed: Int?
    var thinking: Int?
    /// May use noticeably more than the standard level.
    var costsMore: Bool
}

/// What the button offers for the current selection.
@MainActor
struct ThinkingChoices {
    let options: [ThinkingOption]
    let selectedID: String
    let subtitle: String
    /// Billed per use with the user's own key (otherwise the plan's allowance is used faster).
    let metered: Bool
    let select: (String) -> Void

    var selected: ThinkingOption? { options.first { $0.id == selectedID } }

    /// nil = nothing to set: the button is hidden.
    init?(app: AppState, selection: ModelSelection) {
        let settings = app.settings
        switch selection {
        case .deepResearch: return nil
        case .model(let id):
            guard let model = app.model(id: id), model.thinkingSupport.isAdjustable else { return nil }
            let levels = model.thinkingSupport.levels
            options = [Self.auto(model)] + levels.map(\.option)
            // A stored level the model does not (or no longer) support is shown as what is really sent.
            selectedID = settings.thinkingChoice(for: id).flatMap(model.thinkingSupport.nearest)?.rawValue ?? "auto"
            subtitle = model.displayName
            metered = model.accessMode == .api
            select = { settings.setThinkingChoice(ReasoningEffort(rawValue: $0), for: id) }
        case .auto, .agent, .multiAgent, .work:
            options = SmartTier.allCases.map(\.option)
            selectedID = settings.smartTier.rawValue
            subtitle = "SmartCode"
            metered = !app.usableModels.isEmpty && app.usableModels.allSatisfy { $0.accessMode == .api }
            select = { if let t = SmartTier(rawValue: $0) { settings.smartTier = t } }
        }
    }

    private static func auto(_ model: AIModel) -> ThinkingOption {
        ThinkingOption(id: "auto", title: "Auto", shortTitle: "Auto", icon: "sparkles",
                       summary: model.thinkingSupport.autoChooses ? String(localized: "Chooses the level that fits your question.")
                                                                  : String(localized: "Uses the model's own default."),
                       speed: nil, thinking: nil, costsMore: false)
    }
}

extension ReasoningEffort {
    var title: String {
        switch self {
        case .off: return "Instant"
        case .minimal: return String(localized: "Minimal")
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        case .xhigh: return String(localized: "Extra high")
        case .max: return String(localized: "Max")
        }
    }
    var icon: String {
        switch self {
        case .off: return "bolt"
        case .minimal: return "hare"
        case .low: return "gauge.with.dots.needle.0percent"
        case .medium: return "gauge.with.dots.needle.33percent"
        case .high: return "gauge.with.dots.needle.67percent"
        case .xhigh: return "gauge.with.dots.needle.100percent"
        case .max: return "flame"
        }
    }

    fileprivate var option: ThinkingOption {
        let o: (String, Int, Int) = switch self {
        case .off: (String(localized: "Answers at once, without thinking first."), 4, 0)
        case .minimal: (String(localized: "Barely thinks – very fast."), 4, 1)
        case .low: (String(localized: "Little thinking for everyday questions."), 3, 1)
        case .medium: (String(localized: "Balance of speed and quality."), 3, 2)
        case .high: (String(localized: "Analyses difficult tasks more thoroughly."), 2, 3)
        case .xhigh: (String(localized: "Thinks for a long time about hard problems."), 1, 4)
        case .max: (String(localized: "The most this model can do."), 1, 4)
        }
        return ThinkingOption(id: rawValue, title: title, shortTitle: self == .xhigh ? String(localized: "Extra") : title, icon: icon,
                              summary: o.0, speed: o.1, thinking: o.2, costsMore: self >= .high)
    }
}

extension SmartTier {
    fileprivate var option: ThinkingOption {
        let o: (String, String, String, Int?, Int?) = switch self {
        case .instant: ("Instant", "bolt", String(localized: "A fast model answers at once."), 4, 0)
        case .auto: ("Auto", "sparkles", String(localized: "Chooses model, thinking and tools for you."), nil, nil)
        case .thinking: ("Thinking", "brain", String(localized: "A strong model thinks thoroughly."), 2, 3)
        case .pro: ("Pro", "checkmark.seal", String(localized: "Thinks longer; a second pass checks the answer."), 1, 4)
        case .max: ("Max", "flame", String(localized: "Highest level; big tasks go to several agents."), 1, 4)
        }
        return ThinkingOption(id: rawValue, title: o.0, shortTitle: o.0, icon: o.1, summary: o.2, speed: o.3, thinking: o.4,
                              costsMore: self >= .thinking)
    }
}

// MARK: - Button and menu

/// Next to the send button: shows the level of the next message and opens the menu above it.
struct ThinkingButton: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    let selection: ModelSelection
    @State private var shown = SmartCodeApp.isUITestingShared && ProcessInfo.processInfo.arguments.contains("-open-thinking-menu")

    private static let isNarrow = UIScreen.main.bounds.width < 380

    var body: some View {
        if let choices = ThinkingChoices(app: app, selection: selection), let current = choices.selected {
            Button {
                Haptics.tap()
                shown = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: current.icon)
                        .font(.system(size: 13, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                    // The smallest iPhones need the room for the text field; there the symbol shows the level.
                    if !Self.isNarrow {
                        Text(current.shortTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                            .contentTransition(.opacity)
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .frame(minWidth: 34, minHeight: 34, maxHeight: 34)
                .background(Capsule().fill(theme.surfaceRaised))
                .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle())
            .motion(.quick, value: current.id)
            .accessibilityLabel(String(localized: "Thinking level"))
            .accessibilityValue(current.title)
            .accessibilityHint(String(localized: "Applies to your next message"))
            .accessibilityIdentifier("thinkingButton")
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                ThinkingMenu(choices: choices) { id in
                    Haptics.selection()
                    AnimationManager.animate(.quick) { choices.select(id) }
                    shown = false
                }
                .presentationCompactAdaptation(.popover)
                .presentationBackground {
                    // The surface of cards on the page colour: also in dark themes the menu stands out from the chat.
                    ZStack { theme.pageBackground; theme.surface }
                }
            }
        }
    }
}

private struct ThinkingMenu: View {
    @Environment(\.appTheme) private var theme
    let choices: ThinkingChoices
    let onSelect: (String) -> Void

    var body: some View {
        // Small screens with an open keyboard: the list scrolls, otherwise it is as high as its content.
        ViewThatFits(in: .vertical) {
            list
            ScrollView { list }
        }
        .frame(width: 304)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("thinkingMenu")
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Thinking level").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                Text(choices.subtitle).font(.system(size: 12)).foregroundStyle(theme.textSecondary).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(choices.options) { option in
                row(option, isSelected: option.id == choices.selectedID)
            }
            if choices.options.contains(where: \.costsMore) {
                Label(choices.metered ? String(localized: "More thinking uses more tokens and can raise your API costs.")
                                      : String(localized: "More thinking uses up your plan's allowance faster."),
                      systemImage: "circle.fill")
                    .labelStyle(CostNoteStyle())
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
        }
        .padding(.bottom, 12)
        .padding(.horizontal, 6)
    }

    private func row(_ o: ThinkingOption, isSelected: Bool) -> some View {
        Button { onSelect(o.id) } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: o.icon)
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 22, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(o.title).font(.system(size: 15, weight: .medium))
                        if o.costsMore {
                            Circle().fill(theme.markTint).frame(width: 6, height: 6)
                        }
                    }
                    Text(o.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let speed = o.speed, let thinking = o.thinking {
                        HStack(spacing: 12) {
                            Meter(title: String(localized: "Speed"), value: speed)
                            Meter(title: String(localized: "Thinking"), value: thinking)
                        }
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.markTint)
                    .opacity(isSelected ? 1 : 0)
                    .padding(.top, 3)
            }
            .foregroundStyle(theme.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isSelected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(o))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("thinking-\(o.id)")
    }

    private func spoken(_ o: ThinkingOption) -> String {
        var parts = [o.title, o.summary]
        if let s = o.speed { parts.append(String(localized: "Speed \(s) of 4")) }
        if let t = o.thinking { parts.append(String(localized: "Thinking \(t) of 4")) }
        if o.costsMore { parts.append(choices.metered ? String(localized: "Can raise your API costs") : String(localized: "Uses up your allowance faster")) }
        return parts.joined(separator: ". ")
    }

    private struct Meter: View {
        @Environment(\.appTheme) private var theme
        let title: String
        let value: Int
        var body: some View {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11)).foregroundStyle(theme.textSecondary)
                HStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule().fill(i < value ? AnyShapeStyle(theme.markTint) : AnyShapeStyle(theme.text.opacity(0.16))).frame(width: 9, height: 3)
                    }
                }
            }
        }
    }

    private struct CostNoteStyle: LabelStyle {
        @Environment(\.appTheme) private var theme
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                configuration.icon.font(.system(size: 6)).foregroundStyle(theme.markTint)
                configuration.title.fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Settings of a provider: which levels an own model (custom server) supports.
struct ThinkingOverrideEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.appTheme) private var theme
    let model: AIModel

    private var levels: Set<String> { Set(app.settings.data.thinkingOverrides?[model.id] ?? model.thinkingSupport.levels.map(\.rawValue)) }

    var body: some View {
        DisclosureGroup {
            ForEach(ReasoningEffort.allCases, id: \.rawValue) { level in
                Toggle(isOn: Binding(get: { levels.contains(level.rawValue) }, set: { on in
                    var new = levels
                    if on { new.insert(level.rawValue) } else { new.remove(level.rawValue) }
                    save(ReasoningEffort.allCases.map(\.rawValue).filter(new.contains))
                })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(level.title)
                        Text(verbatim: level.rawValue).font(.caption.monospaced()).foregroundStyle(theme.textSecondary)
                    }
                }
            }
            if app.settings.data.thinkingOverrides?[model.id] != nil {
                Button(String(localized: "Reset")) { save(nil) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Thinking levels"))
                Text(levels.count > 1 ? ReasoningEffort.allCases.filter { levels.contains($0.rawValue) }.map(\.title).joined(separator: ", ")
                                      : String(localized: "Not adjustable"))
                    .font(.caption).foregroundStyle(theme.textSecondary)
            }
        }
    }

    private func save(_ new: [String]?) {
        var all = app.settings.data.thinkingOverrides ?? [:]
        all[model.id] = new
        app.settings.data.thinkingOverrides = all.isEmpty ? nil : all
        Task { await app.refreshModels() }
    }
}
