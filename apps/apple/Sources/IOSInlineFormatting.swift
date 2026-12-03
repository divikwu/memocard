import Foundation
import Markdown

enum IOSInlineStyle: String, CaseIterable {
    case bold = "粗体", italic = "斜体", strike = "删除线", underline = "下划线", highlight = "高亮"
    case superscript = "上标", subscriptStyle = "下标", code = "行内代码"

    var oppositeBaseline: Self? {
        switch self {
        case .superscript: .subscriptStyle
        case .subscriptStyle: .superscript
        default: nil
        }
    }

    var tag: String {
        switch self {
        case .bold: "strong"
        case .italic: "em"
        case .strike: "s"
        case .underline: "u"
        case .highlight: "mark"
        case .superscript: "sup"
        case .subscriptStyle: "sub"
        case .code: "code"
        }
    }
    func wrapper(html: Bool) -> IOSInlineMarkup.Wrap {
        let marker: String? = switch self {
        case .bold: "**"
        case .italic: "*"
        case .strike: "~~"
        case .code: "`"
        default: nil
        }
        if let marker, !html { return .init(.style(self), marker, marker) }
        return .init(.style(self), "<\(tag)>", "</\(tag)>")
    }
}

/// All ranges are UTF-16 offsets in one editable field. Delimiters and link targets
/// are kept separate from their text so a partial-word operation can split a mark.
struct IOSInlineMarkup {
    enum Trait: Equatable {
        case style(IOSInlineStyle), link(String, wiki: Bool), math
    }
    struct Wrap: Equatable {
        var trait: Trait
        var opening, closing: String
        init(_ trait: Trait, _ opening: String, _ closing: String) {
            self.trait = trait
            self.opening = opening
            self.closing = closing
        }
    }
    struct Span {
        let outer, inner: NSRange
        let wrap: Wrap
    }
    struct Piece {
        let range: NSRange
        let wraps: [Wrap]
    }
    struct Edit {
        let source: String
        let selection: NSRange
    }

    let source: NSString
    let wikiSeparator: String
    let spans: [Span]
    let pieces: [Piece]

    init(_ text: String, literal: Bool = false, pipeTable: Bool = false) {
        wikiSeparator = pipeTable ? "\\|" : "|"
        let ns = text as NSString
        source = ns
        let entire = NSRange(location: 0, length: ns.length)
        guard !literal, text.rangeOfCharacter(from: CharacterSet(charactersIn: "*_`~<[$")) != nil else {
            spans = []
            pieces = [.init(range: entire, wraps: [])]
            return
        }

        var found: [Span] = []
        func add(_ trait: Trait, _ outer: NSRange, _ inner: NSRange) {
            guard inner.location >= outer.location, NSMaxRange(inner) <= NSMaxRange(outer) else { return }
            let open = NSRange(location: outer.location, length: inner.location - outer.location)
            let close = NSRange(location: NSMaxRange(inner), length: NSMaxRange(outer) - NSMaxRange(inner))
            found.append(.init(outer: outer, inner: inner, wrap: Wrap(trait, ns.substring(with: open), ns.substring(with: close))))
        }
        // Keep cmark from stripping indentation from continuation lines in this inline field.
        func parse(_ value: String) -> Document {
            let input = Self.lineStart.stringByReplacingMatches(in: value, range: NSRange(location: 0, length: value.utf16.count), withTemplate: "x ")
            return Document(parsing: input)
        }
        var byteOffsets = [0], lineStarts = [0], utf16 = 0
        var previousCR = false
        for scalar in text.unicodeScalars {
            byteOffsets += Array(repeating: utf16, count: scalar.utf8.count - 1)
            utf16 += scalar.utf16.count
            byteOffsets.append(utf16)
            if scalar == "\n" && previousCR { lineStarts[lineStarts.count - 1] = byteOffsets.count - 1 }
            else if scalar == "\r" || scalar == "\n" { lineStarts.append(byteOffsets.count - 1) }
            previousCR = scalar == "\r"
        }
        func offset(_ position: SourceLocation) -> Int? {
            guard lineStarts.indices.contains(position.line - 1) else { return nil }
            let byte = lineStarts[position.line - 1] + max(0, position.column - 3)
            return byteOffsets.indices.contains(byte) ? byteOffsets[byte] : nil
        }
        var document = parse(text)
        if text.contains("[[") || text.contains("$") {
            // Wiki and math syntax belongs to visible text. Keep literal code, HTML
            // attributes and Markdown link destinations intact when parsing surrounding marks.
            var excluded = IndexSet()
            func excludeSyntax(_ node: any Markup) {
                if let location = node.range, let start = offset(location.lowerBound), let end = offset(location.upperBound), start < end {
                    if node is InlineCode || node is InlineHTML {
                        excluded.insert(integersIn: start..<end)
                    } else if node is Link || node is Markdown.Image {
                        let label = node.childCount > 0 ? node.child(at: node.childCount - 1)?.range : nil
                        let labelEnd = label.flatMap { offset($0.upperBound) } ?? start
                        excluded.insert(integersIn: min(labelEnd, end)..<end)
                        if ns.character(at: start) == 60 { excluded.insert(integersIn: start..<end) }
                    }
                }
                for child in node.children { excludeSyntax(child) }
            }
            excludeSyntax(document)
            let searchable = IndexSet(integersIn: 0..<ns.length).subtracting(excluded)
            let atoms = searchable.rangeView.flatMap { Self.atoms.matches(in: text, range: NSRange($0)) }
            let masked = NSMutableString(string: text)
            for match in atoms.reversed() {
                let token = ns.substring(with: match.range)
                if token.hasPrefix("[[") {
                    let parts = token.dropFirst(2).dropLast(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                    guard let target = parts.first, let label = parts.last else { continue }
                    let destination = parts.count == 2 && target.hasSuffix("\\") ? String(target.dropLast()) : String(target)
                    add(.link(destination, wiki: true), match.range,
                        NSRange(location: NSMaxRange(match.range) - 2 - label.utf16.count, length: label.utf16.count))
                } else {
                    add(.math, match.range, NSRange(location: match.range.location + 1, length: match.range.length - 2))
                }
                masked.replaceCharacters(in: match.range, with: String(repeating: "x", count: token.utf8.count))
            }
            if !found.isEmpty { document = parse(masked as String) }
        }
        var htmlStack: [(String, NSRange, Trait)] = []
        func inspect(_ node: any Markup, within bounds: NSRange) {
            var children = bounds
            if let location = node.range, let start = offset(location.lowerBound), let end = offset(location.upperBound), end > start {
                let range = NSIntersectionRange(bounds, NSRange(location: start, length: end - start))
                guard range.length > 0 else { return }
                var style: IOSInlineStyle?
                var width = 0
                switch node {
                case is Strong: style = .bold; width = 2
                case is Emphasis: style = .italic; width = 1
                case is Strikethrough: style = .strike; width = ns.substring(with: range).prefix { $0 == "~" }.count
                case is InlineCode: style = .code; width = ns.substring(with: range).prefix { $0 == "`" }.count
                case let link as Link:
                    if let target = link.destination, let first = node.child(at: 0)?.range,
                       let last = node.child(at: node.childCount - 1)?.range, let a = offset(first.lowerBound), let b = offset(last.upperBound),
                       a >= start, b >= a, b <= end {
                        children = NSRange(location: a, length: b - a)
                        add(.link(target, wiki: false), range, children)
                    }
                case let html as InlineHTML:
                    let tag = html.rawHTML.lowercased()
                    if tag.hasPrefix("</"), let last = htmlStack.last, tag == "</" + last.0 + ">" {
                        htmlStack.removeLast()
                        add(last.2, NSUnionRange(last.1, range),
                            NSRange(location: NSMaxRange(last.1), length: range.location - NSMaxRange(last.1)))
                    } else if let style = Self.htmlTags[tag] {
                        htmlStack.append((String(tag.dropFirst().dropLast()), range, .style(style)))
                    } else if tag.hasPrefix("<a ") {
                        for (key, wiki) in [("data-wiki-target", true), ("href", false)] {
                            if let target = MarkdownTarget.attribute(key, in: html.rawHTML) {
                                htmlStack.append(("a", range, .link(target, wiki: wiki)))
                                break
                            }
                        }
                    }
                default: break
                }
                if let style, width > 0, range.length >= 2 * width {
                    children = NSRange(location: range.location + width, length: range.length - 2 * width)
                    add(.style(style), range, children)
                }
            }
            for child in node.children { inspect(child, within: children) }
        }
        inspect(document, within: entire)
        let ordered = found.sorted {
            $0.outer.location == $1.outer.location ? $0.outer.length > $1.outer.length : $0.outer.location < $1.outer.location
        }
        // Walk only delimiter boundaries. Adjacent text pieces retain their original spelling.
        var result: [Piece] = [], cursor = 0, active: [Span] = []
        var accepted: [Span] = []
        for span in ordered {
            while let last = active.last, NSMaxRange(last.inner) <= span.outer.location {
                if cursor < NSMaxRange(last.inner) {
                    result.append(.init(range: NSRange(location: cursor, length: NSMaxRange(last.inner) - cursor), wraps: active.map(\.wrap)))
                }
                cursor = NSMaxRange(last.outer)
                active.removeLast()
            }
            guard span.outer.location >= cursor, active.last.map({ $0.wrap.trait != .style(.code) && NSMaxRange(span.outer) <= NSMaxRange($0.inner) }) ?? true else { continue }
            if cursor < span.outer.location {
                result.append(.init(range: NSRange(location: cursor, length: span.outer.location - cursor), wraps: active.map(\.wrap)))
            }
            active.append(span)
            accepted.append(span)
            cursor = span.inner.location
        }
        while let last = active.last {
            if cursor < NSMaxRange(last.inner) {
                result.append(.init(range: NSRange(location: cursor, length: NSMaxRange(last.inner) - cursor), wraps: active.map(\.wrap)))
            }
            active.removeLast()
            cursor = NSMaxRange(last.outer)
        }
        if cursor < ns.length { result.append(.init(range: NSRange(location: cursor, length: ns.length - cursor), wraps: [])) }
        spans = accepted
        pieces = result
    }

    private static let lineStart = try! NSRegularExpression(pattern: #"(?m)^(?=[^\r\n]*\S)"#)
    private static let atoms = try! NSRegularExpression(pattern: #"(?<![\\!])\[\[[^\]\r\n]+\]\]|(?<![\\$])\$(?!\$)[^$\r\n]+\$"#)
    private static let htmlTags: [String: IOSInlineStyle] = {
        var tags = Dictionary(uniqueKeysWithValues: IOSInlineStyle.allCases.map { ("<" + $0.tag + ">", $0) })
        tags["<b>"] = .bold; tags["<i>"] = .italic; tags["<del>"] = .strike
        return tags
    }()

    func state(_ style: IOSInlineStyle, at selected: NSRange) -> Int {
        var yes = false, no = false
        for piece in pieces {
            let hit = selected.length == 0
                ? NSLocationInRange(max(0, selected.location - 1), piece.range) || selected.location == piece.range.location
                : NSIntersectionRange(piece.range, selected).length > 0
            if hit {
                if piece.wraps.contains(where: { $0.trait == .style(style) }) { yes = true } else { no = true }
                if selected.length == 0 { break }
            }
        }
        return yes ? (no ? -1 : 1) : 0
    }

    func link(at selection: NSRange) -> Span? {
        spans.first { span in
            guard case .link = span.wrap.trait else { return false }
            return selection.location >= span.inner.location && NSMaxRange(selection) <= NSMaxRange(span.inner)
        }
    }

    /// HTML blocks on the Web require HTML marks. Replace the delimiters while
    /// mapping the original UTF-16 selection through each change.
    func htmlField(at selection: NSRange) -> Edit {
        var changes: [(NSRange, String)] = []
        for span in spans where !span.wrap.closing.hasPrefix("</") {
            let opening: String, closing: String
            switch span.wrap.trait {
            case let .style(style):
                (opening, closing) = ("<\(style.tag)>", "</\(style.tag)>")
            case let .link(target, wiki):
                let attribute = wiki ? "data-wiki-target" : "href"
                (opening, closing) = ("<a \(attribute)=\"\(MarkdownTarget.escapedHTML(target))\">", "</a>")
            case .math: continue
            }
            changes.append((NSRange(location: span.outer.location, length: span.wrap.opening.utf16.count), opening))
            changes.append((NSRange(location: NSMaxRange(span.inner), length: span.wrap.closing.utf16.count), closing))
        }
        for piece in pieces {
            if piece.wraps.contains(where: { $0.trait == .math }) { continue }
            let raw = source.substring(with: piece.range)
            if let code = piece.wraps.first(where: { $0.trait == .style(.code) }) {
                if code.opening.hasPrefix("`") {
                    var literal = raw.replacingOccurrences(of: #"\r\n?|\n"#, with: " ", options: .regularExpression)
                    if literal.hasPrefix(" "), literal.hasSuffix(" "), !literal.allSatisfy({ $0 == " " }) {
                        literal = String(literal.dropFirst().dropLast())
                    }
                    let escaped = MarkdownTarget.escapedHTML(literal)
                    if escaped != raw { changes.append((piece.range, escaped)) }
                }
            } else {
                for match in Self.htmlEscapes.matches(in: source as String, range: piece.range) {
                    let text = source.substring(with: match.range)
                    changes.append((match.range, text.utf8.contains(10) ? "<br>" : MarkdownTarget.escapedHTML(String(text.dropFirst()))))
                }
            }
        }
        let html = NSMutableString(string: source)
        var start = selection.location, end = NSMaxRange(selection)
        for (range, replacement) in changes.sorted(by: { $0.0.location > $1.0.location }) {
            func mapped(_ point: Int) -> Int {
                if point <= range.location { return point }
                if point >= NSMaxRange(range) { return point + replacement.utf16.count - range.length }
                return range.location + min(point - range.location, replacement.utf16.count)
            }
            start = mapped(start)
            end = mapped(end)
            html.replaceCharacters(in: range, with: replacement)
        }
        return Edit(source: html as String, selection: NSRange(location: start, length: end - start))
    }

    private static let htmlEscapes = try! NSRegularExpression(pattern: #"(?: {2,}|\\)\r?\n|\\[!-/:-@\[-`{-~]"#)

    func toggle(_ style: IOSInlineStyle?, at selection: NSRange, html: Bool = false) -> Edit? {
        guard selection.length > 0 else { return nil }
        let conflicting = style?.oppositeBaseline.map { state($0, at: selection) != 0 } ?? false
        let remove = style.map { state($0, at: selection) == 1 && !conflicting } ?? true
        func change(_ useHTML: Bool) -> Edit? {
            rewriting(selection, htmlStyles: useHTML) { wraps in
                var filtered = wraps.filter { wrap in
                    guard case .style(let old) = wrap.trait else { return true }
                    return style != nil && old != style && (remove || old != style?.oppositeBaseline)
                }
                if let style, !remove {
                    let wrapper = style.wrapper(html: useHTML)
                    if style == .code { filtered.append(wrapper) }
                    else { filtered.insert(wrapper, at: 0) }
                }
                return filtered
            }
        }
        guard let edit = change(html) else { return nil }
        // CommonMark delimiter runs can become literal when split at whitespace or
        // punctuation. Prefer the original spelling and fall back only for that field range.
        if !html {
            let checked = IOSInlineMarkup(edit.source)
            let target = remove ? 0 : 1
            if visibleSource != checked.visibleSource || style.map({ checked.state($0, at: edit.selection) != target }) == true {
                return change(true)
            }
        }
        return edit
    }

    private var visibleSource: String { pieces.map { source.substring(with: $0.range) }.joined() }

    /// Explicit aliases keep a shorthand wiki link pointing to the same note after its label is divided.
    private func wraps(for piece: Piece, cut: NSRange) -> [Wrap] {
        piece.wraps.map { wrap in
            guard wrap.opening == "[[", case let .link(target, true) = wrap.trait,
                  let span = spans.first(where: { $0.wrap == wrap && NSIntersectionRange($0.inner, piece.range).length > 0 }),
                  NSIntersectionRange(cut, span.inner).length < span.inner.length else { return wrap }
            return Wrap(wrap.trait, "[[" + target + wikiSeparator, "]]")
        }
    }

    /// Serialize the selected part of a field with balanced styles on both sides of a block break.
    func fragment(_ range: NSRange) -> String {
        guard range.length > 0 else { return "" }
        if range.length == source.length || !spans.contains(where: {
            NSIntersectionRange($0.outer, range).length > 0 && NSIntersectionRange($0.outer, range).length < $0.outer.length
        }) { return source.substring(with: range) }
        func render(htmlStyles: Bool) -> String {
            var text = "", previous: [Wrap] = []
            for piece in pieces {
                let part = NSIntersectionRange(piece.range, range)
                guard part.length > 0 else { continue }
                let next = wraps(for: piece, cut: range).map { wrap in
                    if htmlStyles, case let .style(style) = wrap.trait { return style.wrapper(html: true) }
                    return wrap
                }
                let common = zip(previous, next).prefix { $0 == $1 }.count
                text += previous.dropFirst(common).reversed().map(\.closing).joined()
                text += next.dropFirst(common).map(\.opening).joined()
                text += source.substring(with: part)
                previous = next
            }
            return text + previous.reversed().map(\.closing).joined()
        }
        let markdown = render(htmlStyles: false)
        let visible = pieces.compactMap { piece -> String? in
            let part = NSIntersectionRange(piece.range, range)
            return part.length > 0 ? source.substring(with: part) : nil
        }.joined()
        return IOSInlineMarkup(markdown).visibleSource == visible ? markdown : render(htmlStyles: true)
    }

    func rewriting(_ selection: NSRange, htmlStyles: Bool = false, transform: ([Wrap]) -> [Wrap]) -> Edit? {
        guard selection.location >= 0, NSMaxRange(selection) <= source.length else { return nil }
        var region = selection
        for span in spans where NSIntersectionRange(span.inner, selection).length > 0 {
            region = NSUnionRange(region, span.outer)
        }
        var result = source.substring(to: region.location), previous: [Wrap] = []
        var first: Int?, last = 0, offset = region.location
        func append(_ text: String) { result += text; offset += text.utf16.count }
        func transition(_ next: [Wrap]) {
            let common = zip(previous, next).prefix { $0 == $1 }.count
            for wrap in previous.dropFirst(common).reversed() { append(wrap.closing) }
            for wrap in next.dropFirst(common) { append(wrap.opening) }
            previous = next
        }
        for piece in pieces {
            let part = NSIntersectionRange(piece.range, region)
            guard part.length > 0 else { continue }
            let start = part.location, end = NSMaxRange(part)
            let lo = max(start, min(end, selection.location)), hi = max(lo, min(end, NSMaxRange(selection)))
            let existing = wraps(for: piece, cut: selection)
            for (a, b, selected) in [(start, lo, false), (lo, hi, true), (hi, end, false)] where b > a {
                var next = selected ? transform(existing) : existing
                if htmlStyles {
                    next = next.map { wrap in
                        if case let .style(style) = wrap.trait { return style.wrapper(html: true) }
                        return wrap
                    }
                }
                transition(next)
                if selected, first == nil { first = offset }
                append(source.substring(with: NSRange(location: a, length: b - a)))
                if selected { last = offset }
            }
        }
        transition([])
        guard let first else { return nil }
        result += source.substring(from: NSMaxRange(region))
        return .init(source: result, selection: NSRange(location: first, length: last - first))
    }
}
