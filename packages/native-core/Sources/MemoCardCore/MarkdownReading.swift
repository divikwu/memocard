import Foundation

/// Foundation supplies the CommonMark and GFM structure. Keep the source Markdown
/// untouched, including constructs that need a native presentation adapter.
public struct ReadingBlock: Identifiable {
    public let id: Int
    public private(set) var kind: PresentationIntent.Kind
    public private(set) var text = AttributedString()
    public var images: [String] = []
    public private(set) var cells: [[AttributedString]] = []
    public private(set) var marker: String?
    public private(set) var quoted = false
    public var isImageOnly: Bool {
        kind == .paragraph && !images.isEmpty && marker == nil && !quoted
            && String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var level: Int? {
        if case .header(let level) = kind { return level }
        return nil
    }

    public static func parse(_ source: String, preservingLineBreaks: Bool = false) -> [Self] {
        let document = (try? AttributedString(markdown: MarkdownTarget.readerSource(source))) ?? AttributedString(source)
        var blocks: [Self] = []
        for run in document.runs {
            let stack = run.presentationIntent?.components ?? []
            let table = stack.first {
                if case .table = $0.kind { return true }
                return false
            }
            let identity = table ?? stack.first
            let id = identity?.identity ?? 0
            if blocks.last?.id != id {
                var block = Self(id: id, kind: identity?.kind ?? .paragraph)
                block.quoted = stack.contains { $0.kind == .blockQuote }
                if let ordinal = stack.compactMap({
                    if case .listItem(let n) = $0.kind { return n }
                    return nil
                }).first {
                    block.marker = stack.contains(where: { $0.kind == .orderedList }) ? "\(ordinal)." : "•"
                }
                blocks.append(block)
            }
            let i = blocks.count - 1
            var text = AttributedString(document[run.range])
            if table != nil {
                let row =
                    stack.compactMap {
                        if case .tableRow(let n) = $0.kind { return n }
                        return nil
                    }.first ?? 0
                let col =
                    stack.compactMap {
                        if case .tableCell(let n) = $0.kind { return n }
                        return nil
                    }.first ?? 0
                while blocks[i].cells.count <= row { blocks[i].cells.append([]) }
                while blocks[i].cells[row].count <= col { blocks[i].cells[row].append(AttributedString()) }
                blocks[i].cells[row][col] += text
            } else if let image = run.imageURL {
                blocks[i].images.append(image.relativeString)
            } else {
                if preservingLineBreaks, run.inlinePresentationIntent?.contains(.softBreak) == true {
                    // The parser represents a single Return as a space with a soft-break intent.
                    text = AttributedString("\n")
                } else {
                    text.presentationIntent = nil
                }
                blocks[i].text += text
            }
        }
        return blocks
    }
}

public enum MarkdownTarget {}

public extension MarkdownTarget {
    static func standaloneImages(in source: String) -> [String]? {
        let blocks = ReadingBlock.parse(source, preservingLineBreaks: true)
        guard !blocks.isEmpty, blocks.allSatisfy(\.isImageOnly) else { return nil }
        return blocks.flatMap(\.images)
    }

    private static let readerTokens = try! NSRegularExpression(
        pattern: #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[^\n]*(?:\n|$)|\z)|(\x60+)[^\n]*?\2|!?\[\[[^\]\n]+\]\]|<img\b[^>]*>|!\[\]\(|<aside\b[^>]*>|</aside>|<figure\b[^>]*>|</figure>|</?figcaption>|</?(?:mark|u|sub|sup)\b[^>]*>"#,
        options: .caseInsensitive)

    static func readerSource(_ text: String, preservingHTML: Bool = false,
                             onReplacement: ((NSRange, String) -> Void)? = nil) -> String {
        let result = NSMutableString(string: text)
        for match in readerTokens.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let token = (text as NSString).substring(with: match.range)
            if preservingHTML && token.hasPrefix("<") { continue }
            let lower = token.lowercased()
            let replacement: String
            if token.hasPrefix("![[") || token.hasPrefix("[[") {
                let image = token.hasPrefix("!")
                let parts = token.dropFirst(image ? 3 : 2).dropLast(2).components(separatedBy: "|")
                var url = URLComponents()
                url.scheme = "memocard-wiki"
                url.host = "entry"
                url.queryItems = [URLQueryItem(name: "target", value: parts[0])]
                let label = (parts.last ?? parts[0]).replacingOccurrences(of: "]", with: "\\]")
                replacement = (image ? "!" : "") + "[" + label + "](<" + (url.string ?? "") + ">)"
            } else if token == "![](" {
                replacement = "![图片]("
            } else if lower.hasPrefix("<img") {
                guard let src = attribute("src", in: token) else { continue }
                replacement = "![图片](<" + src + ">)" + (attribute("data-image-caption", in: token).map { "\n\n" + $0 } ?? "")
            } else if lower.hasPrefix("<aside") {
                replacement = "\n\n> " + (attribute("data-callout-icon", in: token) ?? "💡") + " "
            } else if lower.hasPrefix("<figure") || lower == "</figure>" || lower == "</aside>" || lower.contains("figcaption")
            {
                replacement = "\n\n"
            } else if lower.hasPrefix("<") {
                replacement = ""
            } else {
                continue
            }
            onReplacement?(match.range, replacement)
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
    private static let attributes = try! NSRegularExpression(pattern: #"\s+([^\s"'=<>/]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#)
    private static let entities = try! NSRegularExpression(pattern: #"(?i)&(?:#\d+|#x[0-9a-f]+|[a-z][a-z0-9]*);"#)

    static func escapedHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func decodedEntities(_ value: String) -> String {
        guard value.contains("&") else { return value }
        let decoded = NSMutableString(string: value)
        for entity in entities.matches(in: value, range: NSRange(location: 0, length: decoded.length)).reversed() {
            if let text = try? AttributedString(markdown: decoded.substring(with: entity.range)) {
                decoded.replaceCharacters(in: entity.range, with: String(text.characters))
            }
        }
        return decoded as String
    }

    static func attribute(_ name: String, in token: String) -> String? {
        let raw = token as NSString
        for match in attributes.matches(in: token, range: NSRange(location: 0, length: raw.length))
            where raw.substring(with: match.range(at: 1)).caseInsensitiveCompare(name) == .orderedSame {
            for group in 2..<match.numberOfRanges where match.range(at: group).location != NSNotFound {
                return decodedEntities(raw.substring(with: match.range(at: group)))
            }
        }
        return nil
    }
    static func link(_ raw: String) -> (target: String, wiki: Bool) {
        let components = URLComponents(string: raw)
        if components?.scheme == "memocard-wiki" {
            return (components?.queryItems?.first(where: { $0.name == "target" })?.value ?? raw, true)
        }
        return (raw, false)
    }
}

public struct NoteCardContent: Codable, Equatable {
    public private(set) var text = ""
    public private(set) var images: [String] = []
    public private(set) var imageLed = false
    public init() {}

    private static func mayContainImages(_ body: String, covers: [String]) -> Bool {
        !covers.isEmpty || body.contains("![") || body.localizedCaseInsensitiveContains("<img")
    }

    static func inferredType(body: String, tags: [String], covers: [String]) -> ContentType {
        guard mayContainImages(body, covers: covers) else { return .text }
        return read(body: body, tags: tags, covers: covers).imageLed ? .image : .text
    }

    public static func read(body source: String, tags: [String], covers: [String],
                            previewText: String? = nil, override: ContentType? = nil, photoOrder: [String] = []) -> Self {
        let blocks = ReadingBlock.parse(mayContainImages(source, covers: covers) ? source : String(source.prefix(768)))
        let knownTags = Set(tags)
        let lines = blocks.map { String($0.text.characters) }.filter { line in
            !line.split(whereSeparator: \.isWhitespace).allSatisfy {
                $0.hasPrefix("#") && knownTags.contains($0.dropFirst().lowercased())
            }
        }
        let body = lines.joined(separator: "\n")
        var seen = Set<String>()
        let images = (covers + blocks.flatMap(\.images)).filter { seen.insert($0).inserted }
        let count = body.lazy.filter { !$0.isWhitespace }.prefix(241).count
        var content = Self()
        content.text = previewText ?? String(body.prefix(320))
        // Card previews show each target once, at its first position in the saved order.
        if photoOrder.isEmpty {
            content.images = images
        } else {
            content.images = photoOrder.compactMap { id in
                guard let colon = id.firstIndex(of: ":") else { return nil }
                return seen.remove(String(id[id.index(after: colon)...]))
            }
            content.images += images.filter { seen.contains($0) }
        }
        content.imageLed = override.map { $0 == .image } ?? (!images.isEmpty && count <= min(240, 80 * images.count))
        return content
    }
}
