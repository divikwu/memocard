import SwiftMath
import SwiftUI

struct IOSBlockEditor<Header: View>: View {
    let host: NativeHost
    let session: IOSEditSession
    let document: IOSNoteBlocks
    let fonts: [String: String]
    @Binding var selection: NSRange
    @ViewBuilder let header: (Bool) -> Header
    @State private var reorder = BlockReorder()
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let rows = document.displayRows
        let leadingImage = session.imageLed && rows.first?.pictures.isEmpty == false ? rows.first : nil
        LazyVStack(alignment: .leading, spacing: 0) {
            if let leadingImage {
                blockRow(leadingImage, initialAspectRatio: session.preparedAspectRatio(for: leadingImage.pictures.flatMap(\.images)))
                    .id(leadingImage.id)
            }
            header(leadingImage != nil)
            ForEach(rows.dropFirst(leadingImage == nil ? 0 : 1)) { row in
                blockRow(row).id(row.id)
            }
            Color.clear.frame(height: 48).contentShape(Rectangle())
                .onTapGesture {
                    document.appendParagraph()
                    session.body = document.serialize()
                }.accessibilityHidden(true)
        }
        .onAppear { document.load(session.body) }
        .onDisappear { reorder.cancel() }
        .onChange(of: session.body) { _, body in document.load(body) }
    }

    @ViewBuilder private func blockRow(_ row: IOSBlockDisplayRow, initialAspectRatio: CGFloat? = nil) -> some View {
        if row.pictures.isEmpty {
            IOSBlockRow(host: host, session: session, document: document, block: row.block, fonts: fonts, selection: $selection)
                .padding(.top, spacing(before: row.block))
                .background {
                    BlockDragArea(reorder: reorder, id: row.id, canLift: document.focused != row.id) { id, after in
                        move(id, beside: row.id, after: after)
                    }
                }
        } else {
            IOSBlockImageRow(host: host, path: session.path ?? "", row: row, spacing: spacing(before: row.block),
                             reorder: reorder, move: move, initialAspectRatio: initialAspectRatio)
        }
    }

    private func move(_ id: UUID, beside target: UUID, after: Bool) {
        host.keyWindow?.endEditing(true)
        if document.move(id, beside: target, after: after), let index = document.index(id) {
            session.body = document.serialize()
            selection = NSRange(location: document.offset(of: index), length: 0)
        }
    }

    private func spacing(before block: IOSNoteBlock) -> CGFloat {
        guard let index = document.index(block.id), index > 0 else { return 0 }
        let previous = document.blocks[index - 1]
        if block.depth != nil, previous.depth != nil { return 6 * scale }
        let flow = Double(host.appearance["flow"]) ?? 16
        let gap = flow == 16 ? 4 : IOSTypography.paragraphGap(forFontSize: 16, flow: flow)
        let headingSpace: [CGFloat] = [24, 20, 16, 6, 2, 2]
        if let level = block.level { return (gap + headingSpace[level - 1] + 6) * scale }
        let compact = block.kind == .paragraph || block.depth != nil
        return (gap + (compact ? 8 : 12)) * scale
    }
}

/// A single recognizer on the document scroll view tracks finger position for
/// both the insertion line and the drop. An active text field keeps UIKit selection.
@MainActor private final class BlockReorder: NSObject, UIGestureRecognizerDelegate {
    private lazy var press: UILongPressGestureRecognizer = {
        let press = UILongPressGestureRecognizer(target: self, action: #selector(drag))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 9
        press.delegate = self
        return press
    }()
    private weak var scroll: UIScrollView?
    private let rows = NSHashTable<Row>.weakObjects()
    private var source: UUID?
    private var preview: UIView?
    private let line = UIView()
    private var offset = CGPoint.zero
    private var startY: CGFloat = 0
    private var timer: CADisplayLink?

    class Row: UIView {
        weak var owner: BlockReorder?
        var id: UUID?
        var canLift = false
        var drop: ((UUID, Bool) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { owner?.attach(self) }
        }
    }
    func attach(_ row: Row) {
        rows.add(row)
        var parent = row.superview
        while let view = parent {
            if let container = view as? UIScrollView {
                if scroll !== container {
                    scroll = container
                    container.addGestureRecognizer(press)
                    container.panGestureRecognizer.require(toFail: press)
                }
                break
            }
            parent = view.superview
        }
    }
    private func row(at point: CGPoint) -> Row? {
        rows.allObjects.first { $0.window != nil && $0.convert($0.bounds, to: scroll).contains(point) }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        row(at: touch.location(in: scroll))?.canLift == true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        other !== scroll?.panGestureRecognizer && !(other is UITapGestureRecognizer)
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        other is UITapGestureRecognizer
    }
    @objc private func drag() {
        guard let scroll, let window = scroll.window else {
            cancel()
            return
        }
        let point = press.location(in: scroll)
        switch press.state {
        case .began:
            guard let row = row(at: point), let id = row.id else { return }
            source = id
            startY = press.location(in: window).y
            let frame = row.convert(row.bounds, to: scroll).intersection(scroll.bounds)
            if let preview = scroll.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) {
                preview.frame = scroll.convert(frame, to: window)
                let touch = press.location(in: window)
                offset = CGPoint(x: touch.x - preview.frame.minX, y: touch.y - preview.frame.minY)
                preview.isUserInteractionEnabled = false
                preview.alpha = 0.88
                preview.layer.shadowOpacity = 0.2
                preview.layer.shadowRadius = 5
                window.addSubview(preview)
                self.preview = preview
            }
            line.backgroundColor = scroll.tintColor
            line.isUserInteractionEnabled = false
            line.isHidden = true
            window.addSubview(line)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            timer = link
        case .changed: updatePosition()
        case .ended:
            if let source, let row = row(at: point), row.id != source {
                row.drop?(source, point.y >= row.convert(row.bounds, to: scroll).midY)
            }
            cancel()
        case .cancelled, .failed: cancel()
        default: break
        }
    }
    @objc private func tick() {
        guard let scroll else {
            cancel()
            return
        }
        let point = press.location(in: scroll)
        let visible = scroll.bounds.inset(by: scroll.adjustedContentInset)
        let edge: CGFloat = 42
        let delta = max(0, point.y - visible.maxY + edge) - max(0, visible.minY + edge - point.y)
        let travel = press.location(in: scroll.window).y - startY
        if (delta > 0 && travel > 8) || (delta < 0 && travel < -8) {
            let top = -scroll.adjustedContentInset.top
            let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            let shift = min(10, max(-10, delta / 4))
            scroll.contentOffset.y = min(bottom, max(top, scroll.contentOffset.y + shift))
        }
        updatePosition()
    }
    private func updatePosition() {
        guard let scroll, let window = scroll.window else { return }
        let touch = press.location(in: window)
        preview?.frame.origin = CGPoint(x: touch.x - offset.x, y: touch.y - offset.y)
        let point = press.location(in: scroll)
        guard let row = row(at: point), row.id != source else {
            line.isHidden = true
            return
        }
        let frame = row.convert(row.bounds, to: window)
        let y = touch.y >= frame.midY ? frame.maxY : frame.minY
        line.frame = CGRect(x: frame.minX, y: y - 1, width: frame.width, height: 2)
        line.isHidden = false
    }
    func cancel() {
        timer?.invalidate()
        timer = nil
        preview?.removeFromSuperview()
        preview = nil
        line.removeFromSuperview()
        source = nil
    }
}

private struct BlockDragArea: UIViewRepresentable {
    let reorder: BlockReorder
    let id: UUID
    let canLift: Bool
    let drop: (UUID, Bool) -> Void
    func makeUIView(context: Context) -> BlockReorder.Row {
        let row = BlockReorder.Row()
        row.isUserInteractionEnabled = false
        row.owner = reorder
        return row
    }
    func updateUIView(_ row: BlockReorder.Row, context: Context) {
        row.id = id
        row.canLift = canLift
        row.drop = drop
        if row.window != nil { reorder.attach(row) }
    }
}

private struct IOSBlockRow: View {
    let host: NativeHost
    let session: IOSEditSession
    let document: IOSNoteBlocks
    let block: IOSNoteBlock
    let fonts: [String: String]
    @Binding var selection: NSRange
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.openURL) private var openURL
    private var active: Bool { document.focused == block.id }
    private var inline: Bool { block.level != nil || block.depth != nil || block.kind == .paragraph }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if block.depth != nil {
                let prefix = block.prefix.trimmingCharacters(in: .whitespaces)
                if prefix.lowercased().hasSuffix("[x]") || prefix.hasSuffix("[ ]") {
                    let checked = prefix.lowercased().hasSuffix("[x]")
                    Button {
                        let replacement = block.prefix.replacingOccurrences(
                            of: checked ? "[x]" : "[ ]", with: checked ? "[ ]" : "[x]", options: .caseInsensitive)
                        document.update(block.id, to: replacement + block.payload)
                        session.body = document.serialize()
                    } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .frame(width: 20, height: 24 * scale)
                    }.accessibilityLabel(checked ? "标记为未完成" : "标记为已完成")
                } else {
                    Text(document.listMarker(for: block))
                        .frame(minWidth: 16, alignment: .trailing).frame(height: 24 * scale)
                }
            }
            switch block.kind {
            case .paragraph, .heading, .item:
                input(block.textRange)
            case .image:
                IOSMarkdown(host: host, source: block.source, path: session.path ?? "", intrinsicImages: true)
            case .divider:
                IOSDivider().padding(.vertical, 10)
            case .formula:
                let range = block.captures(#"^\s*\$\$\s*(.*?)\s*\$\$\s*$"#).first ?? block.textRange
                VStack(alignment: .center) {
                    BlockFormula(
                        source: (block.source as NSString).substring(with: range),
                        size: 18 * scale, color: host.appearance.foreground.text
                    )
                    .fixedSize().frame(maxWidth: .infinity)
                    .onTapGesture { activate(part: 0, start: range.location) }
                    if active { input(range, literal: true) }
                }
            case .code:
                let range =
                    block.captures(#"^ {0,3}(`{3,}|~{3,})[^\n]*\n(.*?)(?:\r?\n {0,3}\1[ \t]*$|$)"#, group: 2).first
                    ?? block.textRange
                let caption = block.source.prefix { !$0.isNewline }.drop { $0 == "`" || $0 == "~" }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(caption.isEmpty ? "代码" : String(caption))
                        Spacer()
                        Button("复制") { UIPasteboard.general.string = (block.source as NSString).substring(with: range) }
                    }.font(.caption).foregroundStyle(host.appearance.secondaryText)
                    input(range, literal: true, compact: true)
                }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            case .table:
                let rows = block.rows
                ScrollView(.horizontal) {
                    Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                        ForEach(rows.indices, id: \.self) { r in
                            GridRow {
                                ForEach(rows[r].indices, id: \.self) { c in
                                    let cell = rows[r][c]
                                    input(cell.range, part: r * 1024 + c, bold: cell.header)
                                        .padding(.vertical, 8).padding(.horizontal, 12)
                                        .frame(width: CGFloat(cell.columns) * 122 * scale, alignment: .leading)
                                        .background(cell.header ? Color.secondary.opacity(0.10) : .clear)
                                        .gridCellColumns(cell.columns)
                                }
                            }
                            if r != rows.count - 1 { IOSDivider().gridCellUnsizedAxes(.horizontal) }
                        }
                    }
                }.overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.iosDivider) }
            case .quote, .callout:
                let quote = block.kind == .quote
                let ranges =
                    quote
                    ? block.captures(#"(?m)^\s{0,3}>[ \t]?([^\r\n]*)"#)
                    : block.captures(#"<(?:p|li)\b[^>]*>(.*?)</(?:p|li)>"#)
                let fields =
                    ranges.isEmpty ? [block.captures(#"<aside\b[^>]*>(.*?)</aside>"#).first ?? block.textRange] : ranges
                HStack(alignment: .top, spacing: 8) {
                    if quote {
                        Rectangle().fill(Color.iosDivider).frame(width: 3)
                    } else if let icon = MarkdownTarget.attribute("data-callout-icon", in: block.source) {
                        Text(icon)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(fields.indices, id: \.self) { i in
                            if fields[i].length > 0 || fields.count == 1 { input(fields[i], part: i, compact: true) }
                        }
                    }
                }.padding(12).background(
                    quote ? Color.clear : Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            case .preserved:
                if active {
                    input(block.textRange, literal: true)
                } else {
                    BlockHTML(source: block.source, host: host, font: IOSTypography.noteFont(fonts["bodyFont"] ?? host.appearance["bodyFont"], size: 16 * scale))
                        .onTapGesture { activate(part: 0, start: 0) }
                }
            }
        }
        .padding(.leading, CGFloat(block.depth ?? 0) * 24 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func activate(_ point: CGPoint? = nil, part: Int, start: Int) {
        document.nextFormat = nil
        document.touch = point
        document.focusedPart = part
        document.caret = NSRange(location: start, length: 0)
        document.focused = block.id
        record(document.caret)
    }
    private func record(_ range: NSRange) {
        guard let i = document.index(block.id) else { return }
        selection = NSRange(location: document.offset(of: i) + range.location, length: range.length)
    }
    private func input(_ range: NSRange, part: Int = 0, literal: Bool = false, compact: Bool = false, bold: Bool = false)
        -> some View
    {
        let heading = block.level ?? 0
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let sizes: [CGFloat] = [16, phone ? 26 : 32, phone ? 23 : 26, phone ? 20 : 22, 18, 16, 16]
        let heights: [CGFloat] = [24, phone ? 34 : 40, phone ? 30 : 34, phone ? 26 : 28, 24, 24, 24]
        let size = (compact ? 14 : sizes[heading]) * scale
        let height = (compact ? 20 : heights[heading]) * scale
        let key = heading == 0 ? "bodyFont" : "headingFont"
        let name = fonts[key] ?? host.appearance[key]
        let font = IOSTypography.noteFont(literal ? "mono" : name, size: size, bold: heading != 0 || bold)
        let source = block.source as NSString
        let field = IOSBlockText(
            value: source.substring(with: range), font: font,
            height: height, color: host.appearance.foreground.text, tags: host.tagColors,
            literal: literal, editing: active && document.focusedPart == part,
            caret: max(0, document.caret.location - range.location),
            tap: document.touch,
            change: { text, position in
                document.nextFormat = nil
                document.update(block.id, to: source.replacingCharacters(in: range, with: text))
                session.body = document.serialize()
                document.caret = NSRange(location: range.location + position, length: 0)
                record(document.caret)
            },
            encode: { replacement in
                if block.kind == .table && !block.source.hasPrefix("<") {
                    return replacement.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
                }
                if block.kind == .callout || block.kind == .table {
                    return replacement.replacingOccurrences(of: "&", with: "&amp;")
                        .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                        .replacingOccurrences(of: "\n", with: "<br>")
                }
                if block.kind == .quote { return replacement.replacingOccurrences(of: "\n", with: "\n> ") }
                return replacement
            },
            format: { location in
                guard let next = document.nextFormat, next.block == block.id,
                    next.location == range.location + location
                else { return nil }
                return next
            },
            select: { selected in
                let adjusted = NSRange(location: range.location + selected.location, length: selected.length)
                if document.caret != adjusted {
                    document.caret = adjusted
                    record(adjusted)
                }
            },
            enter: inline
                ? { selected in
                    let adjusted = NSRange(location: range.location + selected.location, length: selected.length)
                    document.split(block.id, at: adjusted)
                    session.body = document.serialize()
                } : nil,
            merge: {
                guard inline, document.mergePrevious(block.id) else { return false }
                session.body = document.serialize()
                return true
            },
            begin: { point, link in
                if let link {
                    if ["http", "https", "mailto"].contains(link.scheme?.lowercased() ?? "") {
                        openURL(link)
                        return
                    }
                    let target = MarkdownTarget.link(link.relativeString)
                    host.run {
                        let result = try await session.vault.object(
                            "resolveLink", ["target": target.target, "sourcePath": session.path ?? "", "wiki": target.wiki])
                        if let id = result["id"] as? String { try await host.edit(id) }
                    }
                } else {
                    activate(point, part: part, start: range.location)
                }
            },
            finish: {
                let id = block.id
                DispatchQueue.main.async {
                    if document.focused == id, document.focusedPart == part {
                        document.focused = nil
                        document.load(session.body, reparse: true)
                    }
                }
            })
        return
            field
            .frame(minHeight: block.source.isEmpty ? 44 : height, alignment: .topLeading)
    }
}

private struct BlockFormula: UIViewRepresentable {
    let source: String
    let size: CGFloat
    let color: UIColor
    func makeUIView(context: Context) -> MTMathUILabel { MTMathUILabel() }
    func updateUIView(_ view: MTMathUILabel, context: Context) {
        view.fontSize = size
        view.textColor = color
        if view.latex != source { view.latex = source }
    }
}

private struct BlockHTML: View {
    let source: String
    let host: NativeHost
    let font: UIFont
    private func text(_ html: String) -> AttributedString {
        var value = html
        for (tag, token) in [("strong", "**"), ("b", "**"), ("em", "*"), ("code", "`")] {
            value = value.replacingOccurrences(
                of: "</?" + tag + ">", with: token, options: [.regularExpression, .caseInsensitive])
        }
        value = value.replacingOccurrences(of: "<li[^>]*>", with: "• ", options: .regularExpression)
            .replacingOccurrences(of: "</(?:p|li)>|<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(value)
    }
    var body: some View {
        Text(text(source)).font(Font(font))
            .foregroundStyle(host.appearance.primaryText).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct IOSBlockDisplayRow: Identifiable {
    let block: IOSNoteBlock
    var pictures: [IOSBlockPictures]
    var id: UUID { block.id }
}

extension IOSNoteBlocks {
    fileprivate var displayRows: [IOSBlockDisplayRow] {
        var rows: [IOSBlockDisplayRow] = []
        for block in blocks {
            let pictures = block.kind == .image ? IOSBlockPictures(block) : nil
            if let pictures, pictures.caption == nil, let previous = rows.last?.pictures.last, previous.caption == nil {
                rows[rows.count - 1].pictures.append(pictures)
            } else {
                rows.append(IOSBlockDisplayRow(block: block, pictures: pictures.map { [$0] } ?? []))
            }
        }
        return rows
    }

    var leadingImageTargets: [String] {
        guard blocks.first?.kind == .image else { return [] }
        return displayRows.first?.pictures.flatMap(\.images) ?? []
    }
}

private struct IOSBlockPictures {
    let blockID: UUID
    let images: [String]
    let caption: String?

    init?(_ block: IOSNoteBlock) {
        blockID = block.id
        let tags = block.captures(#"(<img\b[^>]*>)"#).map { (block.source as NSString).substring(with: $0) }
        if let first = tags.first {
            images = tags.compactMap { MarkdownTarget.attribute("src", in: $0) }
            guard !images.isEmpty else { return nil }
            caption = block.captures(#"(?is)<figcaption[^>]*>(.*?)</figcaption>"#).first.map {
                (block.source as NSString).substring(with: $0)
            } ?? MarkdownTarget.attribute("data-image-caption", in: first)
        } else {
            guard let targets = MarkdownTarget.standaloneImages(in: block.source) else { return nil }
            images = targets
            caption = nil
        }
    }
}

private struct IOSBlockImageRow: View {
    let host: NativeHost
    let path: String
    let row: IOSBlockDisplayRow
    let spacing: CGFloat
    let reorder: BlockReorder
    let move: (UUID, UUID, Bool) -> Void
    let initialAspectRatio: CGFloat?
    @State private var page = 0

    var body: some View {
        let pageBlocks = row.pictures.flatMap { pictures in pictures.images.map { _ in pictures.blockID } }
        let active = pageBlocks.indices.contains(page) ? pageBlocks[page] : row.id
        VStack(spacing: 8) {
            IOSNoteImages(host: host, path: path, images: row.pictures.flatMap(\.images),
                          initialAspectRatio: initialAspectRatio,
                          onPageChange: { page = $0 })
            if let caption = row.pictures.first?.caption {
                Text(caption).font(.subheadline).foregroundStyle(host.appearance.secondaryText)
            }
        }
        .padding(.top, spacing)
        .background {
            BlockDragArea(reorder: reorder, id: active, canLift: true) { id, after in
                move(id, after ? (row.pictures.last?.blockID ?? row.id) : row.id, after)
            }
        }
    }
}
