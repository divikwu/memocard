import Foundation

extension IOSNoteBlock {
    var paragraphStyle: String? {
        if let level { return Self.headings.indices.contains(level - 1) ? Self.headings[level - 1] : "\(level) 级标题" }
        if depth != nil {
            if prefix.lowercased().contains("[x]") || prefix.contains("[ ]") { return "清单" }
            return ordinal == nil ? "无序列表" : "有序列表"
        }
        if kind == .quote { return "引用" }
        return kind == .paragraph ? "正文" : nil
    }
    static let headings = ["一级标题", "二级标题", "三级标题", "四级标题"]
    static let lists = ["无序列表", "有序列表", "清单"]
    var calloutFields: [HTMLField] {
        htmlFields(in: captures(#"<aside\b[^>]*>(.*?)</aside>"#).first ?? textRange)
    }
    var formatParts: [Int] {
        switch kind {
        case .quote: return IOSQuoteField.fields(in: source).map(\.id)
        case .callout: return Array(calloutFields.indices)
        case .table: return Array(IOSNoteTable(self).fields.indices)
        default: return [0]
        }
    }
    func formatField(_ part: Int) -> NSRange? {
        switch kind {
        case .paragraph, .heading, .item: return textRange
        case .code: return codeField.range
        case .quote: return IOSQuoteField.fields(in: source, including: part).first { $0.id == part }?.range
        case .callout:
            let fields = calloutFields
            return fields.indices.contains(part) ? fields[part].range : nil
        case .table:
            let fields = IOSNoteTable(self).fields
            return fields.indices.contains(part) ? fields[part].range : nil
        default: return nil
        }
    }
    var usesHTMLFields: Bool {
        kind == .callout || (kind == .table && source.trimmingCharacters(in: .whitespaces).hasPrefix("<")) || Self.htmlText(in: source) != nil
    }

    var convertsToBody: Bool { kind == .code || kind == .callout }
    var acceptsBlockInsertion: Bool { paragraphStyle != nil }
}

struct IOSBodyAnchor {
    let block: UUID
    let part: Int
    let field: String
    let selected: NSRange

    init?(_ document: IOSNoteBlocks, fallback: NSRange) {
        let index: Int
        if let id = document.focused, let i = document.index(id) { index = i }
        else {
            guard let i = document.blocks.indices.last(where: { document.offset(of: $0) <= fallback.location }) else { return nil }
            index = i
        }
        let item = document.blocks[index]
        block = item.id
        part = document.focused == block ? document.focusedPart : 0
        guard let range = item.formatField(part) else { return nil }
        field = (item.source as NSString).substring(with: range)
        let caret = document.focused == block ? document.caret :
            NSRange(location: max(0, fallback.location - document.offset(of: index)), length: fallback.length)
        let start = min(range.length, max(0, caret.location - range.location))
        selected = NSRange(location: start, length: min(range.length - start, caret.length))
    }

    func resolve(_ document: IOSNoteBlocks) -> (Int, NSRange)? {
        guard let i = document.index(block), let range = document.blocks[i].formatField(part),
              (document.blocks[i].source as NSString).substring(with: range) == field else { return nil }
        return (i, range)
    }
    func focus(_ document: IOSNoteBlocks) {
        guard let (_, range) = resolve(document) else { return }
        document.focus(block, part: part, at: NSRange(location: range.location + selected.location, length: selected.length))
    }
}

extension IOSEditSession {
    /// Text input, menu commands and the accessory use the same per-note history.
    func editBody(_ name: String, _ edit: () -> Void) {
        let before = document.snapshot()
        let old = body
        edit()
        body = document.serialize()
        if body != old { registerBodyUndo(name, previous: before, expected: body) }
    }
    private func registerBodyUndo(_ name: String, previous: IOSNoteBlocks.Snapshot, expected: String) {
        let group = !bodyHistory.isUndoing && !bodyHistory.isRedoing
        if group { bodyHistory.beginUndoGrouping() }
        bodyHistory.registerUndo(withTarget: self) { session in
            guard session.body == expected else { return }
            let inverse = session.document.snapshot()
            session.document.restore(previous)
            session.body = session.document.serialize()
            session.registerBodyUndo(name, previous: inverse, expected: session.body)
        }
        bodyHistory.setActionName(name)
        if group { bodyHistory.endUndoGrouping() }
    }

    func backspaceAtStart(of id: UUID, part: Int) -> Bool {
        guard document.focused == id, document.focusedPart == part, let i = document.index(id) else { return false }
        let block = document.blocks[i]
        var removed = false
        switch block.kind {
        case .quote:
            editBody("删除空引用行") { removed = document.removeEmptyQuoteParagraph(id, part: part) }
            return removed
        case .callout:
            editBody("删除空提示段落") { removed = document.removeEmptyCalloutParagraph(at: i, part: part) }
            return removed
        case .code, .formula:
            let empty = block.kind == .code ? block.codeField.range.length == 0 : block.formulaField.range.length == 0
            guard empty else { return false }
            editBody(block.kind == .code ? "删除空代码块" : "删除空公式") { document.removeEmptyBlock(at: i) }
            return true
        case .paragraph, .heading, .item:
            if block.kind == .paragraph, block.textRange.length == 0, document.blocks.count == 1,
               let titleInput, titleInput.becomeFirstResponder() {
                titleInput.selectedRange = NSRange(location: titleInput.text.utf16.count, length: 0)
                document.focus(nil, part: 0, at: NSRange(location: 0, length: 0))
                return true
            }
            let emptyParagraph = block.kind == .paragraph && block.textRange.length == 0 && document.blocks.count > 1
            editBody(emptyParagraph ? "删除空段落" : "合并段落") {
                removed = document.mergePrevious(id)
                if !removed && emptyParagraph {
                    document.removeEmptyBlock(at: i)
                    removed = true
                }
            }
            if removed { return true }
            if (block.depth != nil || (block.level != nil && block.textRange.length == 0)),
               let anchor = IOSBodyAnchor(document, fallback: document.caret) {
                changeParagraph("正文", at: anchor)
                return true
            }
            return false
        default:
            return false
        }
    }

    @discardableResult
    func replaceField(_ anchor: IOSBodyAnchor, with edit: IOSInlineMarkup.Edit, name: String) -> Bool {
        guard let (i, range) = anchor.resolve(document) else { return false }
        anchor.focus(document)
        editBody(name) {
            let block = document.blocks[i]
            document.update(block.id, to: (block.source as NSString).replacingCharacters(in: range, with: edit.source))
            document.focus(block.id, part: anchor.part, at: NSRange(location: range.location + edit.selection.location, length: edit.selection.length))
        }
        return true
    }

    func changeParagraph(_ action: String, at anchor: IOSBodyAnchor) {
        guard let (i, _) = anchor.resolve(document) else { return }
        let block = document.blocks[i]
        if action == "正文", block.convertsToBody {
            let separator = body.contains("\r\n") ? "\r\n\r\n" : "\n\n"
            let fields: [String]
            if block.kind == .code {
                // Literal code can itself contain Markdown delimiters. Keep them visible as prose.
                let text = MarkdownTarget.escapedHTML(block.codeText)
                let escaped = text.map { character in
                    if let byte = character.asciiValue, "\\`*_~[]$#".contains(character) { return "&#" + String(byte) + ";" }
                    return String(character)
                }.joined()
                fields = [escaped.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "<br>")]
            } else {
                fields = block.calloutFields.map { (block.source as NSString).substring(with: $0.range) }
            }
            anchor.focus(document)
            editBody("转为正文") {
                let paragraphs = fields.enumerated().map { index, text in
                    IOSNoteBlock(source: "<p>" + text + "</p>", before: index == 0 ? block.before : separator, kind: .paragraph)
                }
                document.blocks.replaceSubrange(i...i, with: paragraphs)
                let target = paragraphs[min(anchor.part, paragraphs.count - 1)]
                document.focus(target.id, part: 0, at: NSRange(location: target.textRange.location, length: 0))
            }
            return
        }
        guard block.paragraphStyle != nil, block.paragraphStyle != action else { return }
        let newline = body.contains("\r\n") ? "\r\n" : "\n"
        let quote = block.kind == .quote ? IOSQuoteField.fields(in: block.source, including: anchor.part).first { $0.id == anchor.part } : nil
        let payload = quote == nil ? block.payload : IOSQuoteField.lineBreak.stringByReplacingMatches(
            in: anchor.field, range: NSRange(location: 0, length: anchor.field.utf16.count), withTemplate: "$1" + newline)
        let indent = String(block.prefix.prefix(while: { $0.isWhitespace }))
        let prefix: String
        let suffix: String
        let newKind: IOSNoteBlock.Kind
        switch action {
        case "正文": (prefix, suffix, newKind) = ("", "", .paragraph)
        case let title where IOSNoteBlock.headings.contains(title):
            let level = (IOSNoteBlock.headings.firstIndex(of: action) ?? 0) + 1
            (prefix, suffix, newKind) = (String(repeating: "#", count: level) + " ", "", .heading(level))
        case "无序列表", "有序列表", "清单":
            let marker = action == "清单" ? "- [ ] " : action == "有序列表" ? "1. " : "- "
            (prefix, suffix, newKind) = (indent + marker, "", .item(depth: block.depth ?? 0))
        case "引用": (prefix, suffix, newKind) = ("> ", "", .quote)
        case "代码块":
            let fence = IOSNoteBlock.codeFence(for: payload)
            (prefix, suffix, newKind) = (fence + newline, newline + fence, .code)
        case "块公式": (prefix, suffix, newKind) = ("$$" + newline, newline + "$$", .formula)
        case "提示框": (prefix, suffix, newKind) = ("<aside data-callout=\"gray\" data-callout-icon=\"💡\"><p>", "</p></aside>", .callout)
        default: return
        }
        anchor.focus(document)
        editBody(action) {
            let html = newKind == .callout && !block.usesHTMLFields ? IOSInlineMarkup(payload).htmlField(at: anchor.selected) : nil
            let selected = html?.selection ?? anchor.selected
            let content = html?.source ?? (newKind == .quote ? payload.replacingOccurrences(of: newline, with: newline + "> ") : payload)
            document.blocks[i].source = prefix + content + suffix
            document.blocks[i].kind = newKind
            if let depth = block.depth {
                if document.blocks[i].depth == nil {
                    // After the paragraph, the first remaining list item has no Markdown parent.
                    var baseDepth = Int.max, baseIndent = 0
                    for n in (i + 1)..<document.blocks.count {
                        guard let level = document.blocks[n].depth, level > 0 else { break }
                        if level < baseDepth {
                            baseDepth = level
                            baseIndent = document.blocks[n].source.prefix { $0.isWhitespace }.count
                        }
                        document.blocks[n].source = String(document.blocks[n].source.dropFirst(baseIndent))
                        document.blocks[n].kind = .item(depth: level - baseDepth)
                    }
                    for n in [i, i + 1] where n > 0 && n < document.blocks.count && !document.blocks[n].before.contains(newline + newline) {
                        document.blocks[n].before = newline + newline
                    }
                } else {
                    // Ordered list markers occupy an extra column. CommonMark uses the
                    // marker width, excluding a task checkbox, to determine nesting.
                    func markerWidth(_ prefix: String) -> Int { prefix.prefix { $0 != "[" }.count }
                    let shift = markerWidth(prefix) - markerWidth(block.prefix)
                    if shift != 0 {
                        for n in (i + 1)..<document.blocks.count {
                            guard let level = document.blocks[n].depth, level > depth else { break }
                            let raw = document.blocks[n].source
                            document.blocks[n].source = shift > 0 ? String(repeating: " ", count: shift) + raw
                                : String(raw.dropFirst(min(-shift, raw.prefix { $0.isWhitespace }.count)))
                        }
                    }
                }
            }
            if let quote {
                // The active quoted paragraph changes type. Keep both neighbouring quotations.
                let lines = block.source.components(separatedBy: newline)
                if quote.lines.upperBound + 1 < lines.count {
                    document.blocks.insert(.init(source: lines.dropFirst(quote.lines.upperBound + 1).joined(separator: newline),
                                                 before: newline + newline, kind: .quote), at: i + 1)
                }
                if quote.lines.lowerBound > 0 {
                    document.blocks[i].before = newline + newline
                    document.blocks.insert(.init(source: lines.prefix(quote.lines.lowerBound).joined(separator: newline),
                                                 before: block.before, kind: .quote), at: i)
                }
            }
            let pos = min(content.utf16.count, selected.location)
            document.focus(block.id, part: 0, at: NSRange(location: prefix.utf16.count + pos, length: min(selected.length, content.utf16.count - pos)))
        }
    }

    /// Split the source field, including its inline wrappers, without consuming the selection's text.
    @discardableResult
    func insertBlock(_ source: String, kind: IOSNoteBlock.Kind, at anchor: IOSBodyAnchor) -> Bool {
        guard let (i, field) = anchor.resolve(document) else { return false }
        let block = document.blocks[i]
        guard block.acceptsBlockInsertion else { return false }
        let raw = block.source as NSString
        let markup = IOSInlineMarkup(anchor.field)
        let at = anchor.selected.location
        let left = markup.fragment(NSRange(location: 0, length: at))
        let right = markup.fragment(NSRange(location: at, length: field.length - at))
        let newline = body.contains("\r\n") ? "\r\n" : "\n"
        let gap = newline + newline
        var leftSource = left.isEmpty ? "" : raw.replacingCharacters(in: field, with: left)
        var rightSource = right.isEmpty ? "" : raw.replacingCharacters(in: field, with: right)
        if block.kind == .quote, let quote = IOSQuoteField.fields(in: block.source, including: anchor.part).first(where: { $0.id == anchor.part }) {
            let lines = block.source.components(separatedBy: newline)
            let lineStart = raw.lineRange(for: NSRange(location: field.location, length: 0)).location
            let prefix = raw.substring(with: NSRange(location: lineStart, length: field.location - lineStart))
            leftSource = (Array(lines.prefix(quote.lines.lowerBound)) + (left.isEmpty ? [] : [prefix + left])).joined(separator: newline)
            rightSource = ((right.isEmpty ? [] : [prefix + right]) + lines.dropFirst(quote.lines.upperBound + 1)).joined(separator: newline)
        }
        anchor.focus(document)
        editBody(kind == .table ? "插入表格" : "插入分隔线") {
            let inserted = IOSNoteBlock(source: source.replacingOccurrences(of: "\n", with: newline), before: gap, kind: kind)
            var parts: [IOSNoteBlock] = []
            if !leftSource.isEmpty { parts.append(.init(source: leftSource, before: gap, kind: block.kind)) }
            parts.append(inserted)
            if !rightSource.isEmpty { parts.append(.init(source: rightSource, before: gap, kind: block.kind)) }
            let following = document.blocks.indices.contains(i + 1) ? document.blocks[i + 1] : nil
            if kind == .divider, rightSource.isEmpty, following?.formatField(0) == nil {
                parts.append(.init(source: "", before: gap, kind: .paragraph))
            }
            parts[0].before = block.before
            // A rule after a single newline can turn the preceding text into a Setext heading.
            if leftSource.isEmpty, i > 0, !parts[0].before.contains(gap) {
                parts[0].before += parts[0].before.hasSuffix(newline) ? newline : gap
            }
            document.blocks.replaceSubrange(i...i, with: parts)
            let nextIndex = i + parts.count
            if nextIndex < document.blocks.count, rightSource.isEmpty, !document.blocks[nextIndex].before.contains(gap) {
                document.blocks[nextIndex].before += document.blocks[nextIndex].before.hasSuffix(newline) ? newline : gap
            }
            let insertedIndex = i + (leftSource.isEmpty ? 0 : 1)
            let target = document.blocks[kind == .table ? insertedIndex : insertedIndex + 1]
            let position = target.formatField(0)?.location ?? target.textRange.location
            document.focus(target.id, part: 0, at: NSRange(location: position, length: 0))
        }
        return true
    }

    @discardableResult
    func insertImages(_ links: [String], at anchor: IOSBodyAnchor) -> Bool {
        guard !links.isEmpty, let (i, field) = anchor.resolve(document) else { return false }
        let block = document.blocks[i]
        guard block.kind == .paragraph || block.level != nil else { return false }
        let newline = body.contains("\r\n") ? "\r\n\r\n" : "\n\n"
        anchor.focus(document)
        editBody("插入图片") {
            var images = links.map { IOSNoteBlock(source: "![](" + $0 + ")", before: newline, kind: .image) }
            if block.level != nil {
                if i + 1 == document.blocks.count || document.blocks[i + 1].kind != .paragraph {
                    document.blocks.insert(.init(source: "", before: newline, kind: .paragraph), at: i + 1)
                }
                let following = document.blocks[i + 1].id
                document.blocks.insert(contentsOf: images, at: i + 1)
                document.focus(following, part: 0, at: NSRange(location: 0, length: 0))
                return
            }
            // Use the normal paragraph split to preserve enclosing styles and link destinations.
            document.split(block.id, at: NSRange(location: field.location + anchor.selected.location, length: 0))
            let right = document.blocks[i + 1].id
            if document.blocks[i].payload.isEmpty {
                images[0].before = block.before
                document.blocks.replaceSubrange(i...i, with: images)
            } else { document.blocks.insert(contentsOf: images, at: i + 1) }
            document.focus(right, part: 0, at: document.caret)
        }
        return true
    }
}
