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

    /// The last measured size: layout asks for it often, the text rarely changes.
    final class Coordinator { var shown: NSAttributedString?; var text: NSAttributedString?; var width: CGFloat = 0; var category: UIContentSizeCategory?; var size: CGSize = .zero }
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
        guard !view.attributedText.isEqual(to: text) else { return }
        let old = view.attributedText.string
        if view.selectedRange.length > 0, text.length > view.attributedText.length, text.string.hasPrefix(old) {
            // Streaming while the user selects: append only the new part so the selection stays where it is.
            let delta = text.attributedSubstring(from: NSRange(location: view.attributedText.length, length: text.length - view.attributedText.length))
            let selection = view.selectedRange
            view.textStorage.append(delta)
            view.selectedRange = selection
        } else {
            view.attributedText = text
        }
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        var width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? (uiView.window?.bounds.width ?? 390) - 40
        let known = context.coordinator, asked = width, category = uiView.traitCollection.preferredContentSizeCategory
        if known.text === text, known.width == asked, known.category == category { return known.size }
        if hugsContent {
            let natural = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width
            width = min(width, ceil(natural) + 2)
        }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let result = CGSize(width: width, height: ceil(size.height))
        guard known.shown === text else { return result }
        known.text = text; known.width = asked; known.category = category; known.size = result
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
        let made = build(blocks, style: style)
        if keep { cache.setObject(made, forKey: key) }
        return made
    }

    static func build(_ blocks: [MarkdownBlock], style: Style) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            switch block {
            case .heading(let level, let t):
                let size: CGFloat = level == 1 ? 21 : level == 2 ? 19 : 17
                let p = paragraph(style, spacingBefore: index == 0 ? 0 : (level <= 2 ? 10 : 6), spacing: 6, lineSpacing: 2)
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
