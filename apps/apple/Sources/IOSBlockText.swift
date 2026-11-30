import MemoCardCore
import SwiftMath
import SwiftUI

/// Visible characters map back to their source ranges. Editing bold text or a link
/// changes its label while retaining the surrounding Markdown and link destination.
private struct BlockTextLayout {
    let output = NSMutableAttributedString()
    var offsets: [NSRange] = []
    let source: String

    init(_ source: String, font: UIFont, height: CGFloat, color: UIColor, literal: Bool) {
        self.source = source
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        let base: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            .baselineOffset: (height - font.lineHeight) / 2,
        ]
        let ns = source as NSString
        func append(_ text: String, _ range: NSRange, _ attributes: [NSAttributedString.Key: Any]) {
            let length = text.utf16.count
            output.append(NSAttributedString(string: text, attributes: attributes))
            if length == range.length {
                offsets += (0..<length).map { .init(location: range.location + $0, length: 1) }
            } else {
                offsets += Array(repeating: range, count: length)
            }
        }
        func markdown(_ region: NSRange, _ extra: [NSAttributedString.Key: Any] = [:]) {
            let raw = ns.substring(with: region)
            let attributes = base.merging(extra) { _, new in new }
            guard !literal,
                let parsed = try? AttributedString(
                    markdown: raw,
                    options: .init(
                        interpretedSyntax: .inlineOnlyPreservingWhitespace, appliesSourcePositionAttributes: true))
            else {
                append(raw, region, attributes)
                return
            }
            for run in parsed.runs {
                let text = String(parsed[run.range].characters)
                guard let position = run.markdownSourcePosition, let span = Range(position, in: raw) else { continue }
                var range = NSRange(span, in: raw)
                range.location += region.location
                var style = attributes
                if let intent = run.inlinePresentationIntent {
                    style[.font] = IOSTypography.emphasizing(attributes[.font] as? UIFont ?? font,
                        bold: intent.contains(.stronglyEmphasized), italic: intent.contains(.emphasized))
                    if intent.contains(.code) {
                        style[.font] = UIFont.monospacedSystemFont(ofSize: max(10, font.pointSize - 2), weight: .regular)
                        style[.backgroundColor] = UIColor.secondarySystemFill
                    }
                    if intent.contains(.strikethrough) { style[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                }
                if let link = run.link { style[.link] = link }
                append(text, range, style)
            }
        }
        let whole = NSRange(location: 0, length: ns.length)
        guard !literal else {
            append(source, whole, base)
            return
        }
        var cursor = 0
        for match in Self.extensions.matches(in: source, range: whole) {
            markdown(NSRange(location: cursor, length: match.range.location - cursor))
            let token = ns.substring(with: match.range)
            if token.hasPrefix("[[") {
                let parts = token.dropFirst(2).dropLast(2).components(separatedBy: "|")
                let label = parts.last ?? ""
                let target = MarkdownTarget.readerSource(token)
                let url = (try? AttributedString(markdown: target))?.runs.first?.link
                var attributes = base
                attributes[.link] = url
                let end = NSMaxRange(match.range) - 2
                append(label, NSRange(location: end - label.utf16.count, length: label.utf16.count), attributes)
            } else if token.hasPrefix("$") {
                var math = MathImage(
                    latex: String(token.dropFirst().dropLast()), fontSize: font.pointSize, textColor: color, labelMode: .text)
                if let image = math.asImage().1 {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = CGRect(origin: CGPoint(x: 0, y: font.descender), size: image.size)
                    var attributes = base
                    attributes[.attachment] = attachment
                    append("\u{fffc}", match.range, attributes)
                } else {
                    append(token, match.range, base)
                }
            } else if match.range(at: 2).location != NSNotFound {
                let tag = ns.substring(with: match.range(at: 2)).lowercased()
                var style: [NSAttributedString.Key: Any] = [:]
                switch tag {
                case "mark": style[.backgroundColor] = UIColor.systemYellow.withAlphaComponent(0.35)
                case "strong", "b": style[.font] = IOSTypography.emphasizing(font, bold: true)
                case "em", "i": style[.font] = IOSTypography.emphasizing(font, italic: true)
                case "u": style[.underlineStyle] = NSUnderlineStyle.single.rawValue
                default:
                    style[.font] = font.withSize(font.pointSize * 0.75)
                    style[.baselineOffset] = tag == "sup" ? font.pointSize * 0.35 : -font.pointSize * 0.15
                }
                markdown(match.range(at: 3), style)
            } else {
                markdown(match.range)
            }
            cursor = NSMaxRange(match.range)
        }
        markdown(NSRange(location: cursor, length: ns.length - cursor))
    }
    private static let extensions = try! NSRegularExpression(
        pattern: #"(`+)[^\n]*?\1|\[\[[^\]\n]+\]\]|\$(?!\$)[^$\n]+\$|<(mark|u|sub|sup|strong|b|em|i)>([^\n]*?)</\2>"#,
        options: .caseInsensitive)

    func range(_ visible: NSRange) -> NSRange {
        let i = min(visible.location, offsets.count)
        if visible.length == 0 {
            let p = i > 0 ? NSMaxRange(offsets[i - 1]) : offsets.first?.location ?? 0
            return NSRange(location: p, length: 0)
        }
        let last = min(NSMaxRange(visible), offsets.count) - 1
        guard last >= i else { return NSRange(location: source.utf16.count, length: 0) }
        return NSUnionRange(offsets[i], offsets[last])
    }
    func replacing(_ visible: NSRange, with replacement: String) -> (String, Int) {
        if replacement.isEmpty && visible.length == offsets.count { return ("", 0) }
        let edited = NSMutableString(string: source)
        let insert = range(visible).location
        var removals = IndexSet()
        for r in offsets[visible.location..<NSMaxRange(visible)] {
            removals.insert(integersIn: r.location..<NSMaxRange(r))
        }
        for span in removals.rangeView.reversed() { edited.deleteCharacters(in: NSRange(span)) }
        edited.insert(replacement, at: insert)
        return (edited as String, insert + replacement.utf16.count)
    }
}

struct IOSBlockText: UIViewRepresentable {
    let value: String
    let font: UIFont
    let height: CGFloat
    let color: UIColor
    let tags: [String: String]
    let literal: Bool
    let editing: Bool
    let caret: Int
    let tap: CGPoint?
    let change: (String, Int) -> Void
    let encode: (String) -> String
    let format: (Int) -> IOSNoteBlocks.InlineFormat?
    let select: (NSRange) -> Void
    let enter: ((NSRange) -> Void)?
    let merge: () -> Bool
    let begin: (CGPoint, URL?) -> Void
    let finish: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> InlineTagTextView {
        let view = BlockInputView()
        view.merge = { [weak coordinator = context.coordinator] in coordinator?.owner.merge() ?? false }
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        context.coordinator.tapGesture = tap
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityIdentifier = "editor-body"
        view.accessibilityLabel = "笔记正文"
        view.delegate = context.coordinator
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InlineTagTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let h = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: max(height, ceil(h)))
    }
    func updateUIView(_ view: InlineTagTextView, context: Context) {
        let c = context.coordinator
        let previous = c.owner
        c.owner = self
        guard view.markedTextRange == nil else { return }
        if c.layout == nil || c.layout?.source != value || previous.font != font || previous.color != color
            || previous.height != height || previous.tags != tags || previous.literal != literal
        {
            let layout = BlockTextLayout(value, font: font, height: height, color: color, literal: literal)
            view.inlineTagLayoutManager.decorate(
                layout.output, spans: editableInlineTags(in: layout.output.string), colors: tags)
            c.styling = true
            let selection = view.selectedRange
            if !view.textStorage.isEqual(to: layout.output) { view.textStorage.setAttributedString(layout.output) }
            view.typingAttributes = [.font: font, .foregroundColor: color]
            c.layout = layout
            c.pendingLayout = nil
            if editing {
                let pos = layout.offsets.prefix { NSMaxRange($0) <= caret }.count
                view.selectedRange = NSRange(location: pos, length: min(selection.length, layout.offsets.count - pos))
            }
            c.styling = false
            view.invalidateIntrinsicContentSize()
        }
        c.tapGesture?.isEnabled = !editing
        view.linkTextAttributes = [.foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue]
        if view.isEditable != editing { view.isEditable = editing }
        if view.isSelectable != editing { view.isSelectable = editing }
        view.textDragInteraction?.isEnabled = editing
        if !editing, let drop = view.textDropInteraction, drop.view === view { view.removeInteraction(drop) }
        if !editing { c.didFocus = false }
        if editing && !c.didFocus {
            c.didFocus = true
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window != nil, c.owner.editing else { return }
                view.becomeFirstResponder()
                if let tap, let p = view.closestPosition(to: tap) {
                    view.selectedTextRange = view.textRange(from: p, to: p)
                }
            }
        }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: IOSBlockText
        fileprivate var layout: BlockTextLayout?
        fileprivate var pendingLayout: BlockTextLayout?
        weak var tapGesture: UITapGestureRecognizer?
        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView else { return }
            let point = gesture.location(in: view)
            var fraction: CGFloat = 0
            let at = view.layoutManager.characterIndex(
                for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
            let link =
                at < view.textStorage.length ? view.textStorage.attribute(.link, at: at, effectiveRange: nil) as? URL : nil
            owner.begin(point, link)
        }
        var didFocus = false, styling = false
        init(_ owner: IOSBlockText) { self.owner = owner }
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n", view.markedTextRange == nil, let enter = owner.enter, let layout {
                enter(layout.range(range))
                return false
            }
            return true
        }
        func textViewDidChange(_ view: UITextView) {
            guard !styling, view.markedTextRange == nil, let layout = pendingLayout ?? layout else { return }
            let old = layout.output.string as NSString
            let new = (view.text ?? "") as NSString
            guard !old.isEqual(to: new as String) else { return }
            var start = 0
            var oldEnd = old.length
            var newEnd = new.length
            while start < min(oldEnd, newEnd), old.character(at: start) == new.character(at: start) { start += 1 }
            while oldEnd > start, newEnd > start, old.character(at: oldEnd - 1) == new.character(at: newEnd - 1) {
                oldEnd -= 1
                newEnd -= 1
            }
            // A common UTF-16 prefix may end between an emoji's surrogate pair.
            if start > 0, start < old.length, CFStringIsSurrogateLowCharacter(old.character(at: start)) { start -= 1 }
            if oldEnd < old.length, CFStringIsSurrogateLowCharacter(old.character(at: oldEnd)) {
                oldEnd += 1
                newEnd += 1
            }
            let replacement = new.substring(with: NSRange(location: start, length: newEnd - start))
            let range = NSRange(location: start, length: oldEnd - start)
            let format = range.length == 0 && !replacement.isEmpty ? owner.format(layout.range(range).location) : nil
            let inserted = (format?.prefix ?? "") + owner.encode(replacement) + (format?.suffix ?? "")
            let next = layout.replacing(range, with: inserted)
            // UIKit can deliver several keystrokes before SwiftUI updates this view.
            // Map the next keystroke against the Markdown produced by this one.
            pendingLayout = BlockTextLayout(next.0, font: owner.font, height: owner.height, color: owner.color, literal: owner.literal)
            owner.change(next.0, next.1 - (format?.suffix.utf16.count ?? 0))
        }
        func textViewDidChangeSelection(_ view: UITextView) {
            if !styling, view.isFirstResponder, view.markedTextRange == nil, let layout,
                view.text == layout.output.string
            {
                owner.select(layout.range(view.selectedRange))
            }
        }
        func textViewDidEndEditing(_ view: UITextView) {
            if view.text != layout?.output.string { textViewDidChange(view) }
            owner.finish()
        }
    }
}

private final class BlockInputView: InlineTagTextView {
    var merge: (() -> Bool)?
    override func deleteBackward() {
        if markedTextRange == nil, selectedRange == NSRange(location: 0, length: 0), merge?() == true { return }
        super.deleteBackward()
    }
}
