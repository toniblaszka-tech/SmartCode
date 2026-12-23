import SwiftUI
import UIKit

/// Native iOS text selection (as in Safari or Notes): long-press or double-tap selects a word, blue handles
/// extend the selection across paragraphs, and the system edit menu offers Copy, Select All, Look Up,
/// Translate and Share. Only the selected text is copied. Read-only, never scrolls by itself.
struct SelectableTextView: UIViewRepresentable {
    let text: NSAttributedString
    var linkColor: UIColor = .link
    /// Size to the text (chat bubbles) instead of the full available width.
    var hugsContent = false

    /// Measured sizes of the current text: layout asks for them often, the text rarely changes.
    final class Coordinator {
        var shown: NSAttributedString?
        var measured: NSAttributedString?
        var category: UIContentSizeCategory?
        var sizes: [CGFloat: CGSize] = [:]
        /// The width of the last real proposal.
        var width: CGFloat?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.dataDetectorTypes = []
        view.textDragInteraction?.isEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.attributedText = text
        view.linkTextAttributes = [.foregroundColor: linkColor]
        view.accessibilityTraits = .staticText
        context.coordinator.shown = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        view.linkTextAttributes = [.foregroundColor: linkColor]
        guard context.coordinator.shown !== text else { return }
        context.coordinator.shown = text
        let storage = view.textStorage
        guard !storage.isEqual(to: text) else { return }
        if let start = Self.changedFrom(storage, text) {
            // A growing answer: only its last paragraphs are replaced, so the finished ones are not laid out again and a
            // selection stays where it is.
            let selection = view.selectedRange
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                      with: text.attributedSubstring(from: NSRange(location: start, length: text.length - start)))
            storage.endEditing()
            if selection.length > 0, NSMaxRange(selection) <= storage.length { view.selectedRange = selection }
        } else {
            view.attributedText = text
        }
        view.invalidateIntrinsicContentSize()
    }

    /// Start of the first paragraph that differs when the beginning of both texts is the same (also in its formatting).
    /// nil: replace everything.
    static func changedFrom(_ old: NSAttributedString, _ new: NSAttributedString) -> Int? {
        let a = old.string as NSString, b = new.string as NSString
        let shared = a.commonPrefix(with: b as String, options: .literal) as NSString
        var start = shared.length
        // The paragraph before can change too (the space below the last item of a list).
        for _ in 0..<3 {
            let search = NSRange(location: 0, length: max(0, start - 1))
            let newline = a.range(of: "\n", options: .backwards, range: search)
            guard newline.location != NSNotFound else { return nil }
            start = NSMaxRange(newline)
            let head = NSRange(location: 0, length: start)
            if old.attributedSubstring(from: head).isEqual(to: new.attributedSubstring(from: head)) { return start }
        }
        return nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let known = context.coordinator, category = uiView.traitCollection.preferredContentSizeCategory
        // SwiftUI also asks for the ideal and the smallest size (no width, 0, infinite). Answering with another width than the real
        // one laid out every text twice for each change – the answer then arrived in jerks.
        let real = proposal.width.flatMap { $0.isFinite && $0 > 1 ? $0 : nil }
        if let real { known.width = real }
        var width = real ?? known.width ?? (uiView.window?.bounds.width ?? 390) - 40
        let asked = width
        if known.measured !== text || known.category != category { known.measured = text; known.category = category; known.sizes = [:] }
        if let size = known.sizes[asked] { return size }
        if hugsContent {
            let natural = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width
            width = min(width, ceil(natural) + 2)
        }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let result = CGSize(width: width, height: ceil(size.height))
        // Measured before the new text arrived in the view: do not remember it.
        if known.shown === text { known.sizes[asked] = result }
        return result
    }
}

/// Builds the attributed text of consecutive Markdown text blocks (headings, paragraphs, lists, quotes) with the
/// app's typography, so one selection can span all of them.
enum MarkdownAttributed {
    struct Style: Hashable {
        var serif = false
        var primary: UIColor = .label
        var secondary: UIColor = .secondaryLabel
        var tertiary: UIColor = .tertiaryLabel
        var codeBackground: UIColor = .secondarySystemFill
        var size: CGFloat = 17
        var lineSpacing: CGFloat = 6
    }

    static func font(_ size: CGFloat, weight: UIFont.Weight = .regular, serif: Bool, textStyle: UIFont.TextStyle = .body) -> UIFont {
        var f = UIFont.systemFont(ofSize: size, weight: weight)
        if serif, let d = f.fontDescriptor.withDesign(.serif) { f = UIFont(descriptor: d, size: size) }
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: f)
    }

    private final class CacheKey: NSObject {
        let blocks: [MarkdownBlock], style: Style, category: UIContentSizeCategory
        init(_ b: [MarkdownBlock], _ s: Style, _ c: UIContentSizeCategory) { blocks = b; style = s; category = c }
        override var hash: Int { var h = Hasher(); h.combine(blocks); h.combine(style); h.combine(category); return h.finalize() }
        override func isEqual(_ o: Any?) -> Bool {
            guard let o = o as? CacheKey else { return false }
            return o.category == category && o.style == style && o.blocks == blocks
        }
    }
    @MainActor private static let cache: NSCache<CacheKey, NSAttributedString> = { let c = NSCache<CacheKey, NSAttributedString>(); c.countLimit = 400; return c }()

    /// `build`, remembered for finished text (`keep`), so a streaming answer does not format its beginning again.
    @MainActor static func text(_ blocks: [MarkdownBlock], style: Style, keep: Bool) -> NSAttributedString {
        let key = CacheKey(blocks, style, UIApplication.shared.preferredContentSizeCategory)
        if let hit = cache.object(forKey: key) { return hit }
        let made: NSAttributedString
        if !keep, blocks.count > 1, let last = blocks.last {
            // Only the block being written is new; everything before it is remembered.
            let grown = NSMutableAttributedString(attributedString: text(Array(blocks.dropLast()), style: style, keep: true))
            grown.append(NSAttributedString(string: "\n"))
            grown.append(build([last], style: style, atStart: false))
            made = grown
        } else {
            made = build(blocks, style: style)
        }
        if keep { cache.setObject(made, forKey: key) }
        return made
    }

    static func build(_ blocks: [MarkdownBlock], style: Style, atStart: Bool = true) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            switch block {
            case .heading(let level, let t):
                let size: CGFloat = level == 1 ? 21 : level == 2 ? 19 : 17
                let p = paragraph(style, spacingBefore: index == 0 && atStart ? 0 : (level <= 2 ? 10 : 6), spacing: 6, lineSpacing: 2)
                out.append(inline(t, base: font(size, weight: .semibold, serif: style.serif, textStyle: .headline), color: style.primary, style: style, paragraph: p))
            case .paragraph(let t):
                out.append(inline(t, base: font(style.size, serif: style.serif), color: style.primary, style: style,
                                  paragraph: paragraph(style, spacing: 14)))
            case .bullet(let items, let ordered):
                for (i, item) in items.enumerated() {
                    let marker = ordered ? "\(i + 1)." : "•"
                    let p = NSMutableParagraphStyle()
                    p.lineSpacing = style.lineSpacing
                    p.paragraphSpacing = i == items.count - 1 ? 14 : 8
                    p.tabStops = [NSTextTab(textAlignment: .left, location: ordered ? 26 : 20)]
                    p.defaultTabInterval = ordered ? 26 : 20
                    p.headIndent = ordered ? 26 : 20
                    let line = NSMutableAttributedString(string: marker + "\t", attributes: [
                        .font: font(style.size, serif: style.serif), .foregroundColor: style.secondary, .paragraphStyle: p])
                    line.append(inline(item, base: font(style.size, serif: style.serif), color: style.primary, style: style, paragraph: p))
                    out.append(line)
                    if i < items.count - 1 { out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: p])) }
                }
            case .quote(let t):
                let p = paragraph(style, spacing: 14)
                p.headIndent = 14
                p.firstLineHeadIndent = 14
                out.append(inline(t, base: font(style.size, serif: style.serif), color: style.secondary, style: style, paragraph: p))
            case .rule:
                out.append(NSAttributedString(string: "———", attributes: [.font: font(13, serif: false), .foregroundColor: style.tertiary,
                                                                         .paragraphStyle: paragraph(style, spacing: 14)]))
            default:
                continue
            }
            if !isLast { out.append(NSAttributedString(string: "\n")) }
        }
        return out
    }

    private static func paragraph(_ style: Style, spacingBefore: CGFloat = 0, spacing: CGFloat, lineSpacing: CGFloat? = nil) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = lineSpacing ?? style.lineSpacing
        p.paragraphSpacing = spacing
        p.paragraphSpacingBefore = spacingBefore
        return p
    }

    /// Inline Markdown (bold, italic, code, strikethrough, links) → UIKit attributes.
    static func inline(_ s: String, base: UIFont, color: UIColor, style: Style, paragraph: NSParagraphStyle) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let source = MathFormatter.inlineMath(s)
        guard let attr = try? AttributedString(markdown: source, options: options) else {
            return NSAttributedString(string: s, attributes: [.font: base, .foregroundColor: color, .paragraphStyle: paragraph])
        }
        let out = NSMutableAttributedString()
        for run in attr.runs {
            let text = String(attr[run.range].characters)
            var font = base
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color, .paragraphStyle: paragraph]
            if let intent = run.inlinePresentationIntent {
                var traits: UIFontDescriptor.SymbolicTraits = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                if !traits.isEmpty, let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)) {
                    font = UIFont(descriptor: d, size: font.pointSize)
                }
                if intent.contains(.code) {
                    font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: base.pointSize * 0.9, weight: .regular))
                    attributes[.backgroundColor] = style.codeBackground
                }
                if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            }
            if let link = run.link { attributes[.link] = link }
            attributes[.font] = font
            out.append(NSAttributedString(string: text, attributes: attributes))
        }
        return out
    }
}
