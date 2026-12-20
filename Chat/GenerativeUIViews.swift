import SwiftUI
import Charts
import QuickLook
import UIKit
import CryptoKit
import SmartCodeKit

// MARK: - Edits of generated content (kept per account space, with the chat's component data)

/// User edits of file cards and writing blocks. The original stays in the message; the edit is stored
/// next to it (keyed by a hash of the component data) so reopening the chat shows the edited version.
@MainActor
enum GenerativeEdits {
    static func key(_ raw: String) -> String {
        "smartui.edit." + SHA256.hash(data: Data(raw.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    static func load(_ raw: String, defaults: UserDefaults) -> String? { defaults.string(forKey: key(raw)) }
    static func save(_ text: String?, raw: String, defaults: UserDefaults) {
        if let text, text.utf8.count <= 300_000 { defaults.set(text, forKey: key(raw)) } else { defaults.removeObject(forKey: key(raw)) }
    }
}

// MARK: - Real files

@MainActor
enum GeneratedFileMaker {
    /// Builds the real file and writes it to the caches folder. Returns its URL.
    static func make(_ file: UIFile, content: String) throws -> URL {
        var f = file
        f.content = content
        let data: Data
        if f.format == .pdf {
            data = pdf(html: UIFileBuilder.pdfHTML(f))
            guard !data.isEmpty else { throw AIProviderError.invalidFile(String(localized: "The PDF could not be created.")) }
        } else {
            data = try UIFileBuilder.build(f)
        }
        let hash = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GeneratedFiles", isDirectory: true).appendingPathComponent(hash, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(f.name)
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        return url
    }

    /// A4 PDF from HTML with real pagination (selectable text, links).
    static func pdf(html: String) -> Data {
        let formatter = UIMarkupTextPrintFormatter(markupText: html)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        renderer.setValue(NSValue(cgRect: page), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: page.insetBy(dx: 52, dy: 56)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, page, [kCGPDFContextCreator as String: "SmartCode"])
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        let bounds = UIGraphicsGetPDFContextBounds()
        for i in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: i, in: bounds)
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    static func symbol(_ format: UIFile.Format) -> String {
        switch format {
        case .pdf: return "doc.richtext.fill"
        case .docx: return "doc.text.fill"
        case .xlsx: return "tablecells.fill"
        case .csv: return "tablecells"
        case .md: return "text.alignleft"
        case .txt: return "doc.plaintext.fill"
        case .html: return "globe"
        case .json: return "curlybraces"
        case .svg: return "photo.fill"
        }
    }

    static func tint(_ format: UIFile.Format) -> Color {
        switch format {
        case .pdf: return Color(hex: "D9534F")
        case .docx: return Color(hex: "2B6CD4")
        case .xlsx, .csv: return Color(hex: "1F8A4C")
        case .html: return Color(hex: "E07A2E")
        case .json, .md, .txt: return Color(hex: "6E6E73")
        case .svg: return Color(hex: "8E5BD8")
        }
    }
}

/// "Save to Files" for a generated file.
struct DocumentExporter: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

// MARK: - File card

struct FileCardView: View {
    @Environment(\.appTheme) private var theme
    @Environment(AppState.self) private var app
    let file: UIFile
    let raw: String
    @State private var url: URL?
    @State private var size: Int?
    @State private var error: String?
    @State private var content: String?
    @State private var preview: URL?
    @State private var exporting = false
    @State private var sharing = false
    @State private var editing = false
    @State private var draft = ""

    private var currentContent: String { content ?? file.content }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(GeneratedFileMaker.tint(file.format).opacity(0.14))
                Image(systemName: GeneratedFileMaker.symbol(file.format))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(GeneratedFileMaker.tint(file.format))
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Group {
                    if let error {
                        Text(error).foregroundStyle(theme.negative)
                    } else if let size {
                        Text("\(file.format.displayName) · \(FileInspector.formatBytes(size))")
                    } else {
                        Text(String(localized: "Creating file…"))
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .contentTransition(.opacity)
            }
            Spacer(minLength: 4)
            if url == nil && error == nil {
                ProgressView().controlSize(.small)
            } else {
                Button { if url != nil { Haptics.tap(); exporting = true } } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(url == nil)
                .accessibilityLabel(String(localized: "Save to Files"))
                Menu {
                    Button { preview = url } label: { Label(String(localized: "Preview"), systemImage: "eye") }
                    Button { sharing = true } label: { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
                    Button { exporting = true } label: { Label(String(localized: "Save to Files"), systemImage: "folder") }
                    if file.format.editableAsText {
                        Button { draft = currentContent; editing = true } label: { Label(String(localized: "Edit"), systemImage: "pencil") }
                    }
                    if content != nil {
                        Button(role: .destructive) { restore() } label: { Label(String(localized: "Restore original"), systemImage: "arrow.uturn.backward") }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
                .disabled(url == nil)
                .accessibilityLabel(String(localized: "More"))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 420, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.hairline))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { if let url { Haptics.tap(); preview = url } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("fileCard")
        .quickLookPreview($preview)
        .sheet(isPresented: $exporting) { if let url { DocumentExporter(url: url) } }
        .sheet(isPresented: $sharing) { if let url { ActivityShareSheet(items: [url]).presentationDetents([.medium, .large]) } }
        .sheet(isPresented: $editing) { editor }
        .task(id: currentContent) { build() }
        .onAppear { if content == nil { content = GenerativeEdits.load(raw, defaults: app.space.defaults) } }
        .smoothAppear()
    }

    private var editor: some View {
        NavigationStack {
            TextEditor(text: $draft)
                .font(.system(size: 15, design: file.format == .md || file.format == .pdf || file.format == .docx ? .default : .monospaced))
                .padding(.horizontal, 12)
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save")) {
                            content = draft
                            saveEdit(draft)
                            editing = false
                        }
                    }
                }
        }
    }

    private func saveEdit(_ text: String) {
        GenerativeEdits.save(text == file.content ? nil : text, raw: raw, defaults: app.space.defaults)
    }

    private func restore() {
        content = nil
        GenerativeEdits.save(nil, raw: raw, defaults: app.space.defaults)
    }

    private func build() {
        do {
            let made = try GeneratedFileMaker.make(file, content: currentContent)
            url = made
            size = (try? FileManager.default.attributesOfItem(atPath: made.path)[.size] as? Int) ?? nil
            error = nil
        } catch {
            url = nil
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Writing block

struct WritingBlockView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicUISubmit) private var submit
    @Environment(\.openURL) private var openURL
    @Environment(AppState.self) private var app
    let writing: UIWriting
    let raw: String
    @State private var text: String?
    @State private var editing = false
    @State private var copied = false
    @State private var shareItem: ExportFile?
    @FocusState private var focused: Bool

    private var current: String { text ?? writing.text }

    private var kindLabel: String {
        switch writing.kind {
        case .email: return String(localized: "E-mail")
        case .letter: return String(localized: "Letter")
        case .application: return String(localized: "Application")
        case .message: return String(localized: "Message")
        case .post: return String(localized: "Post")
        case .prompt: return String(localized: "Prompt")
        case .document: return String(localized: "Text")
        }
    }

    private var kindSymbol: String {
        switch writing.kind {
        case .email: return "envelope"
        case .letter, .application: return "doc.text"
        case .message: return "bubble.left"
        case .post: return "megaphone"
        case .prompt: return "sparkles"
        case .document: return "text.alignleft"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: kindSymbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.textSecondary)
                Text(writing.header.title ?? kindLabel).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if text != nil {
                    Text(String(localized: "Edited")).font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                }
                Spacer()
                Button { withAnimation(.snappy) { editing.toggle(); focused = editing } } label: {
                    Text(editing ? String(localized: "Done") : String(localized: "Edit")).font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderless)
            }
            if writing.recipient != nil || writing.subject != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let to = writing.recipient { field(String(localized: "To"), to) }
                    if let subject = writing.subject { field(String(localized: "Subject"), subject) }
                }
                Rectangle().fill(theme.hairline).frame(height: 1)
            }
            if editing {
                TextEditor(text: Binding(get: { current }, set: { text = $0 }))
                    .focused($focused)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180)
                    .onChange(of: focused) { _, isFocused in if !isFocused { persist() } }
            } else {
                Text(current)
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(theme.hairline).frame(height: 1)
            HStack(spacing: 4) {
                action(copied ? "checkmark" : "doc.on.doc", String(localized: "Copy")) { copy() }
                if writing.kind == .email { action("paperplane", String(localized: "Mail")) { mail() } }
                Menu {
                    Button { share(Data(current.utf8), "txt") } label: { Label(String(localized: "Text file"), systemImage: "doc.plaintext") }
                    Button { share(UIFileBuilder.docx(markdown: current, title: writing.header.title), "docx") } label: {
                        Label("Word", systemImage: "doc.text")
                    }
                    Button { share(GeneratedFileMaker.pdf(html: MarkdownHTML.document(title: writing.header.title ?? kindLabel,
                                                                                         body: MarkdownHTML.render(current))), "pdf") } label: {
                        Label("PDF", systemImage: "doc.richtext")
                    }
                    ShareLink(item: current) { Label(String(localized: "Share text"), systemImage: "square.and.arrow.up") }
                } label: { actionLabel("square.and.arrow.up", String(localized: "Share")) }
                if let submit {
                    Menu {
                        ForEach(Array(revisions.enumerated()), id: \.offset) { _, revision in
                            Button(revision.0) { submit(revisionMessage(revision.1)) }
                        }
                    } label: { actionLabel("wand.and.stars", String(localized: "Revise")) }
                }
                Spacer()
                if text != nil {
                    Button { text = nil; GenerativeEdits.save(nil, raw: raw, defaults: app.space.defaults) } label: {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Restore original"))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hairline))
        .sheet(item: $shareItem) { f in ActivityShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
        .onAppear { if text == nil { text = GenerativeEdits.load(raw, defaults: app.space.defaults) } }
        .accessibilityIdentifier("writingBlock")
        .smoothAppear()
    }

    private var revisions: [(String, String)] {
        [(String(localized: "Shorter"), String(localized: "shorter and more concise")),
         (String(localized: "More formal"), String(localized: "more formal")),
         (String(localized: "Friendlier"), String(localized: "friendlier and warmer")),
         (String(localized: "Fix spelling and grammar"), String(localized: "with spelling and grammar corrected, otherwise unchanged")),
         (String(localized: "Translate to English"), String(localized: "translated into English"))]
    }

    private func revisionMessage(_ instruction: String) -> String {
        String(localized: "Please rewrite this text \(instruction) and return it again as a writing block:") + "\n\n" + current
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 13)).foregroundStyle(theme.textTertiary).frame(width: 64, alignment: .leading)
            Text(value).font(.system(size: 14)).textSelection(.enabled)
        }
    }

    private func actionLabel(_ symbol: String, _ title: String) -> some View {
        Label(title, systemImage: symbol)
            .labelStyle(.iconOnly)
            .font(.system(size: 15))
            .foregroundStyle(theme.textSecondary)
            .frame(width: 36, height: 32)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }

    private func action(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { actionLabel(symbol, title) }.buttonStyle(.plain)
    }

    private func persist() {
        GenerativeEdits.save(text == writing.text ? nil : text, raw: raw, defaults: app.space.defaults)
    }

    private func copy() {
        UIPasteboard.general.string = current
        Haptics.tap()
        withAnimation(.snappy) { copied = true }
        Task { try? await Task.sleep(nanoseconds: 1_400_000_000); withAnimation(.snappy) { copied = false } }
    }

    private func mail() {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = writing.recipient.flatMap { $0.contains("@") ? $0 : nil } ?? ""
        c.queryItems = [URLQueryItem(name: "subject", value: writing.subject ?? ""), URLQueryItem(name: "body", value: current)]
        if let url = c.url { openURL(url) }
    }

    private func share(_ data: Data, _ ext: String) {
        let base = (writing.header.title ?? writing.subject ?? kindLabel)
        let name = UIFile.safeName(base, title: nil, format: UIFile.Format(rawValue: ext) ?? .txt)
        guard let url = DynamicExport.write(data, name: name) else { return }
        shareItem = ExportFile(url: url)
    }
}

// MARK: - Quiz and flashcards

struct QuizComponentView: View {
    @Environment(\.appTheme) private var theme
    let quiz: UIQuiz
    @State private var index = 0
    @State private var chosen: [Int: Int] = [:]
    @State private var flipped = false

    var body: some View {
        if quiz.isFlashcards { flashcards } else { questions }
    }

    private var questions: some View {
        let finished = index >= quiz.questions.count
        let score = quiz.questions.indices.filter { chosen[$0] == quiz.questions[$0].answer }.count
        return VStack(alignment: .leading, spacing: 12) {
            if finished {
                VStack(spacing: 8) {
                    Text("\(score) / \(quiz.questions.count)").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(String(localized: "correct answers")).font(.system(size: 14)).foregroundStyle(theme.textSecondary)
                    Button(String(localized: "Start again")) { withAnimation(.snappy) { chosen = [:]; index = 0 } }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                let q = quiz.questions[index]
                HStack {
                    Text(String(localized: "Question \(index + 1) of \(quiz.questions.count)"))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.textTertiary)
                    Spacer()
                    ProgressView(value: Double(index), total: Double(quiz.questions.count)).frame(width: 80).tint(theme.accent)
                }
                Text(q.question).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, option in
                    Button {
                        guard chosen[index] == nil else { return }
                        withAnimation(.snappy) { chosen[index] = i }
                        if i == q.answer { Haptics.success() } else { Haptics.warning() }
                    } label: {
                        HStack {
                            Text(option).font(.system(size: 15)).multilineTextAlignment(.leading).foregroundStyle(.primary)
                            Spacer()
                            if let c = chosen[index], i == q.answer || i == c {
                                Image(systemName: i == q.answer ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(i == q.answer ? theme.positive : theme.negative)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(fill(i, q), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.hairline))
                    }
                    .buttonStyle(.plain)
                }
                if chosen[index] != nil {
                    if let explanation = q.explanation {
                        Text(explanation).font(.system(size: 14)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(index + 1 < quiz.questions.count ? String(localized: "Next question") : String(localized: "Show result")) {
                        withAnimation(.snappy) { index += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.controlTint)
                }
            }
        }
    }

    private func fill(_ i: Int, _ q: UIQuiz.Question) -> Color {
        guard let c = chosen[index] else { return theme.surfaceRaised.opacity(0.5) }
        if i == q.answer { return theme.positive.opacity(0.16) }
        if i == c { return theme.negative.opacity(0.16) }
        return theme.surfaceRaised.opacity(0.3)
    }

    private var flashcards: some View {
        let card = quiz.cards[min(index, quiz.cards.count - 1)]
        return VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.surfaceRaised.opacity(0.6))
                Text(flipped ? card.back : card.front)
                    .font(.system(size: flipped ? 16 : 19, weight: flipped ? .regular : .semibold))
                    .multilineTextAlignment(.center)
                    .padding(18)
                    .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
            }
            .frame(minHeight: 150)
            .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
            .onTapGesture { Haptics.tap(); withAnimation(.spring(duration: 0.45)) { flipped.toggle() } }
            .accessibilityLabel(flipped ? card.back : card.front)
            .accessibilityHint(String(localized: "Tap to turn the card"))
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left") }.disabled(index == 0)
                Spacer()
                Text("\(index + 1) / \(quiz.cards.count)").font(.system(size: 13).monospacedDigit()).foregroundStyle(theme.textSecondary)
                Spacer()
                Button { move(1) } label: { Image(systemName: "chevron.right") }.disabled(index + 1 >= quiz.cards.count)
            }
            .buttonStyle(.bordered)
        }
    }

    private func move(_ delta: Int) {
        flipped = false
        withAnimation(.snappy) { index = max(0, min(quiz.cards.count - 1, index + delta)) }
    }
}

// MARK: - Calculator chart

struct CalculatorChartView: View {
    @Environment(\.appTheme) private var theme
    let chart: UICalculatorChart
    let values: [String: Double]

    private struct Point: Identifiable { let id: Int; let series: String; let x: Double; let y: Double }

    var body: some View {
        let data = chart.points(values)
        let points = data.enumerated().flatMap { si, s in s.points.enumerated().map { Point(id: si * 10_000 + $0.offset, series: s.name, x: $0.element.x, y: $0.element.y) } }
        let names = data.map(\.name)
        if points.isEmpty {
            Text(String(localized: "No chart for these values.")).font(.system(size: 13)).foregroundStyle(theme.textTertiary)
        } else {
            Chart(points) { p in
                switch chart.style {
                case .bar:
                    BarMark(x: .value(chart.xLabel ?? chart.variable, p.x), y: .value("y", p.y))
                        .foregroundStyle(by: .value("Series", p.series))
                case .area:
                    AreaMark(x: .value(chart.xLabel ?? chart.variable, p.x), y: .value("y", p.y), stacking: .unstacked)
                        .foregroundStyle(by: .value("Series", p.series))
                        .opacity(0.25)
                        .interpolationMethod(.monotone)
                    LineMark(x: .value(chart.xLabel ?? chart.variable, p.x), y: .value("y", p.y))
                        .foregroundStyle(by: .value("Series", p.series))
                        .interpolationMethod(.monotone)
                case .line:
                    LineMark(x: .value(chart.xLabel ?? chart.variable, p.x), y: .value("y", p.y))
                        .foregroundStyle(by: .value("Series", p.series))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                }
            }
            .chartForegroundStyleScale(domain: names, range: Array(theme.chartPalette.prefix(max(1, names.count))))
            .chartLegend(names.count > 1 ? .visible : .hidden)
            .chartXAxisLabel(chart.xLabel ?? "")
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(theme.hairline)
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(UINumber.compact(v) + (chart.unit.map { " " + $0 } ?? "")).font(.system(size: 10)) }
                    }
                }
            }
            .frame(height: 210)
            .animation(.snappy(duration: 0.25), value: values)
            .accessibilityIdentifier("calculatorChart")
        }
    }
}
