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
         codeBlock: Bool, sourceBreaks: NSRegularExpression?, pipeCell: Bool, editing: Bool = false) {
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
                let entire = NSRange(location: range.location - 1, length: range.length + 2)
                if editing {
                    append(ns.substring(with: entire), entire, style)
                    continue
                }
                var formula = MathImage(latex: ns.substring(with: range), fontSize: font.pointSize, textColor: color, labelMode: .text)
                if let image = formula.asImage().1 {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = CGRect(origin: CGPoint(x: 0, y: font.descender), size: image.size)
                    style[.attachment] = attachment
                    append("\u{fffc}", entire, style)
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
        // The offsets already cover the math delimiters, individually or as one rendered attachment.
        for span in inline.spans where span.wrap.trait != .math {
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

    func typing(_ text: String, at range: NSRange, format: IOSNoteBlocks.InlineFormat, pipeCell: Bool) -> (String, Int) {
        // A space temporarily placed before a closing ** invalidates the old span.
        // Balance the wraps around a visible character first, then substitute the actual input.
        let (draft, end) = replacing(range, with: "x")
        let marked = IOSInlineMarkup(draft, pipeTable: pipeCell)
        func render(html: Bool) -> IOSInlineMarkup.Edit? {
            guard let edit = marked.rewriting(NSRange(location: end - 1, length: 1), htmlStyles: html, transform: { wraps in
                var result = wraps.filter {
                    if case let .style(style) = $0.trait { return format.styles[style] == nil }
                    return true
                }
                for style in IOSInlineStyle.allCases where format.styles[style] == true {
                    result.insert(style.wrapper(html: html), at: 0)
                }
                return result
            }) else { return nil }
            return .init(source: (edit.source as NSString).replacingCharacters(in: edit.selection, with: text),
                         selection: NSRange(location: edit.selection.location, length: text.utf16.count))
        }
        guard var edit = render(html: format.html) else { return replacing(range, with: text) }
        if !format.html {
            let checked = IOSInlineMarkup(edit.source, pipeTable: pipeCell)
            if format.styles.contains(where: { checked.state($0.key, at: edit.selection) != ($0.value ? 1 : 0) }),
               let balanced = render(html: true) { edit = balanced }
        }
        return (edit.source, NSMaxRange(edit.selection))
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
    let codeLineNumberColor: UIColor?
    let sourceBreaks: NSRegularExpression?
    let pipeCell: Bool
    let editing: Bool
    let caret: NSRange
    let focusRevision: Int
    let session: IOSEditSession
    let tap: CGPoint?
    let change: (String, Int, IOSNoteBlocks.InlineFormat?) -> Void
    let encode: (String) -> String
    let format: (Int) -> IOSNoteBlocks.InlineFormat?
    let select: (NSRange) -> Void
    let enter: ((NSRange) -> Void)?
    let merge: () -> Bool
    let begin: (CGPoint?, Int, URL?) -> Void
    let finish: () -> Void
    private var codeBlock: Bool { codeLineNumberColor != nil }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> InlineTagTextView {
        let view = codeBlock ? IOSCodeTextView() : IOSBodyTextView()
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
            || previous.pipeCell != pipeCell || previous.codeLineNumberColor != codeLineNumberColor || previous.sourceBreaks != sourceBreaks
            || (previous.editing != editing && c.layout?.inline.spans.contains(where: { $0.wrap.trait == .math }) == true)
        {
            let layout = BlockTextLayout(value, font: font, height: height, color: color, alignment: alignment, literal: literal,
                                         codeBlock: codeBlock, sourceBreaks: sourceBreaks, pipeCell: pipeCell, editing: editing)
            if !literal {
                let text = layout.source as NSString
                let tagsInSource = editableInlineTags(in: layout.output.string).filter {
                    let sourceRange = layout.range($0.range)
                    return sourceRange.length > 0 && text.character(at: sourceRange.location) == 0x23
                }
                view.inlineTagLayoutManager.decorate(layout.output, spans: tagsInSource, colors: tags)
            }
            view.smartQuotesType = codeBlock ? .no : .default
            view.smartDashesType = codeBlock ? .no : .default
            view.autocorrectionType = codeBlock ? .no : .default
            view.spellCheckingType = codeBlock ? .no : .default
            view.autocapitalizationType = codeBlock ? .none : .sentences
            let movedTagCaret = editing && view.isFirstResponder && value.contains("#") && view.text != layout.output.string
            c.styling = true
            if !view.textStorage.isEqual(to: layout.output) { view.textStorage.setAttributedString(layout.output) }
            if let code = view as? IOSCodeTextView, let codeLineNumberColor {
                code.updateGutter(font: font, lineHeight: height, color: codeLineNumberColor)
            }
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
            if movedTagCaret {
                // Inserting the separator before a typed # moves the caret after UIKit's delegate has run.
                DispatchQueue.main.async { [weak c, weak view] in
                    guard let c, let view, view.isFirstResponder, c.owner.editing else { return }
                    c.updateTagSuggestion(view, layout: c.pendingLayout ?? c.layout)
                }
            }
        }
        if editing, let body = view as? IOSBodyTextView, let layout = c.layout {
            if previous.focusRevision != focusRevision || !c.didFocus {
                c.styling = true
                body.selectedRange = layout.visible(caret)
                c.styling = false
            }
        }
        view.linkTextAttributes = [.foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue]
        // Disabling the outgoing field here would dismiss the keyboard before the next field can take focus.
        let handingOff = view.isFirstResponder && session.document.focused != nil && !session.holdsBodyFocus
        c.setEditable(view, editing || handingOff)
        if !editing { c.didFocus = false }
        if let view = view as? IOSBodyTextView, editing && !session.holdsBodyFocus && (!c.didFocus || (previous.focusRevision != focusRevision && !view.isFirstResponder)) {
            c.didFocus = true
            let focus = { [weak view, weak c] in
                if let view { c?.focus(view) }
            }
            if view.window == nil { view.focusWhenAttached = focus }
            else { focus() }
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
        func focus(_ view: IOSBodyTextView, retry: Bool = true) {
            // UIKit reports selection changes synchronously. Finish SwiftUI's view update
            // before restoring focus, so the delegate can safely write the selection back.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, owner.editing, !owner.session.holdsBodyFocus,
                      view.window != nil, view.markedTextRange == nil else { return }
                didFocus = view.becomeFirstResponder()
                guard didFocus else {
                    if retry { focus(view, retry: false) }
                    return
                }
                if let tap = owner.tap, let position = view.closestPosition(to: tap) {
                    view.selectedTextRange = view.textRange(from: position, to: position)
                } else if let layout {
                    view.selectedRange = layout.visible(owner.caret)
                }
            }
        }

        func setEditable(_ view: UITextView, _ editable: Bool) {
            tapGesture?.isEnabled = !editable
            if view.isEditable != editable { view.isEditable = editable }
            if view.isSelectable != editable { view.isSelectable = editable }
            view.textDragInteraction?.isEnabled = editable
            if !editable, let drop = view.textDropInteraction, drop.view === view { view.removeInteraction(drop) }
        }
        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView else { return }
            let point = gesture.location(in: view)
            var fraction: CGFloat = 0
            let at = view.layoutManager.characterIndex(
                for: point, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
            var link: URL?
            var sourceOffset: Int?
            // Map the tap before expanding the formula changes the positions of the surrounding text.
            if let layout, layout.inline.spans.contains(where: { $0.wrap.trait == .math }),
               let p = view.closestPosition(to: point) {
                let offset = view.offset(from: view.beginningOfDocument, to: p)
                sourceOffset = layout.range(NSRange(location: offset, length: 0)).location
            }
            if at < view.textStorage.length {
                let glyph = view.layoutManager.glyphRange(forCharacterRange: NSRange(location: at, length: 1), actualCharacterRange: nil)
                if view.layoutManager.boundingRect(forGlyphRange: glyph, in: view.textContainer).contains(point) {
                    let attrs = view.textStorage.attributes(at: at, effectiveRange: nil)
                    link = attrs[.link] as? URL
                    if attrs[.attachment] != nil, let layout { sourceOffset = NSMaxRange(layout.offsets[at]) - 1 }
                }
            }
            owner.begin(sourceOffset == nil ? point : nil, sourceOffset ?? 0, link)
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
            guard !styling else { return }
            guard view.markedTextRange == nil else { owner.session.tagSuggestion = nil; return }
            guard let layout = pendingLayout ?? layout else { return }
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
            let hash = !owner.literal && replacement == "#" ? InlineTagInsertion.typedHash(in: layout.source as NSString, at: layout.range(range)) : nil
            let inserted = owner.encode(hash?.replacement ?? replacement)
            var next = format.map { layout.typing(inserted, at: range, format: $0, pipeCell: owner.pipeCell) }
                ?? layout.replacing(range, with: inserted)
            if hash?.replacement.hasSuffix(" ") == true { next.1 -= 1 }
            // UIKit can deliver several keystrokes before SwiftUI updates this view.
            pendingLayout = BlockTextLayout(next.0, font: owner.font, height: owner.height, color: owner.color, alignment: owner.alignment, literal: owner.literal,
                                            codeBlock: owner.codeBlock, sourceBreaks: owner.sourceBreaks, pipeCell: owner.pipeCell, editing: owner.editing)
            owner.change(next.0, next.1, format)
            updateTagSuggestion(view, layout: pendingLayout)
        }
        fileprivate func updateTagSuggestion(_ view: UITextView, layout: BlockTextLayout?) {
            guard layout?.source.contains("#") == true || owner.session.tagSuggestion != nil else { return }
            guard !owner.literal, view.isFirstResponder, view.markedTextRange == nil, let layout,
                  view.text == layout.output.string, let end = view.selectedTextRange?.end,
                  layout.source.contains("#") else { owner.session.tagSuggestion = nil; return }
            let selected = layout.range(view.selectedRange)
            guard let tag = InlineTagInsertion.active(in: editableInlineTags(in: layout.source), at: selected) else {
                owner.session.tagSuggestion = nil
                return
            }
            let start = tag.range.location + 1
            let query = (layout.source as NSString).substring(with: NSRange(location: start, length: selected.location - start))
            owner.session.tagSuggestion = .init(query: query, caret: view.caretRect(for: end).offsetBy(dx: -view.bounds.minX, dy: -view.bounds.minY))
        }
        func textViewDidChangeSelection(_ view: UITextView) {
            if !styling, view.isFirstResponder { updateTagSuggestion(view, layout: pendingLayout ?? layout) }
            if !styling, view.isFirstResponder, view.markedTextRange == nil, let layout = pendingLayout ?? layout,
                view.text == layout.output.string
            {
                owner.select(layout.range(view.selectedRange))
            }
        }
        func textViewDidEndEditing(_ view: UITextView) {
            if view.text != layout?.output.string { textViewDidChange(view) }
            (view as? IOSBodyTextView)?.afterComposition = nil
            if owner.session.bodyInput === view {
                owner.session.bodyInput = nil
                owner.session.pendingFormatCommand = nil
                owner.session.tagSuggestion = nil
            }
            if !owner.editing { setEditable(view, false) }
            owner.finish()
        }
    }
}

private final class IOSCodeTextView: IOSBodyTextView {
    private lazy var gutter = IOSCodeLineNumbers(textView: self)
    private var gutterWidth: CGFloat = 0

    func updateGutter(font: UIFont, lineHeight: CGFloat, color: UIColor) {
        if gutter.superview == nil { addSubview(gutter) }
        gutter.font = font
        gutter.lineHeight = lineHeight
        gutter.color = color
        let lines = textStorage.string.reduce(into: 1) { if $1.isNewline { $0 += 1 } }
        let digits = String(lines).count
        gutterWidth = ceil((String(repeating: "0", count: digits) as NSString).size(withAttributes: [.font: font]).width)
        let inset = UIEdgeInsets(top: 0, left: gutterWidth + 8 * font.pointSize / 14, bottom: 0, right: 0)
        if textContainerInset != inset { textContainerInset = inset }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gutter.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        gutter.setNeedsDisplay()
    }
}

private final class IOSCodeLineNumbers: UIView {
    private weak var textView: UITextView?
    var font: UIFont?
    var lineHeight: CGFloat = 0
    var color: UIColor = .secondaryLabel

    init(textView: UITextView) {
        self.textView = textView
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: IOSCodeLineNumbers, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let textView, let font else { return }
        let text = textView.textStorage.string as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color.resolvedColor(with: traitCollection)]
        var number = 1
        func drawNumber(at y: CGFloat) {
            let label = String(number) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: CGPoint(x: bounds.maxX - size.width, y: y + (lineHeight - font.lineHeight) / 2), withAttributes: attributes)
            number += 1
        }
        guard text.length > 0 else { drawNumber(at: 0); return }

        let layout = textView.layoutManager
        var nextLine = 0
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: textView.textContainer)) { fragment, _, _, glyphs, _ in
            // Wrapped fragments share the number on their source line's first fragment.
            guard glyphs.length > 0, layout.characterIndexForGlyph(at: glyphs.location) == nextLine else { return }
            drawNumber(at: fragment.minY)
            text.getLineStart(nil, end: &nextLine, contentsEnd: nil, for: NSRange(location: nextLine, length: 0))
        }
        if let last = textView.textStorage.string.last, last.isNewline, !layout.extraLineFragmentRect.isEmpty {
            drawNumber(at: layout.extraLineFragmentRect.minY)
        }
    }
}
