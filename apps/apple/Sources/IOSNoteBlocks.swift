import CoreGraphics
import Foundation
import Markdown
import Observation

/// The Markdown file remains authoritative. AST ranges identify movable units;
/// separators and unsupported syntax survive ordinary edits byte for byte.
struct IOSNoteBlock: Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case item(depth: Int)
        case quote, code, table, image, callout, formula, divider, preserved
    }
    enum Marker: Equatable { case bullet(Int), number(Int), task(Bool) }
    var checked: Bool? {
        let marker = prefix.trimmingCharacters(in: .whitespaces).lowercased()
        if marker.hasSuffix("[x]") { return true }
        return marker.hasSuffix("[ ]") ? false : nil
    }

    var id = UUID()
    var source: String
    var before: String
    var kind: Kind

    /// Web serializes paragraphs that contain mixed HTML marks as a single HTML element.
    /// Keep the outer attributes verbatim when its text is edited.
    private static let htmlTextBlock = try! NSRegularExpression(
        pattern: #"^\s*<(p|h[1-6])\b[^>]*>((?:(?!</?(?:p|h[1-6])\b).)*)</\1>\s*$"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    static func htmlText(in source: String) -> (kind: Kind, range: NSRange)? {
        guard source.first(where: { !$0.isWhitespace }) == "<",
              let match = htmlTextBlock.firstMatch(in: source, range: NSRange(location: 0, length: source.utf16.count)) else { return nil }
        let tag = (source as NSString).substring(with: match.range(at: 1)).lowercased()
        return (Int(tag.dropFirst()).map(Kind.heading) ?? .paragraph, match.range(at: 2))
    }
    var prefix: String {
        let pattern: String
        switch kind {
        case .heading: pattern = #"^ {0,3}#{1,6}(?:[ \t]+|$)"#
        case .item: pattern = #"^[ \t]*(?:[-+*]|\d+[.)])(?:[ \t]+(?:\[[ xX]\](?:[ \t]+|$))?|$)"#
        default: return ""
        }
        return source.range(of: pattern, options: .regularExpression).map { String(source[$0]) } ?? ""
    }
    var payload: String { (source as NSString).substring(with: textRange) }
    var ordinal: Int? {
        let digits = prefix.drop(while: { $0.isWhitespace }).prefix(while: { $0.isNumber })
        return Int(digits)
    }
    var level: Int? {
        if case .heading(let n) = kind { return n }
        return nil
    }
    var depth: Int? {
        if case .item(let n) = kind { return n }
        return nil
    }
}

@Observable final class IOSNoteBlocks {
    var blocks: [IOSNoteBlock] = []
    private var tail = ""
    private(set) var source = ""
    struct ImageReference {
        let target: String
        var caption: String?
        var standalone = false
        var range: NSRange?
    }
    @ObservationIgnored private var galleryReferences: (source: String, lines: [Int: [ImageReference]])?

    /// Resolve reference-style images against the whole document and keep their source order during editing.
    func imageReferencesByLine(includeRanges: Bool = false) -> [Int: [ImageReference]] {
        if !includeRanges, let cached = galleryReferences, cached.source == source { return cached.lines }
        guard source.contains("![") || source.localizedCaseInsensitiveContains("<img") else { return [:] }
        var replacements: [(NSRange, Int)] = []
        let normalized = MarkdownTarget.readerSource(source, preservingHTML: true, onReplacement: includeRanges ? {
            replacements.append(($0, $1.utf16.count - $0.length))
        } : nil)
        // Markdown reports UTF-8 columns in reader-normalized text. Map them back before editing the file.
        var linesUTF8 = [0]
        if includeRanges {
            var previous: UInt8?
            for (offset, byte) in normalized.utf8.enumerated() {
                if byte == 10 && previous == 13 { linesUTF8[linesUTF8.count - 1] = offset + 1 }
                else if byte == 10 || byte == 13 { linesUTF8.append(offset + 1) }
                previous = byte
            }
        }
        func originalOffset(_ position: SourceLocation) -> Int? {
            guard includeRanges, linesUTF8.indices.contains(position.line - 1),
                  let index = normalized.utf8.index(normalized.utf8.startIndex, offsetBy: linesUTF8[position.line - 1] + position.column - 1,
                                                    limitedBy: normalized.utf8.endIndex) else { return nil }
            var offset = index.utf16Offset(in: normalized)
            for (range, delta) in replacements.reversed() {
                if offset < NSMaxRange(range) + delta { break }
                offset -= delta
            }
            return offset
        }
        func originalRange(_ node: any Markup) -> NSRange? {
            guard let span = node.range, let lower = originalOffset(span.lowerBound), let upper = originalOffset(span.upperBound),
                  lower <= upper, upper <= source.utf16.count else { return nil }
            return NSRange(location: lower, length: upper - lower)
        }
        var lines: [Int: [ImageReference]] = [:]
        func visit(_ node: any Markup, standalone: Bool = false) {
            let line = node.range?.lowerBound.line ?? 1
            if let image = node as? Markdown.Image, let target = image.source {
                lines[line, default: []].append(ImageReference(target: target, standalone: standalone, range: originalRange(node)))
            } else if let html = (node as? HTMLBlock)?.rawHTML ?? (node as? InlineHTML)?.rawHTML {
                let span = originalRange(node)
                let html = span.map { (source as NSString).substring(with: $0) } ?? html
                let raw = html as NSString
                for match in Self.imageTags.matches(in: html, range: NSRange(location: 0, length: raw.length)) where match.range(at: 1).location != NSNotFound {
                    let tag = raw.substring(with: match.range(at: 1))
                    if let target = MarkdownTarget.attribute("src", in: tag) {
                        let range = span.map { NSRange(location: $0.location + match.range(at: 1).location, length: match.range(at: 1).length) }
                        lines[line, default: []].append(ImageReference(target: target, caption: MarkdownTarget.attribute("data-image-caption", in: tag), range: range))
                    }
                }
            } else {
                let imageParagraph = node is Paragraph && node.children.allSatisfy {
                    $0 is Markdown.Image || $0 is SoftBreak || $0 is LineBreak || ($0 as? Markdown.Text)?.string.allSatisfy(\.isWhitespace) == true
                }
                for child in node.children { visit(child, standalone: imageParagraph) }
            }
        }
        visit(Document(parsing: normalized))
        if !includeRanges { galleryReferences = (source, lines) }
        return lines
    }

    private static let imageTags = try! NSRegularExpression(pattern: #"(?is)<!--.*?-->|<pre\b[^>]*>.*?</pre>|<code\b[^>]*>.*?</code>|(<img\b[^>]*>)"#)
    struct InlineFormat {
        let block: UUID
        let location: Int
        var styles: [IOSInlineStyle: Bool]
        let html: Bool
    }
    var nextFormat: InlineFormat?
    var focused: UUID?
    var focusedPart = 0
    var touch: CGPoint?
    var caret = NSRange(location: 0, length: 0)

    var focusRevision = 0

    func focus(_ block: UUID?, part: Int, at range: NSRange) {
        nextFormat = nil
        focused = block
        focusedPart = part
        caret = range
        touch = nil
        focusRevision &+= 1
    }
    struct Snapshot {
        let blocks: [IOSNoteBlock]
        let tail: String
        let focused: UUID?
        let part: Int
        let selection: NSRange
    }
    func snapshot() -> Snapshot { Snapshot(blocks: blocks, tail: tail, focused: focused, part: focusedPart, selection: caret) }
    func restore(_ saved: Snapshot) {
        blocks = saved.blocks
        tail = saved.tail
        focus(saved.focused, part: saved.part, at: saved.selection)
    }

    struct Parsed: Sendable {
        var blocks: [IOSNoteBlock]
        let tail: String
    }

    func load(_ value: String, reparse: Bool = false, parsed: Parsed? = nil) {
        guard reparse || value != source || blocks.isEmpty else { return }
        var result = parsed ?? Self.parse(value)
        // External updates (including an attachment import) commonly append a block.
        var prior = Dictionary(grouping: blocks, by: \.source).mapValues { Array($0.reversed()) }
        for i in result.blocks.indices {
            if let previous = prior[result.blocks[i].source]?.popLast() { result.blocks[i].id = previous.id }
        }
        tail = result.tail
        blocks = result.blocks
        source = value
        if !blocks.contains(where: { $0.id == focused }) { focused = nil }
    }

    static func parse(_ value: String) -> Parsed {
        let ns = value as NSString
        var lines: [NSRange] = []
        var offset = 0
        while offset < ns.length {
            var end = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            lines.append(NSRange(location: offset, length: contentsEnd - offset))
            offset = end
        }
        var spans: [(Int, Int, IOSNoteBlock.Kind)] = []
        func visit(_ node: any Markup, depth: Int = 0) {
            guard let range = node.range else { return }
            let first = range.lowerBound.line - 1
            let last = min(lines.count - 1, range.upperBound.line - 1)
            guard first >= 0, first <= last else { return }
            let kind: IOSNoteBlock.Kind
            switch node {
            case is OrderedList, is UnorderedList:
                for child in node.children { visit(child, depth: depth) }
                return
            case is ListItem:
                let nested = node.children.filter { $0 is OrderedList || $0 is UnorderedList }
                if let child = nested.first, let line = child.range?.lowerBound.line,
                    node.children.drop(while: { $0.range?.lowerBound.line != line }).allSatisfy({
                        $0 is OrderedList || $0 is UnorderedList
                    })
                {
                    spans.append((first, max(first, line - 2), .item(depth: depth)))
                    for list in nested { visit(list, depth: depth + 1) }
                    return
                }
                kind = .item(depth: depth)
            case is Paragraph where first < last:
                var imageLines = IndexSet((first...last).filter { line in
                    let text = ns.substring(with: lines[line]).trimmingCharacters(in: .whitespaces)
                    return text.hasPrefix("![") || text.lowercased().hasPrefix("<img ")
                })
                if !imageLines.isEmpty {
                    // At the start of a continuation line, image syntax inside a code span is literal.
                    func excludeCode(_ child: any Markup) {
                        if child is InlineCode, let span = child.range {
                            imageLines.remove(integersIn: span.lowerBound.line..<span.upperBound.line)
                        } else {
                            for nested in child.children { excludeCode(nested) }
                        }
                    }
                    excludeCode(node)
                }
                if !imageLines.isEmpty {
                    var start = first
                    for image in imageLines {
                        if start < image { spans.append((start, image - 1, .paragraph)) }
                        spans.append((image, image, .image))
                        start = image + 1
                    }
                    if start <= last { spans.append((start, last, .paragraph)) }
                    return
                }
                let line = ns.substring(with: lines[first]).trimmingCharacters(in: .whitespaces)
                kind = line.hasPrefix("$$") ? .formula : .paragraph
            case let h as Heading: kind = .heading(h.level)
            case is CodeBlock: kind = .code
            case is BlockQuote: kind = .quote
            case is Table: kind = .table
            case is ThematicBreak: kind = .divider
            default:
                let line = ns.substring(with: lines[first]).trimmingCharacters(in: .whitespaces).lowercased()
                if line.hasPrefix("![") || line.hasPrefix("<img") || line.hasPrefix("<figure") {
                    kind = .image
                } else if line.hasPrefix("<aside") {
                    kind = .callout
                } else if line.hasPrefix("<table") {
                    kind = .table
                } else if line.hasPrefix("$$") {
                    kind = .formula
                } else {
                    if node is HTMLBlock {
                        let raw = ns.substring(with: NSUnionRange(lines[first], lines[last]))
                        kind = IOSNoteBlock.htmlText(in: raw)?.kind ?? .preserved
                    } else { kind = .paragraph }
                }
            }
            spans.append((first, last, kind))
        }
        for child in Document(parsing: value).children { visit(child) }
        var result: [IOSNoteBlock] = []

        // Each empty editor paragraph contributes two line breaks to the original Markdown.
        func appendBlankParagraphs(from gap: String, reserving breaksToKeep: Int) -> String {
            let lineBreaks = gap.indices.filter { gap[$0].isNewline }
            var start = gap.startIndex
            for index in stride(from: 1, to: lineBreaks.count - breaksToKeep, by: 2) {
                let end = gap.index(after: lineBreaks[index])
                result.append(.init(source: "", before: String(gap[start..<end]), kind: .paragraph))
                start = end
            }
            return String(gap[start...])
        }

        var cursor = 0
        func append(_ end: Int, from start: Int, kind: IOSNoteBlock.Kind) {
            guard start >= cursor, end >= start else { return }
            var gap = ns.substring(with: NSRange(location: cursor, length: start - cursor))
            if !gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.init(source: gap, before: "", kind: .preserved))
                gap = ""
            } else {
                switch kind {
                case .item where result.last?.depth != nil: break
                default:
                    if result.isEmpty, gap.filter(\.isNewline).count >= 2 {
                        result.append(.init(source: "", before: "", kind: .paragraph))
                    }
                    gap = appendBlankParagraphs(from: gap, reserving: 1)
                }
            }
            result.append(
                .init(source: ns.substring(with: NSRange(location: start, length: end - start)), before: gap, kind: kind))
            cursor = end
        }
        for (first, last, kind) in spans {
            var final = last
            if kind == .formula, ns.substring(with: lines[first]).trimmingCharacters(in: .whitespaces) == "$$",
                let close = lines.indices.dropFirst(first + 1).first(where: {
                    ns.substring(with: lines[$0]).trimmingCharacters(in: .whitespaces) == "$$"
                })
            {
                final = close
            }
            while final > first, ns.substring(with: lines[final]).trimmingCharacters(in: .whitespaces).isEmpty { final -= 1 }
            append(NSMaxRange(lines[final]), from: lines[first].location, kind: kind)
        }
        var tail = ns.substring(from: cursor)
        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.append(.init(source: tail, before: "", kind: .paragraph))
            tail = ""
        } else {
            let onlyWhitespace = result.isEmpty
            if onlyWhitespace { result.append(.init(source: "", before: "", kind: .paragraph)) }
            tail = appendBlankParagraphs(from: tail, reserving: 0)
            if onlyWhitespace && result.count == 1 {
                result[0].source = tail
                tail = ""
            }
        }
        return Parsed(blocks: result, tail: tail)
    }

    func index(_ id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }
    func offset(of i: Int) -> Int {
        blocks[..<i].reduce(0) { $0 + $1.before.utf16.count + $1.source.utf16.count } + blocks[i].before.utf16.count
    }
    func serialize() -> String {
        source = blocks.map { $0.before + $0.source }.joined() + tail
        return source
    }
    func update(_ id: UUID, to text: String) {
        guard let i = index(id) else { return }
        if blocks[i].kind == .paragraph, blocks[i].source.isEmpty,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, blocks.indices.contains(i + 1) {
            let gap = blocks[i + 1].before
            let breaks = gap.filter(\.isNewline)
            // Filling a recovered empty row must keep the following paragraph separate on reload.
            if breaks.count == 1 { blocks[i + 1].before = String(breaks) + gap }
        }
        blocks[i].source = text
    }

    func beginBodyParagraph(with text: String) {
        if blocks.first?.kind != .paragraph || blocks.first?.source.isEmpty != true {
            if !blocks.isEmpty { blocks[0].before = (source.contains("\r\n") ? "\r\n\r\n" : "\n\n") + blocks[0].before }
            blocks.insert(.init(source: "", before: "", kind: .paragraph), at: 0)
        }
        blocks[0].source = text
        focus(blocks[0].id, part: 0, at: NSRange(location: 0, length: 0))
    }

    func appendParagraph() {
        if let last = blocks.last, last.source.isEmpty {
            focused = last.id
        } else {
            let next = IOSNoteBlock(source: "", before: source.contains("\r\n") ? "\r\n\r\n" : "\n\n", kind: .paragraph)
            blocks.append(next)
            focused = next.id
        }
        focusedPart = 0
        touch = nil
        caret = NSRange(location: 0, length: 0)
    }

    func mergePrevious(_ id: UUID) -> Bool {
        guard let i = index(id), i > 0 else { return false }
        let previous = blocks[i - 1]
        guard previous.kind == .paragraph || previous.level != nil || previous.depth != nil else { return false }
        let next = blocks.remove(at: i)
        let content = previous.usesHTMLFields && !next.usesHTMLFields
            ? IOSInlineMarkup(next.payload).htmlField(at: NSRange(location: 0, length: 0)).source : next.payload
        let join = NSRange(location: NSMaxRange(previous.textRange), length: 0)
        blocks[i - 1].source = (previous.source as NSString).replacingCharacters(in: join, with: content)
        focus(previous.id, part: 0, at: join)
        return true
    }

    func removeEmptyBlock(at i: Int) {
        let block = blocks[i]
        func position(in block: IOSNoteBlock, atEnd: Bool) -> (id: UUID, part: Int, offset: Int)? {
            let parts = block.formatParts
            guard let part = atEnd ? parts.last : parts.first,
                  let range = block.kind == .formula ? block.formulaField.range : block.formatField(part) else { return nil }
            return (block.id, part, atEnd ? NSMaxRange(range) : range.location)
        }
        let earlier = blocks[..<i], later = blocks.dropFirst(i + 1)
        let target = earlier.last.flatMap { position(in: $0, atEnd: true) }
            ?? later.first.flatMap { position(in: $0, atEnd: false) }
            ?? earlier.dropLast().reversed().lazy.compactMap { position(in: $0, atEnd: true) }.first
            ?? later.dropFirst().lazy.compactMap { position(in: $0, atEnd: false) }.first
        if target == nil && (block.kind != .paragraph || blocks.count == 1) {
            let paragraph = IOSNoteBlock(source: "", before: block.before, kind: .paragraph)
            blocks[i] = paragraph
            focus(paragraph.id, part: 0, at: NSRange(location: 0, length: 0))
            return
        }
        blocks.remove(at: i)
        if blocks.indices.contains(i) {
            if i == 0 {
                blocks[i].before = block.before
            } else if blocks[i].before.filter(\.isNewline).count < 2 {
                // Keep the surrounding blocks distinct when one separator was a single newline.
                blocks[i].before = block.before.filter(\.isNewline).count >= 2 ? block.before : block.before + blocks[i].before
            }
        }
        focus(target?.id, part: target?.part ?? 0, at: NSRange(location: target?.offset ?? 0, length: 0))
    }

    func removeEmptyCalloutParagraph(at i: Int, part: Int) -> Bool {
        let block = blocks[i]
        let fields = block.calloutFields
        guard fields.indices.contains(part), fields[part].range.length == 0 else { return false }
        if fields.count == 1 {
            let empty = #"\A\s*<aside\b[^>]*>\s*(?:<p\b[^>]*>\s*</p>\s*)?</aside>\s*\z"#
            guard !block.captures(empty, group: 0).isEmpty else { return false }
            removeEmptyBlock(at: i)
        } else {
            let raw = block.source as NSString
            let full = NSRange(location: 0, length: raw.length)
            guard let match = Self.emptyCalloutParagraph.matches(in: block.source, range: full)
                .first(where: { $0.range(at: 1) == fields[part].range }) else { return false }
            update(block.id, to: raw.replacingCharacters(in: match.range, with: ""))
            let offset = part == 0 ? fields[1].range.location - match.range.length : NSMaxRange(fields[part - 1].range)
            focus(block.id, part: max(0, part - 1), at: NSRange(location: offset, length: 0))
        }
        return true
    }

    private static let emptyCalloutParagraph = try! NSRegularExpression(pattern: #"<p\b[^>]*>()</p>"#, options: .caseInsensitive)

    func split(_ id: UUID, at range: NSRange) {
        guard let i = index(id) else { return }
        let block = blocks[i]
        let text = block.source as NSString
        guard NSMaxRange(range) <= text.length else { return }
        let field = block.textRange
        guard range.location >= field.location, NSMaxRange(range) <= NSMaxRange(field) else { return }
        let markup = IOSInlineMarkup(text.substring(with: field))
        let from = range.location - field.location
        let to = from + range.length
        let html = IOSNoteBlock.htmlText(in: block.source) != nil
        let left = text.substring(to: field.location) + markup.fragment(NSRange(location: 0, length: from)) + text.substring(from: NSMaxRange(field))
        let fragment = markup.fragment(NSRange(location: to, length: field.length - to))
        let right = html && !fragment.isEmpty ? "<p>" + fragment + "</p>" : fragment
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        let list = block.depth != nil && !block.payload.isEmpty
        let prefix = list ? block.prefix.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive) : ""
        if block.depth != nil && block.payload.isEmpty {
            blocks[i].source = ""
            blocks[i].kind = .paragraph
            blocks[i].before = i == 0 ? block.before : newline + newline
            caret = .init(location: 0, length: 0)
            return
        }
        blocks[i].source = left
        let next = IOSNoteBlock(
            source: prefix + right, before: list ? newline : newline + newline, kind: list ? block.kind : .paragraph)
        blocks.insert(next, at: i + 1)
        focused = next.id
        focusedPart = 0
        touch = nil
        caret = NSRange(location: next.textRange.location, length: 0)
    }

    private func orderedPeers(at i: Int) -> [Int] {
        guard let depth = blocks[i].depth, blocks[i].ordinal != nil else { return [] }
        func belongs(_ n: Int) -> Bool {
            guard let d = blocks[n].depth else { return false }
            return d > depth || (d == depth && blocks[n].ordinal != nil)
        }
        var start = i
        var end = i + 1
        while start > 0 && belongs(start - 1) { start -= 1 }
        while end < blocks.count && belongs(end) { end += 1 }
        return (start..<end).filter { blocks[$0].depth == depth }
    }
    func listMarker(for block: IOSNoteBlock) -> IOSNoteBlock.Marker {
        if let checked = block.checked { return .task(checked) }
        guard let depth = block.depth, let i = index(block.id) else { return .bullet(1) }
        if block.ordinal == nil {
            var ancestors = depth, level = 1
            for parent in blocks[..<i].reversed() {
                guard ancestors > 0, let d = parent.depth else { break }
                if d < ancestors {
                    if parent.ordinal == nil { level += 1 }
                    ancestors = d
                }
            }
            return .bullet(level)
        }
        // Markdown permits every source line of an ordered list to use "1.".
        var n = i
        var distance = 0
        var first = i
        while n > 0 {
            n -= 1
            guard let previous = blocks[n].depth, previous >= depth else { break }
            if previous > depth { continue }
            guard blocks[n].ordinal != nil else { break }
            first = n
            distance += 1
        }
        return .number((blocks[first].ordinal ?? 1) + distance)
    }

    func move(_ id: UUID, beside target: UUID, after: Bool) -> Bool {
        guard let i = index(id), let j = index(target), i != j else { return false }
        func end(_ start: Int) -> Int {
            let block = blocks[start]
            if let level = block.level {
                return blocks.indices.dropFirst(start + 1).first { (blocks[$0].level ?? Int.max) <= level } ?? blocks.count
            }
            if let depth = block.depth {
                return blocks.indices.dropFirst(start + 1).first { (blocks[$0].depth ?? -1) <= depth } ?? blocks.count
            }
            return start + 1
        }
        let stop = end(i)
        guard !(i..<stop).contains(j) else { return false }
        guard (blocks[i].depth ?? 0) == (blocks[j].depth ?? 0) else { return false }
        let destination =
            after ? ((blocks[i].level != nil && blocks[j].level != nil || blocks[j].depth != nil) ? end(j) : j + 1) : j
        guard !(i...stop).contains(destination) else { return false }
        let peers = orderedPeers(at: i)
        let ordinals = peers.contains(j) ? peers.compactMap { blocks[$0].ordinal } : []
        let lead = blocks[0].before
        let predecessors = Dictionary(uniqueKeysWithValues: zip(blocks.dropFirst().map(\.id), blocks.map(\.id)))
        let priorListNeighbors = Set(
            blocks.indices.dropFirst().filter {
                blocks[$0 - 1].depth != nil && blocks[$0].depth != nil
            }.map { blocks[$0].id })
        let group = Array(blocks[i..<stop])
        blocks.removeSubrange(i..<stop)
        blocks.insert(contentsOf: group, at: destination > i ? destination - group.count : destination)
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        blocks[0].before = lead
        for n in blocks.indices.dropFirst() {
            guard predecessors[blocks[n].id] != blocks[n - 1].id else { continue }
            let listPair = blocks[n].depth != nil && blocks[n - 1].depth != nil
            if (listPair && !priorListNeighbors.contains(blocks[n].id)) || blocks[n].before.isEmpty
                || (!listPair && !blocks[n].before.contains(newline + newline))
            {
                blocks[n].before = listPair ? newline : newline + newline
            }
        }
        if !ordinals.isEmpty, let moved = index(id) {
            for (n, ordinal) in zip(orderedPeers(at: moved), ordinals) {
                if let digits = blocks[n].source.range(of: #"(?<=^|\s)\d+(?=[.)]\s)"#, options: .regularExpression) {
                    blocks[n].source.replaceSubrange(digits, with: String(ordinal))
                }
            }
        }
        focused = nil
        return true
    }
}

extension IOSNoteBlock {
    func captures(_ pattern: String, group: Int = 1, in region: NSRange? = nil) -> [NSRange] {
        let entire = NSRange(location: 0, length: source.utf16.count)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        else { return [] }
        return regex.matches(in: source, range: region ?? entire).map { $0.range(at: group) }
    }
    var textRange: NSRange {
        if (level != nil || kind == .paragraph), let html = Self.htmlText(in: source) { return html.range }
        if level != nil {
            if let value = captures(#"^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+[ \t]*)?$"#).first { return value }
            if let value = captures(#"^(.*?)\r?\n {0,3}(?:=+|-+)[ \t]*$"#).first { return value }
        }
        let start = prefix.utf16.count
        return NSRange(location: start, length: source.utf16.count - start)
    }
}

extension IOSNoteBlock {
    struct FormulaField {
        let range: NSRange
        var afterText = ""
        var singleLine = false
    }

    var formulaField: FormulaField {
        if let range = captures(#"\A[ \t]*\$\$[ \t]*\r?\n(.*?)\r?\n[ \t]*\$\$[ \t]*\z"#).first {
            return FormulaField(range: range)
        }
        if let lineBreak = captures(#"\A[ \t]*\$\$[ \t]*(\r?\n)[ \t]*\$\$[ \t]*\z"#).first {
            return FormulaField(range: NSRange(location: NSMaxRange(lineBreak), length: 0),
                                afterText: (source as NSString).substring(with: lineBreak))
        }
        if let range = captures(#"\A[ \t]*\$\$(.*?)\$\$[ \t]*\z"#).first {
            return FormulaField(range: range, singleLine: !source.contains(where: \.isNewline))
        }
        return FormulaField(range: textRange)
    }

    struct CodeField {
        struct Info {
            let language: String
            let range: NSRange
            let hasParameters: Bool
        }

        let range: NSRange
        let indent: Int
        var beforeText = "", afterText = ""
        var info: Info? = nil

        static let opening = try! NSRegularExpression(pattern: #"\A( {0,3})(`{3,}|~{3,})[ \t]*([^ \t\r\n]*)([^\r\n]*)(\r?\n|\z)"#)
        static let breaks = (0...4).map { width in
            try! NSRegularExpression(pattern: width == 4 ? #"\r?\n(?: {0,3}\t| {0,4})"# : "\\r?\\n {0,\(width)}")
        }

        func text(in source: NSString, length: Int? = nil, newline: String = "\n") -> String {
            let text = source.substring(with: NSRange(location: range.location, length: length ?? range.length))
            return Self.breaks[indent].stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count),
                                                               withTemplate: newline)
        }
    }

    var codeText: String {
        codeField.text(in: source as NSString)
    }

    static func codeFence(for text: String) -> String {
        let longest = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
        return String(repeating: "`", count: max(3, longest + 1))
    }

    func changingCodeLanguage(to language: String, newline: String) -> IOSNoteBlock {
        let field = codeField
        let original = source as NSString
        var updated = self
        if let info = field.info {
            var replacement = language
            if info.hasParameters {
                if language.isEmpty { replacement = "text" }
                else if info.range.length == 0 { replacement += " " }
            }
            updated.source = original.replacingCharacters(in: info.range, with: replacement)
        } else if !language.isEmpty {
            let text = field.text(in: original, newline: newline)
            let fence = Self.codeFence(for: text)
            updated.source = fence + language + newline + text + newline + fence
        }
        return updated
    }

    var codeField: CodeField {
        let ns = source as NSString
        let full = NSRange(location: 0, length: ns.length)
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        guard let open = CodeField.opening.firstMatch(in: source, range: full) else {
            let indent = source.range(of: #"^(?: {0,3}\t| {0,4})"#, options: .regularExpression).map { source[$0].utf16.count } ?? 0
            return CodeField(range: NSRange(location: indent, length: ns.length - indent), indent: 4)
        }
        let fence = ns.substring(with: open.range(at: 2))
        let start = NSMaxRange(open.range)
        let indent = open.range(at: 1).length
        var end = ns.length, closeAtStart = false
        if start < end {
            var last = 0, lastEnd = 0
            ns.getLineStart(&last, end: nil, contentsEnd: &lastEnd, for: NSRange(location: end - 1, length: 0))
            let line = ns.substring(with: NSRange(location: last, length: lastEnd - last))
            let spaces = line.prefix { $0 == " " }.count
            let closing = line.dropFirst(spaces).prefix { $0 == fence.first }
            if last >= start, spaces <= 3, closing.count >= fence.count,
               line.dropFirst(spaces + closing.count).allSatisfy({ $0 == " " || $0 == "\t" }) {
                end = last
                closeAtStart = end == start
                if end > start, ns.character(at: end - 1) == 10 { end -= 1 }
                if end > start, ns.character(at: end - 1) == 13 { end -= 1 }
            }
        }
        let spaces = ns.substring(with: NSRange(location: start, length: min(indent, end - start))).prefix { $0 == " " }.count
        let word = open.range(at: 3)
        let token = ns.substring(with: word)
        let parametersOnly = token.hasPrefix("{") || token.contains("=")
        let parameters = ns.substring(with: open.range(at: 4)).trimmingCharacters(in: .whitespaces)
        let info = CodeField.Info(language: parametersOnly ? "" : token,
                                  range: parametersOnly ? NSRange(location: word.location, length: 0) : word,
                                  hasParameters: parametersOnly || !parameters.isEmpty)
        return CodeField(range: NSRange(location: start + spaces, length: end - start - spaces), indent: indent,
                         beforeText: open.range(at: 5).length == 0 ? newline : "", afterText: closeAtStart ? newline : "",
                         info: info)
    }
}
