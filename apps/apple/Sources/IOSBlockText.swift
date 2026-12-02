import MemoCardCore
import SwiftMath
import SwiftUI

/// Visible characters map back to their source ranges. Editing bold text or a link
/// changes its label while retaining the surrounding Markdown and link destination.
struct BlockTextLayout {
    let output = NSMutableAttributedString()
    var offsets: [NSRange] = []
    let source: String
    let inline: IOSInlineMarkup
    let base: [NSAttributedString.Key: Any]

    init(_ source: String, font: UIFont, height: CGFloat, color: UIColor, alignment: NSTextAlignment, literal: Bool,
         codeBlock: Bool, sourceBreaks: NSRegularExpression?, pipeCell: Bool) {
        self.source = source
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        if codeBlock {
            paragraph.baseWritingDirection = .leftToRight
            paragraph.tabStops = []
            paragraph.defaultTabInterval = ("  " as NSString).size(withAttributes: [.font: font]).width
        }
        base = [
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
        inline = IOSInlineMarkup(source, literal: literal, pipeTable: pipeCell)
        for piece in inline.pieces {
            var range = piece.range
            var style = base
            var bold = false, italic = false, code = false, htmlCode = false, math = false
            for wrap in piece.wraps {
                switch wrap.trait {
                case .style(.bold): bold = true
                case .style(.italic): italic = true
                case .style(.strike): style[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                case .style(.underline): style[.underlineStyle] = NSUnderlineStyle.single.rawValue
                case .style(.highlight):
                    style[InlineTagLayoutManager.noteFill] = IOSAppearance.highlightFill
                    style[InlineTagLayoutManager.noteInset] = CGFloat(2)
                case .style(.code):
                    code = true
                    htmlCode = wrap.opening.hasPrefix("<")
                case .style(.superscript), .style(.subscriptStyle):
                    style[.font] = font.withSize(font.pointSize * 0.75)
                    style[.baselineOffset] = wrap.trait == .style(.superscript) ? font.pointSize * 0.35 : -font.pointSize * 0.15
                case .math: math = true
                case let .link(target, wiki):
                    if wiki {
                        var url = URLComponents()
                        url.scheme = "memocard-wiki"
                        url.host = "entry"
                        url.queryItems = [.init(name: "target", value: target)]
                        style[.link] = url.url
                    } else { style[.link] = URL(string: target) }
                }
            }
            style[.font] = IOSTypography.emphasizing(style[.font] as? UIFont ?? font, bold: bold, italic: italic)
            if code {
                style[.font] = UIFont.monospacedSystemFont(ofSize: max(10, font.pointSize - 2), weight: .regular)
                style[InlineTagLayoutManager.noteFill] = IOSAppearance.inlineCodeFill
                style[InlineTagLayoutManager.noteInset] = CGFloat(4)
                let raw = ns.substring(with: range)
                if !htmlCode, raw.hasPrefix(" "), raw.hasSuffix(" "), !raw.trimmingCharacters(in: .whitespaces).isEmpty {
                    range = NSRange(location: range.location + 1, length: range.length - 2)
                }
            }
            if math {
                var formula = MathImage(latex: ns.substring(with: range), fontSize: font.pointSize, textColor: color, labelMode: .text)
                if let image = formula.asImage().1 {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = CGRect(origin: CGPoint(x: 0, y: font.descender), size: image.size)
                    style[.attachment] = attachment
                    append("\u{fffc}", NSRange(location: range.location - 1, length: range.length + 2), style)
                    continue
                }
            }
            var position = range.location
            let escapes = !literal && (!code || htmlCode || pipeCell) ? Self.escapes.matches(in: source, range: range) : []
            let breaks = sourceBreaks?.matches(in: source, range: range) ?? []
            for match in (escapes + breaks).sorted(by: { $0.range.location < $1.range.location }) {
                guard match.range.location >= position else { continue }
                let raw = ns.substring(with: match.range)
                let decoded: String
                if raw.utf8.contains(10) {
                    decoded = codeBlock || (match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound) ? "\n" : " "
                } else {
                    if code && !(htmlCode && raw.hasPrefix("&")) && !(pipeCell && raw == "\\|") { continue }
                    decoded = raw.hasPrefix("<") ? "\n" : raw.hasPrefix("\\") ? String(raw.dropFirst())
                        : (try? AttributedString(markdown: raw)).map { String($0.characters) } ?? raw
                }
                let prefix = NSRange(location: position, length: match.range.location - position)
                append(ns.substring(with: prefix), prefix, style)
                append(decoded, match.range, style)
                position = NSMaxRange(match.range)
            }
            let rest = NSRange(location: position, length: NSMaxRange(range) - position)
            append(ns.substring(with: rest), rest, style)
        }
        let string = output.string as NSString
        var kern: [NSRange: CGFloat] = [:]
        output.enumerateAttribute(InlineTagLayoutManager.noteInset, in: NSRange(location: 0, length: output.length)) { value, range, _ in
            guard let inset = value as? CGFloat else { return }
            if range.location > 0, !(CharacterSet.newlines as NSCharacterSet).characterIsMember(string.character(at: range.location - 1)) {
                kern[string.rangeOfComposedCharacterSequence(at: range.location - 1), default: 0] += inset
            }
            kern[string.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1), default: 0] += inset
        }
        for (range, inset) in kern { output.addAttribute(.kern, value: inset, range: range) }
    }
    private static let escapes = try! NSRegularExpression(pattern: #"(?i)<br\s*/?>|\\[!-/:-@\[-`{-~]|&(?:#[0-9]+|#x[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]+);"#)

    func visible(_ sourceRange: NSRange) -> NSRange {
        let start = offsets.prefix { NSMaxRange($0) <= sourceRange.location }.count
        guard sourceRange.length > 0 else { return NSRange(location: start, length: 0) }
        let count = offsets.dropFirst(start).prefix { $0.location < NSMaxRange(sourceRange) }.count
        return NSRange(location: start, length: count)
    }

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
        var aliases: [(location: Int, prefix: String)] = []
        for span in inline.spans {
            let insertsInLabel = !replacement.isEmpty && (span.inner.location...NSMaxRange(span.inner)).contains(insert)
            guard visible.length > 0 || (insertsInLabel && span.wrap.opening == "[[") else { continue }
            let displayed = self.visible(span.inner)
            let removed = NSIntersectionRange(visible, displayed).length
            if !insertsInLabel, displayed.length > 0, removed == displayed.length {
                removals.insert(integersIn: span.outer.location..<NSMaxRange(span.outer))
            } else if (insertsInLabel || removed > 0), span.wrap.opening == "[[", case let .link(target, true) = span.wrap.trait {
                aliases.append((span.inner.location, target + inline.wikiSeparator))
            }
        }
        var position = insert - removals.count(in: 0..<insert)
        for span in removals.rangeView.reversed() { edited.deleteCharacters(in: NSRange(span)) }
        for alias in aliases.reversed() {
            edited.insert(alias.prefix, at: alias.location - removals.count(in: 0..<alias.location))
            if alias.location <= insert { position += alias.prefix.utf16.count }
        }
        edited.insert(replacement, at: position)
        return (edited as String, position + replacement.utf16.count)
    }
}

struct IOSBlockText: UIViewRepresentable {
    let value: String
    let font: UIFont
    let height: CGFloat
    let color: UIColor
    let alignment: NSTextAlignment
    let inlineRadius: CGFloat
    let tags: [String: String]
    let literal: Bool
    let codeBlock: Bool
    let sourceBreaks: NSRegularExpression?
    let pipeCell: Bool
    let editing: Bool
    let caret: NSRange
    let focusRevision: Int
    let session: IOSEditSession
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
        let view = IOSBodyTextView()
        view.session = session
        view.syncSelection = { [weak c = context.coordinator, weak view] in
            guard let c, let view, view.isFirstResponder, view.markedTextRange == nil, let layout = c.pendingLayout ?? c.layout else { return }
            c.owner.select(layout.range(view.selectedRange))
        }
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
        if proposal.width == 0, alignment != .natural {
            if context.coordinator.wordWidth == nil {
                let text = uiView.textStorage
                let tokenizer = CFStringTokenizerCreate(nil, text.string as CFString, CFRangeMake(0, text.length),
                                                        kCFStringTokenizerUnitLineBreak, nil)
                var longest: CGFloat = 0
                while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
                    let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                    let fragment = text.attributedSubstring(from: NSRange(location: range.location, length: range.length))
                    let trimmed = fragment.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        let word = (fragment.string as NSString).range(of: trimmed)
                        longest = max(longest, fragment.attributedSubstring(from: word).size().width)
                    }
                }
                context.coordinator.wordWidth = ceil(longest)
            }
            return CGSize(width: context.coordinator.wordWidth ?? 0, height: height)
        }
        guard let width = proposal.width, width > 0 else {
            guard alignment != .natural else { return nil }
            return CGSize(width: ceil(uiView.attributedText.size().width), height: height)
        }
        let h = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: max(height, ceil(h)))
    }
    func updateUIView(_ view: InlineTagTextView, context: Context) {
        let c = context.coordinator
        let previous = c.owner
        c.owner = self
        view.inlineTagLayoutManager.noteRadius = inlineRadius
        guard view.markedTextRange == nil else { return }
        if c.layout == nil || c.layout?.source != value || previous.font != font || previous.color != color
            || previous.height != height || previous.tags != tags || previous.literal != literal || previous.alignment != alignment
            || previous.pipeCell != pipeCell || previous.codeBlock != codeBlock || previous.sourceBreaks != sourceBreaks
        {
            let layout = BlockTextLayout(value, font: font, height: height, color: color, alignment: alignment, literal: literal,
                                         codeBlock: codeBlock, sourceBreaks: sourceBreaks, pipeCell: pipeCell)
            if !literal {
                view.inlineTagLayoutManager.decorate(layout.output, spans: editableInlineTags(in: layout.output.string), colors: tags)
            }
            view.smartQuotesType = codeBlock ? .no : .default
            view.smartDashesType = codeBlock ? .no : .default
            view.autocorrectionType = codeBlock ? .no : .default
            view.spellCheckingType = codeBlock ? .no : .default
            view.autocapitalizationType = codeBlock ? .none : .sentences
            c.styling = true
            if !view.textStorage.isEqual(to: layout.output) { view.textStorage.setAttributedString(layout.output) }
            view.typingAttributes = layout.base
            c.layout = layout
            c.wordWidth = nil
            (view as? IOSBodyTextView)?.markup = layout.inline
            c.pendingLayout = nil
            if editing {
                view.selectedRange = layout.visible(caret)
            }
            c.styling = false
            view.invalidateIntrinsicContentSize()
        }
        if editing, let body = view as? IOSBodyTextView, let layout = c.layout {
            if previous.focusRevision != focusRevision || !c.didFocus {
                c.styling = true
                body.selectedRange = layout.visible(caret)
                c.styling = false
            }
        }
        c.tapGesture?.isEnabled = !editing
        view.linkTextAttributes = [.foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue]
        if view.isEditable != editing { view.isEditable = editing }
        if view.isSelectable != editing { view.isSelectable = editing }
        view.textDragInteraction?.isEnabled = editing
        if !editing, let drop = view.textDropInteraction, drop.view === view { view.removeInteraction(drop) }
        if !editing { c.didFocus = false }
        if let view = view as? IOSBodyTextView, editing && !session.holdsBodyFocus && (!c.didFocus || (previous.focusRevision != focusRevision && !view.isFirstResponder)) {
            c.didFocus = true
            let focus = { [weak view, weak c] in
                guard let view, let c, c.owner.editing, !c.owner.session.holdsBodyFocus else { return }
                c.didFocus = view.becomeFirstResponder()
                guard c.didFocus else { return }
                if let tap, let p = view.closestPosition(to: tap) {
                    view.selectedTextRange = view.textRange(from: p, to: p)
                } else if let layout = c.layout {
                    view.selectedRange = layout.visible(c.owner.caret)
                }
            }
            if view.window == nil { view.focusWhenAttached = focus }
            else { DispatchQueue.main.async(execute: focus) }
        }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        func textViewDidBeginEditing(_ view: UITextView) { owner.session.bodyInput = view as? IOSBodyTextView }
        var owner: IOSBlockText
        var wordWidth: CGFloat?
        fileprivate var layout: BlockTextLayout?
        fileprivate var pendingLayout: BlockTextLayout?
        private var proposedEdit: (range: NSRange, text: String)?
        weak var tapGesture: UITapGestureRecognizer?
        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView else { return }
            let point = gesture.location(in: view)
            var fraction: CGFloat = 0
            let at = view.layoutManager.characterIndex(
                for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
            var link: URL?
            if at < view.textStorage.length, let target = view.textStorage.attribute(.link, at: at, effectiveRange: nil) as? URL {
                let glyph = view.layoutManager.glyphRange(forCharacterRange: NSRange(location: at, length: 1), actualCharacterRange: nil)
                if view.layoutManager.boundingRect(forGlyphRange: glyph, in: view.textContainer).contains(point) { link = target }
            }
            owner.begin(point, link)
        }
        var didFocus = false, styling = false
        init(_ owner: IOSBlockText) { self.owner = owner }
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            proposedEdit = nil
            if text == "\n", view.markedTextRange == nil, let enter = owner.enter, let layout = pendingLayout ?? layout {
                enter(layout.range(range))
                return false
            }
            if view.markedTextRange == nil { proposedEdit = (range, text) }
            return true
        }
        func textViewDidChange(_ view: UITextView) {
            let proposed = proposedEdit
            proposedEdit = nil
            guard !styling, view.markedTextRange == nil, let layout = pendingLayout ?? layout else { return }
            defer { (view as? IOSBodyTextView)?.finishComposition() }
            let old = layout.output.string as NSString
            let new = (view.text ?? "") as NSString
            guard !old.isEqual(to: new as String) else { return }
            let range: NSRange, replacement: String
            if let proposed, NSMaxRange(proposed.range) <= old.length,
               new.isEqual(to: old.replacingCharacters(in: proposed.range, with: proposed.text)) {
                (range, replacement) = proposed
            } else {
                // IME commits and autocorrections can differ from the proposed keystroke.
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
                replacement = new.substring(with: NSRange(location: start, length: newEnd - start))
                range = NSRange(location: start, length: oldEnd - start)
            }
            let format = range.length == 0 && !replacement.isEmpty ? owner.format(layout.range(range).location) : nil
            let inserted = owner.encode(replacement)
            var next = layout.replacing(range, with: inserted)
            if let format {
                let newText = IOSInlineMarkup(next.0)
                let insertedRange = NSRange(location: next.1 - inserted.utf16.count, length: inserted.utf16.count)
                if let styled = newText.rewriting(insertedRange, transform: { wraps in
                    var result = wraps.filter {
                        if case let .style(style) = $0.trait { return format.styles[style] == nil }
                        return true
                    }
                    for style in IOSInlineStyle.allCases where format.styles[style] == true {
                        result.insert(style.wrapper(html: format.html), at: 0)
                    }
                    return result
                }) { next = (styled.source, NSMaxRange(styled.selection)) }
            }
            // UIKit can deliver several keystrokes before SwiftUI updates this view.
            pendingLayout = BlockTextLayout(next.0, font: owner.font, height: owner.height, color: owner.color, alignment: owner.alignment, literal: owner.literal,
                                            codeBlock: owner.codeBlock, sourceBreaks: owner.sourceBreaks, pipeCell: owner.pipeCell)
            owner.change(next.0, next.1)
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
            (view as? IOSBodyTextView)?.afterComposition = nil
            if owner.session.bodyInput === view { owner.session.bodyInput = nil }
            owner.finish()
        }
    }
}
