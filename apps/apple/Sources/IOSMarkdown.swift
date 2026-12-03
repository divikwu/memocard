import MemoCardCore
import SwiftUI

/// Foundation supplies the CommonMark and GFM structure. Keep the source Markdown
/// untouched, including constructs that need a native presentation adapter.
private struct ReadingBlock: Identifiable {
    let id: Int
    var kind: PresentationIntent.Kind
    var text = AttributedString()
    var images: [String] = []
    var cells: [[AttributedString]] = []
    var marker: String?
    var quoted = false
    var isImageOnly: Bool {
        kind == .paragraph && !images.isEmpty && marker == nil && !quoted
            && String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var level: Int? {
        if case .header(let level) = kind { return level }
        return nil
    }

    static func parse(_ source: String, preservingLineBreaks: Bool = false) -> [Self] {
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

extension MarkdownTarget {
    static func standaloneImages(in source: String) -> [String]? {
        let blocks = ReadingBlock.parse(source, preservingLineBreaks: true)
        guard !blocks.isEmpty, blocks.allSatisfy(\.isImageOnly) else { return nil }
        return blocks.flatMap(\.images)
    }

    static func readerSource(_ text: String, preservingHTML: Bool = false) -> String {
        let pattern =
            #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[^\n]*(?:\n|$)|\z)|(\x60+)[^\n]*?\2|!?\[\[[^\]\n]+\]\]|<img\b[^>]*>|!\[\]\(|<aside\b[^>]*>|</aside>|<figure\b[^>]*>|</figure>|</?figcaption>|</?(?:mark|u|sub|sup)\b[^>]*>"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        let result = NSMutableString(string: text)
        for match in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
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

/// Use one selectable TextKit layout for body text and inline tags.
private struct ReadingText: UIViewRepresentable {
    let value: AttributedString
    let tags: [EditableInlineTag]
    let colors: [String: String]
    let weight: UIFont.Weight
    let foreground: UIColor
    let size: CGFloat
    let paragraphGap: CGFloat
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }
    func makeUIView(context: Context) -> InlineTagTextView {
        let view = InlineTagTextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: InlineTagTextView, context: Context) {
        context.coordinator.openURL = openURL
        view.textContainer.lineFragmentPadding = tags.isEmpty ? 0 : 4
        let result = NSMutableAttributedString(attributedString: NSAttributedString(value))
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let paragraph = IOSTypography.paragraph(for: font, paragraphGap: paragraphGap)
        let whole = NSRange(location: 0, length: result.length)
        result.addAttributes([.font: font, .foregroundColor: foreground, .paragraphStyle: paragraph,
                              .baselineOffset: (paragraph.minimumLineHeight - font.lineHeight) / 2], range: whole)
        var offset = 0
        for run in value.runs {
            let length = String(value[run.range].characters).utf16.count
            let range = NSRange(location: offset, length: length)
            offset += length
            guard let intent = run.inlinePresentationIntent else { continue }
            let runWeight: UIFont.Weight = intent.contains(.stronglyEmphasized) ? .bold : weight
            var face = intent.contains(.code) ? UIFont.monospacedSystemFont(ofSize: size, weight: runWeight)
                                               : UIFont.systemFont(ofSize: size, weight: runWeight)
            if intent.contains(.emphasized),
               let italic = face.fontDescriptor.withSymbolicTraits(face.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                face = UIFont(descriptor: italic, size: size)
            }
            result.addAttribute(.font, value: face, range: range)
            if intent.contains(.strikethrough) { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
        view.inlineTagLayoutManager.decorate(result, spans: tags, colors: colors)
        if !view.textStorage.isEqual(to: result) { view.textStorage.setAttributedString(result) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InlineTagTextView, context: Context) -> CGSize? {
        let tagPadding = tags.isEmpty ? 0 : 2 * IOSTypography.tagHorizontalPadding
        let idealWidth = ceil(uiView.attributedText.size().width) + 2 * uiView.textContainer.lineFragmentPadding
            + tagPadding
        let width = min(proposal.width ?? idealWidth, idealWidth)
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: measured.height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var openURL: OpenURLAction
        init(openURL: OpenURLAction) { self.openURL = openURL }
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.openURL(url) }
        }
    }
}

struct IOSMarkdown: View {
    let host: NativeHost
    let source, path: String
    var intrinsicImages = false
    var showsImages = true
    @ScaledMetric(relativeTo: .body) private var size = IOSTypography.fontSize
    @State private var parsedBlocks: [ReadingBlock] = []
    @State private var folded: Set<Int> = []
    @State private var fullImage: ReadingImage?
    private struct ReadingImage: Identifiable { let id: String }
    private var paragraphGap: CGFloat {
        IOSTypography.paragraphGap(forFontSize: size, flow: Double(host.appearance["flow"]) ?? 16)
    }
    private func visible(_ blocks: [ReadingBlock]) -> [ReadingBlock] {
        var hiddenBelow: Int?
        var visible: [ReadingBlock] = []
        for block in blocks {
            if let limit = hiddenBelow, let level = block.level, level <= limit { hiddenBelow = nil }
            guard hiddenBelow == nil else { continue }
            if folded.contains(block.id) { hiddenBelow = block.level }
            if block.isImageOnly, visible.last?.isImageOnly == true {
                visible[visible.count - 1].images += block.images
            } else {
                visible.append(block)
            }
        }
        return visible
    }
    var body: some View {
        // An editor image block needs its layout before the surrounding image rows are drawn.
        let blocks = intrinsicImages ? ReadingBlock.parse(source, preservingLineBreaks: true) : parsedBlocks
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: paragraphGap) {
                let headings = blocks.filter { $0.level != nil }
                if !headings.isEmpty {
                    Menu("大纲") {
                        ForEach(headings) { block in
                            Button(String(block.text.characters)) {
                                folded.removeAll()
                                Task { @MainActor in proxy.scrollTo(block.id, anchor: .top) }
                            }
                        }
                    }
                }
                ForEach(visible(blocks)) { block in
                    blockView(block).id(block.id)
                }
            }
        }
        .task(id: source) {
            guard !intrinsicImages else { return }
            let markdown = source
            let parsed = await Task.detached(priority: .userInitiated) {
                ReadingBlock.parse(markdown, preservingLineBreaks: true)
            }.value
            if !Task.isCancelled {
                parsedBlocks = parsed
                folded = []
            }
        }
        .environment(
            \.openURL,
            OpenURLAction { url in
                if ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") { return .systemAction }
                guard let vault = host.vault else { return .discarded }
                let link = MarkdownTarget.link(url.relativeString)
                host.run {
                    let result = try await vault.object(
                        "resolveLink", ["target": link.target, "sourcePath": path, "wiki": link.wiki])
                    if let id = result["id"] as? String {
                        try await host.edit(id)
                    } else if result["kind"] as? String == "image" {
                        fullImage = ReadingImage(id: url.relativeString)
                    }
                }
                return .handled
            }
        )
        .fullScreenCover(item: $fullImage) { image in
            IOSFullScreenImagePreview {
                let link = MarkdownTarget.link(image.id)
                IOSResolvedImage(host: host, target: link.target, source: path, wiki: link.wiki, onBlackBackground: true)
            }
        }
    }
    @ViewBuilder private func readingText(
        _ value: AttributedString, weight: UIFont.Weight = .regular, paragraphGap: CGFloat? = nil
    ) -> some View {
        let plain = String(value.characters)
        let tags = editableInlineTags(in: plain).filter { $0.name != nil }
        let visibleTags = tags.filter { tag in
            guard let range = Range(tag.range, in: plain),
                  let start = AttributedString.Index(range.lowerBound, within: value),
                  let end = AttributedString.Index(range.upperBound, within: value) else { return false }
            return value[start..<end].runs.allSatisfy { $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true }
        }
        if visibleTags.isEmpty && paragraphGap == nil {
            Text(value).foregroundStyle(host.appearance.primaryText)
                .fontWeight(weight == .bold ? .bold : weight == .semibold ? .semibold : .regular)
        } else {
            ReadingText(value: value, tags: visibleTags, colors: host.tagColors,
                        weight: weight, foreground: host.appearance.foreground.text,
                        size: size, paragraphGap: paragraphGap ?? 0)
        }
    }

    @ViewBuilder private func blockView(_ block: ReadingBlock) -> some View {
        switch block.kind {
        case .header:
            Button {
                if folded.contains(block.id) { folded.remove(block.id) } else { folded.insert(block.id) }
            } label: {
                HStack {
                    readingText(block.text, weight: .bold).allowsHitTesting(false)
                    Image(systemName: folded.contains(block.id) ? "chevron.right" : "chevron.down").font(.caption)
                        .foregroundStyle(host.appearance.secondaryIcon)
                }
            }.buttonStyle(.plain).accessibilityAddTraits(.isHeader)
        case .codeBlock(let language):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(language ?? "代码").foregroundStyle(host.appearance.secondaryText)
                    Spacer()
                    Button("复制") { UIPasteboard.general.string = String(block.text.characters) }
                }
                ScrollView(.horizontal) { Text(String(block.text.characters)).fontDesign(.monospaced).foregroundStyle(host.appearance.primaryText) }
            }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: host.appearance.corners.compact))
        case .thematicBreak: IOSDivider()
        case .table:
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(block.cells.indices, id: \.self) { i in
                        GridRow {
                            ForEach(block.cells[i].indices, id: \.self) { j in
                                readingText(block.cells[i][j], weight: i == 0 ? .semibold : .regular)
                            }
                        }
                        if i == 0 { IOSDivider().gridCellUnsizedAxes(.horizontal) }
                    }
                }.padding(12)
            }.background(.quaternary, in: RoundedRectangle(cornerRadius: host.appearance.corners.compact))
        default:
            HStack(alignment: .top, spacing: 8) {
                if block.quoted { Rectangle().fill(Color.iosDivider).frame(width: 3) }
                if let marker = block.marker { Text(marker).foregroundStyle(host.appearance.secondaryText) }
                VStack(alignment: .leading, spacing: 6) {
                    if !block.text.characters.isEmpty { readingText(block.text, paragraphGap: paragraphGap) }
                    if showsImages && !block.images.isEmpty {
                        IOSNoteImages(host: host, path: path, images: block.images)
                    }
                }
            }
        }
    }
}

struct IOSCardContent: Codable, Equatable {
    var text = ""
    var images: [String] = []
    var imageLed = false
    static func read(_ note: IOSNote) -> Self {
        let covers = note.cardPreview?.images ?? []
        let media =
            note.body.contains("![") || note.body.localizedCaseInsensitiveContains("<img")
            || !covers.isEmpty
        let blocks = ReadingBlock.parse(media ? note.body : String(note.body.prefix(768)))
        let knownTags = Set(note.tags)
        let lines = blocks.map { String($0.text.characters) }.filter { line in
            !line.split(whereSeparator: \.isWhitespace).allSatisfy {
                $0.hasPrefix("#") && knownTags.contains($0.dropFirst().lowercased())
            }
        }
        let body = lines.joined(separator: "\n")
        var seen = Set<String>()
        let images = (covers + blocks.flatMap(\.images)).filter { seen.insert($0).inserted }
        let count = body.filter { !$0.isWhitespace }.prefix(241).count
        let imageLed = note.contentTypeOverride.map { $0 == "image" } ?? (!images.isEmpty && count <= min(240, 80 * images.count))
        return Self(text: note.cardPreview?.text ?? String(body.prefix(320)), images: images, imageLed: imageLed)
    }
}
