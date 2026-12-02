import Foundation
import Markdown

/// The quote remains one movable Markdown block. Its editable paragraphs use source line IDs,
/// so a list marker, a quote rail and a blank separator never become part of a text selection.
struct IOSQuoteField: Identifiable {
    let lines: ClosedRange<Int>
    let range: NSRange
    let quoteDepth, listDepth: Int
    let marker: IOSNoteBlock.Marker?
    var checkbox: NSRange? = nil
    let continuation: String
    var id: Int { lines.lowerBound }

    private static let quotePrefix = try! NSRegularExpression(pattern: #"^(?: {0,3}>[ \t]?)*"#)
    private static let taskPrefix = try! NSRegularExpression(pattern: #"^\[([ xX])\][ \t]+"#)
    static let lineBreak = try! NSRegularExpression(pattern: #"( {2,}|\\)?\r?\n(?:[ \t]{0,3}>[ \t]?)*[ \t]*"#)

    static func fields(in source: String, including activeLine: Int? = nil) -> [Self] {
        let ns = source as NSString
        var lines: [NSRange] = []
        var offset = 0
        repeat {
            var next = 0, end = 0
            ns.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: offset, length: 0))
            lines.append(NSRange(location: offset, length: end - offset))
            offset = next
        } while offset < ns.length

        var fields: [Self] = []
        func add(_ node: any Markup, quote: Int, list: Int, marker: IOSNoteBlock.Marker?, empty: Bool = false) {
            guard let bounds = node.range else { return }
            let first = bounds.lowerBound.line - 1, last = bounds.upperBound.line - 1
            guard lines.indices.contains(first), lines.indices.contains(last) else { return }
            let line = ns.substring(with: lines[first])
            let bytes = line.utf8.prefix(max(0, bounds.lowerBound.column - 1))
            let prefix = empty ? line : String(decoding: bytes, as: UTF8.self)
            let quoteLength = quotePrefix.firstMatch(in: prefix, range: NSRange(location: 0, length: prefix.utf16.count))!.range.length
            let continuation = (prefix as NSString).substring(to: quoteLength) + String(repeating: " ", count: prefix.utf16.count - quoteLength)
            var start = lines[first].location + prefix.utf16.count
            var symbol = marker
            var checkbox: NSRange?
            if marker != nil, let task = taskPrefix.firstMatch(in: source, range: NSRange(location: start, length: NSMaxRange(lines[first]) - start)) {
                checkbox = task.range(at: 1)
                symbol = .task(ns.substring(with: task.range(at: 1)).lowercased() == "x")
                start = NSMaxRange(task.range)
            }
            fields.append(Self(lines: first...last, range: NSRange(location: start, length: NSMaxRange(lines[last]) - start),
                               quoteDepth: quote, listDepth: list, marker: symbol, checkbox: checkbox, continuation: continuation))
        }
        func visit(_ node: any Markup, quote: Int, list: Int, bullets: Int, marker: IOSNoteBlock.Marker? = nil) {
            switch node {
            case is BlockQuote:
                if node.childCount == 0 { add(node, quote: quote + 1, list: list, marker: marker, empty: true) }
                for child in node.children { visit(child, quote: quote + 1, list: list, bullets: bullets) }
            case is OrderedList, is UnorderedList:
                let ordered = node as? OrderedList
                let level = bullets + (ordered == nil ? 1 : 0)
                for (index, item) in node.children.enumerated() {
                    let symbol = ordered.map { IOSNoteBlock.Marker.number(Int($0.startIndex) + index) } ?? .bullet(level)
                    if item.childCount == 0 { add(item, quote: quote, list: list + 1, marker: symbol, empty: true) }
                    for (part, child) in item.children.enumerated() {
                        visit(child, quote: quote, list: list + 1, bullets: level, marker: part == 0 ? symbol : nil)
                    }
                }
            default:
                add(node, quote: quote, list: list, marker: marker)
            }
        }
        for node in Document(parsing: source).children { visit(node, quote: 0, list: 0, bullets: 0) }
        // Keep a paragraph editable while its last character is deleted. cmark omits blank quoted lines.
        if let i = activeLine ?? (fields.isEmpty ? 0 : nil), lines.indices.contains(i), !fields.contains(where: { $0.lines.contains(i) }) {
            let line = ns.substring(with: lines[i])
            let prefix = quotePrefix.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count))!.range
            fields.append(Self(lines: i...i, range: NSRange(location: lines[i].location + prefix.length, length: lines[i].length - prefix.length),
                               quoteDepth: max(1, line.prefix(prefix.length).filter { $0 == ">" }.count),
                               listDepth: 0, marker: nil, continuation: String(line.prefix(prefix.length))))
            fields.sort { $0.id < $1.id }
        }
        return fields
    }
}

extension IOSNoteBlocks {
    func splitQuote(_ id: UUID, part: Int, at selection: NSRange) {
        guard let i = index(id) else { return }
        let raw = blocks[i].source as NSString
        guard let field = IOSQuoteField.fields(in: raw as String, including: part).first(where: { $0.id == part }),
              selection.location >= field.range.location, NSMaxRange(selection) <= NSMaxRange(field.range) else { return }
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        let lineStart = raw.lineRange(for: NSRange(location: field.range.location, length: 0)).location
        let prefix = raw.substring(with: NSRange(location: lineStart, length: field.range.location - lineStart))
        let separator = field.marker == nil ? newline + field.continuation + newline + field.continuation
            : newline + prefix.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive)
        let content = IOSInlineMarkup(raw.substring(with: field.range))
        let left = content.fragment(NSRange(location: 0, length: selection.location - field.range.location))
        let right = content.fragment(NSRange(location: NSMaxRange(selection) - field.range.location, length: NSMaxRange(field.range) - NSMaxRange(selection)))
        let start = raw.substring(to: field.range.location) + left + separator
        update(id, to: start + right + raw.substring(from: NSMaxRange(field.range)))
        focus(id, part: start.utf8.filter { $0 == 10 }.count, at: NSRange(location: start.utf16.count, length: 0))
    }
}
