import MemoCardCore
import SwiftUI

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

typealias IOSCardContent = NoteCardContent

extension NoteCardContent {
    static func read(_ note: IOSNote) -> Self {
        read(body: note.body, tags: note.tags, covers: note.cardPreview?.images ?? [],
             previewText: note.cardPreview?.text, override: note.contentTypeOverride.map { ContentType(rawValue: $0) ?? .text })
    }
}
