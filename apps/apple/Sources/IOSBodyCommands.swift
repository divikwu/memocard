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
    func formatField(_ part: Int) -> NSRange? {
        switch kind {
        case .paragraph, .heading, .item: return textRange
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
            let longest = payload.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(3, longest + 1))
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
