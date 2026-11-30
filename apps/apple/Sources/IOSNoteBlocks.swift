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
    var id = UUID()
    var source: String
    var before: String
    var kind: Kind

    var prefix: String {
        let pattern: String
        switch kind {
        case .heading: pattern = #"^ {0,3}#{1,6}(?:[ \t]+|$)"#
        case .item: pattern = #"^[ \t]*(?:[-+*]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?"#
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
    struct InlineFormat {
        let block: UUID
        let location: Int
        let prefix, suffix: String
    }
    var nextFormat: InlineFormat?
    var focused: UUID?
    var focusedPart = 0
    var touch: CGPoint?
    var caret = NSRange(location: 0, length: 0)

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
                let imageLines = (first...last).filter { line in
                    let text = ns.substring(with: lines[line]).trimmingCharacters(in: .whitespaces)
                    return text.hasPrefix("![") || text.lowercased().hasPrefix("<img ")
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
                    kind = node is HTMLBlock ? .preserved : .paragraph
                }
            }
            spans.append((first, last, kind))
        }
        for child in Document(parsing: value).children { visit(child) }
        var result: [IOSNoteBlock] = []
        var cursor = 0
        func append(_ end: Int, from start: Int, kind: IOSNoteBlock.Kind) {
            guard start >= cursor, end >= start else { return }
            var gap = ns.substring(with: NSRange(location: cursor, length: start - cursor))
            if !gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.init(source: gap, before: "", kind: .preserved))
                gap = ""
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
        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || result.isEmpty {
            result.append(.init(source: tail, before: "", kind: .paragraph))
            tail = ""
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
        blocks[i].source = text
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
        let content = blocks.remove(at: i).payload
        blocks[i - 1].source += content
        focusedPart = 0
        touch = nil
        focused = previous.id
        caret = NSRange(location: previous.source.utf16.count, length: 0)
        return true
    }

    func split(_ id: UUID, at range: NSRange) {
        guard let i = index(id) else { return }
        let block = blocks[i]
        let text = block.source as NSString
        guard NSMaxRange(range) <= text.length else { return }
        var left = text.substring(to: range.location)
        var right = text.substring(from: NSMaxRange(range))
        // Carry enclosing inline markup across a paragraph break, including a
        // link's destination, without serializing the rest of the note.
        if !right.isEmpty, left.count > block.prefix.count {
            var opening = ""
            var closing = ""
            let lines = block.source.components(separatedBy: "\n")
            func offset(_ point: SourceLocation) -> Int? {
                guard lines.indices.contains(point.line - 1) else { return nil }
                let line = lines[point.line - 1]
                let byte = point.column - 1
                guard (0...line.utf8.count).contains(byte),
                    let index = String.Index(line.utf8.index(line.utf8.startIndex, offsetBy: byte), within: line)
                else { return nil }
                return lines.prefix(point.line - 1).reduce(0) { $0 + $1.utf16.count + 1 } + line[..<index].utf16.count
            }
            func inspect(_ node: any Markup) {
                if node is Strong || node is Emphasis || node is Strikethrough || node is Link,
                    node.childCount > 0, let outer = node.range, let first = node.child(at: 0)?.range,
                    let last = node.child(at: node.childCount - 1)?.range,
                    let a = offset(outer.lowerBound), let b = offset(first.lowerBound),
                    let c = offset(last.upperBound), let d = offset(outer.upperBound),
                    a <= b, b < range.location, NSMaxRange(range) < c, c <= d
                {
                    opening += text.substring(with: NSRange(location: a, length: b - a))
                    closing = text.substring(with: NSRange(location: c, length: d - c)) + closing
                }
                for child in node.children { inspect(child) }
            }
            inspect(Document(parsing: block.source))
            if !opening.isEmpty {
                let before = String(left.reversed().prefix { $0.isWhitespace }.reversed())
                let after = String(right.prefix { $0.isWhitespace })
                left = left.dropLast(before.count) + closing + before
                right = after + opening + right.dropFirst(after.count)
            }
        }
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
        caret = NSRange(location: prefix.utf16.count, length: 0)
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
    func listMarker(for block: IOSNoteBlock) -> String {
        guard let depth = block.depth, block.ordinal != nil, let i = index(block.id) else {
            return block.depth == 0 ? "•" : "◦"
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
        return String((blocks[first].ordinal ?? 1) + distance) + "."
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
        if level != nil {
            if let value = captures(#"^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+[ \t]*)?$"#).first { return value }
            if let value = captures(#"^(.*?)\r?\n {0,3}(?:=+|-+)[ \t]*$"#).first { return value }
        }
        let start = prefix.utf16.count
        return NSRange(location: start, length: source.utf16.count - start)
    }
    struct Cell {
        var range: NSRange
        var header: Bool
        var columns = 1
    }
    var rows: [[Cell]] {
        let ns = source as NSString
        if source.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
            return captures(#"<tr\b[^>]*>(.*?)</tr>"#).map { row in
                let whole = captures(#"<t[dh]\b[^>]*>(.*?)</t[dh]>"#, group: 0, in: row)
                let contents = captures(#"<t[dh]\b[^>]*>(.*?)</t[dh]>"#, in: row)
                return zip(whole, contents).map { tag, value in
                    let opening = ns.substring(with: tag)
                    let span = Int(MarkdownTarget.attribute("colspan", in: opening) ?? "") ?? 1
                    return Cell(range: value, header: opening.lowercased().hasPrefix("<th"), columns: min(32, max(1, span)))
                }
            }
        }
        var rows: [[Cell]] = []
        for (index, line) in captures(#"(?m)^([^\r\n]+)"#).enumerated() where index != 1 {
            let bars = captures(#"(?<!\\)\|"#, group: 0, in: line)
            var start = line.location
            var row: [Cell] = []
            for end in bars.map(\.location) + [NSMaxRange(line)] {
                let raw = NSRange(location: start, length: end - start)
                let token = ns.substring(with: raw)
                if !token.trimmingCharacters(in: .whitespaces).isEmpty || (start != line.location && end != NSMaxRange(line)) {
                    let trim = token.trimmingCharacters(in: .whitespaces)
                    let skip = token.prefix(while: { $0.isWhitespace }).utf16.count
                    row.append(Cell(range: NSRange(location: start + skip, length: trim.utf16.count), header: index == 0))
                }
                start = end + 1
            }
            rows.append(row)
        }
        return rows
    }
}
