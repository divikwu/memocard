import Foundation

extension IOSNoteBlock {
    struct HTMLField {
        let range: NSRange
        var marker: String?
    }

    /// Keep editable ranges inside their original HTML paragraphs and list items.
    func htmlFields(in region: NSRange) -> [HTMLField] {
        let ns = source as NSString
        let boundaries = Self.fieldTags.matches(in: source, range: region)
        guard !boundaries.isEmpty else { return [HTMLField(range: region)] }
        var fields: [HTMLField] = [], lists: [Int?] = []
        var start = region.location, marker: String?, emptyParagraph = false
        func append(until end: Int) {
            let range = NSRange(location: start, length: end - start)
            if emptyParagraph || !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields.append(HTMLField(range: range, marker: marker))
                marker = nil
            }
        }
        for match in boundaries {
            append(until: match.range.location)
            let tag = ns.substring(with: match.range(at: 1)).lowercased()
            let opening = ns.substring(with: match.range)
            emptyParagraph = tag == "p"
            switch tag {
            case "ul": lists.append(nil)
            case "ol": lists.append(Int(MarkdownTarget.attribute("start", in: opening) ?? "") ?? 1)
            case "/ul", "/ol": _ = lists.popLast()
            case "li":
                if !lists.isEmpty, let number = lists[lists.count - 1] {
                    marker = "\(number)."
                    lists[lists.count - 1] = number == Int.max ? number : number + 1
                } else { marker = "•" }
            case "/li": marker = nil
            default: break
            }
            start = NSMaxRange(match.range)
        }
        append(until: NSMaxRange(region))
        return fields.isEmpty ? [HTMLField(range: NSRange(location: region.location, length: 0))] : fields
    }
    private static let fieldTags = try! NSRegularExpression(pattern: #"(?i)<(/?(?:p|li|ul|ol))\b[^>]*>"#)
}

struct IOSNoteTable {
    enum Alignment: String { case left, center, right }
    struct Cell: Identifiable {
        var id: Int { fields.lowerBound }
        let fields: Range<Int>
        let header: Bool
        let alignment: Alignment
        let row, column, rowSpan, columnSpan: Int
    }
    var fields: [IOSNoteBlock.HTMLField] = []
    var cells: [Cell] = []
    var rowCount = 0, columnCount = 0
    var caption: String?

    init(_ block: IOSNoteBlock) {
        let source = block.source as NSString
        if block.usesHTMLFields {
            if let range = block.captures(#"<caption\b[^>]*>(.*?)</caption>"#).first {
                let raw = source.substring(with: range).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                caption = MarkdownTarget.decodedEntities(raw)
            }
            let rows = block.captures(#"<tr\b[^>]*>(.*?)</tr>"#)
            rowCount = rows.count
            let sections = block.captures(#"<(?:thead|tbody|tfoot)\b[^>]*>(.*?)</(?:thead|tbody|tfoot)>"#)
            var sectionIndex = 0, sectionEnd = 0
            var occupiedUntil: [Int: Int] = [:]
            for (r, row) in rows.enumerated() {
                if r == sectionEnd {
                    while sectionIndex < sections.count, NSMaxRange(sections[sectionIndex]) <= row.location { sectionIndex += 1 }
                    let section = sectionIndex < sections.count ? sections[sectionIndex] : nil
                    let end = section.map { $0.location > row.location ? $0.location : NSMaxRange($0) } ?? source.length
                    while sectionEnd < rowCount, rows[sectionEnd].location < end { sectionEnd += 1 }
                }
                var column = 0
                for match in Self.htmlCells.matches(in: block.source, range: row) {
                    let opening = source.substring(with: match.range(at: 1))
                    let span = min(1000, max(1, Int(MarkdownTarget.attribute("colspan", in: opening) ?? "") ?? 1))
                    let height = Int(MarkdownTarget.attribute("rowspan", in: opening) ?? "") ?? 1
                    let remaining = sectionEnd - r
                    let rowSpan = height == 0 ? remaining : min(remaining, max(1, height))
                    while (column..<column + span).contains(where: { occupiedUntil[$0, default: 0] > r }) { column += 1 }
                    let style = MarkdownTarget.attribute("style", in: opening) ?? ""
                    let cssAlignment = Self.cssAlignment.firstMatch(in: style, range: NSRange(location: 0, length: style.utf16.count))
                    let align = cssAlignment.map { (style as NSString).substring(with: $0.range(at: 1)) }
                        ?? MarkdownTarget.attribute("align", in: opening)
                    let fieldStart = fields.count
                    fields += block.htmlFields(in: match.range(at: 3))
                    cells.append(Cell(fields: fieldStart..<fields.count, header: source.substring(with: match.range(at: 2)).lowercased() == "th",
                                      alignment: align.flatMap { Alignment(rawValue: $0.lowercased()) } ?? .left,
                                      row: r, column: column, rowSpan: rowSpan, columnSpan: span))
                    for index in column..<column + span { occupiedUntil[index] = r + rowSpan }
                    column += span
                    columnCount = max(columnCount, column)
                }
            }
        } else {
            let lines = block.captures(#"(?m)^([^\r\n]+)"#)
            guard lines.count >= 2 else { return }
            let delimiter = Self.pipeFields(source, line: lines[1])
            let alignments: [Alignment] = delimiter.map {
                let raw = source.substring(with: $0)
                return raw.hasSuffix(":") ? (raw.hasPrefix(":") ? .center : .right) : .left
            }
            columnCount = alignments.count
            for (lineNumber, line) in lines.enumerated() where lineNumber != 1 {
                for (c, range) in Self.pipeFields(source, line: line).prefix(columnCount).enumerated() {
                    let part = fields.count
                    fields.append(.init(range: range))
                    cells.append(Cell(fields: part..<part + 1, header: lineNumber == 0, alignment: alignments[c],
                                      row: rowCount, column: c, rowSpan: 1, columnSpan: 1))
                }
                rowCount += 1
            }
        }
    }

    private static let htmlCells = try! NSRegularExpression(pattern: #"(?is)(<(td|th)\b[^>]*>)(.*?)</\2\s*>"#)
    private static let cssAlignment = try! NSRegularExpression(pattern: #"(?i)(?:^|;)\s*text-align\s*:\s*(left|center|right)\b"#)

    private static func pipeFields(_ source: NSString, line: NSRange) -> [NSRange] {
        var bars: [Int] = [], escaped = false
        for i in line.location..<NSMaxRange(line) {
            let char = source.character(at: i)
            if char == 124 && !escaped { bars.append(i) }
            escaped = char == 92 && !escaped
        }
        var start = line.location, fields: [NSRange] = []
        for end in bars + [NSMaxRange(line)] {
            let range = NSRange(location: start, length: end - start)
            let raw = source.substring(with: range)
            let text = raw.trimmingCharacters(in: .whitespaces)
            let outer = (start == line.location && end != NSMaxRange(line)) || (end == NSMaxRange(line) && start != line.location)
            if !(outer && text.isEmpty) {
                fields.append(NSRange(location: start + raw.prefix(while: { $0.isWhitespace }).utf16.count, length: text.utf16.count))
            }
            start = end + 1
        }
        return fields
    }
}
