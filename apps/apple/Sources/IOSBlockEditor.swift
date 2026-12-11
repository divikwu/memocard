import MemoCardCore
import PhotosUI
import SwiftMath
import SwiftUI

struct IOSBlockEditor<Header: View>: View {
    let host: NativeHost
    let session: IOSEditSession
    let document: IOSNoteBlocks
    let tableScrollInset: CGFloat
    let editingContent: Bool
    @Binding var selection: NSRange
    @ViewBuilder let header: (Bool) -> Header
    @State private var reorder = BlockReorder()
    @State private var inlinePreviewRows: [IOSBlockDisplayRow]?
    @ScaledMetric(relativeTo: .body) private var bodyFontSize = IOSTypography.fontSize
    private var scale: CGFloat { bodyFontSize / IOSTypography.fontSize }

    var body: some View {
        let layout = document.imageLayout(imageNote: session.imageLed, covers: session.coverImages, paths: session.imagePaths, order: session.photoOrder)
        let targets = layout.gallery.map(\.target)
        let photo = session.openingPhoto(in: targets)
        let showsGallery = !targets.isEmpty && (!session.preparingOpeningImages || photo?.thumbnail != nil ||
            targets.contains { session.vault.cachedCardImage(path: session.path ?? "", target: $0) != nil })
        LazyVStack(alignment: .leading, spacing: 0) {
            if showsGallery {
                IOSBlockImageRow(host: host, path: session.path ?? "", photos: layout.gallery, spacing: 0,
                                 reorder: reorder, move: move, reorderPhotos: session.reorderPhotos, deletePhoto: session.deletePhoto, initialAspectRatio: session.preparedAspectRatio(for: targets),
                                 openingPhoto: photo, awaitingAspectRatio: session.preparingOpeningImages)
            }
            header(showsGallery)
            ForEach(inlinePreviewRows ?? layout.rows) { row in
                let prefix = !editingContent && !targets.isEmpty && row.id == document.blocks.first?.id
                    ? repeatedTitleLength(in: row.block) : 0
                if prefix == 0 || prefix < row.block.source.utf16.count {
                    blockRow(row, skipping: prefix) { open in
                        // Keep the presenting row mounted when its own image is removed.
                        inlinePreviewRows = open ? layout.rows : nil
                    }.id(row.id)
                }
            }
            Color.clear.frame(height: 48).contentShape(Rectangle())
                .onTapGesture {
                    session.editBody("添加段落") { document.appendParagraph() }
                }.accessibilityHidden(true)
        }
        .onAppear { document.load(session.body) }
        .onDisappear { reorder.cancel() }
        .onChange(of: session.body) { _, body in document.load(body) }
        .task(id: [session.path ?? ""] + targets) {
            if !session.preparingOpeningImages { await session.resolveImagePaths(for: targets) }
        }
    }

    private func repeatedTitleLength(in block: IOSNoteBlock) -> Int {
        guard block.kind == .paragraph, !session.title.isEmpty else { return 0 }
        let line = block.source.prefix { !$0.isNewline }
        guard line == session.title else { return 0 }
        return (block.source as NSString).lineRange(for: NSRange(location: 0, length: 0)).length
    }

    @ViewBuilder private func blockRow(_ row: IOSBlockDisplayRow, skipping prefix: Int, previewChanged: @escaping (Bool) -> Void) -> some View {
        if row.pictures.isEmpty {
            let gap = spacing(before: row.block)
            VStack(alignment: .leading, spacing: 0) {
                if gap > 0 {
                    Color.clear.frame(height: gap).contentShape(Rectangle())
                        .onTapGesture { focusGap(before: row.id) }
                        .accessibilityHidden(true)
                }
                IOSBlockRow(host: host, session: session, document: document, block: row.block,
                            tableScrollInset: tableScrollInset, hiddenTitleLength: prefix, selection: $selection)
            }
            .background {
                BlockDragArea(reorder: reorder, id: row.id, canLift: document.focused != row.id) { id, after in
                    move(id, beside: row.id, after: after)
                }
            }
        } else {
            ForEach(row.pictures, id: \.orderID) { photo in
                IOSBlockImageRow(host: host, path: session.path ?? "", photos: row.pictures,
                                 spacing: photo.orderID == row.pictures.first?.orderID ? spacing(before: row.block) : IOSTypography.paragraphGap * scale,
                                 reorder: reorder, move: move, reorderPhotos: session.reorderPhotos, deletePhoto: session.deletePhoto,
                                 inlinePhoto: photo, previewChanged: previewChanged, openingPhoto: session.openingPhoto(in: [photo.target]))
            }
        }
    }

    private func focusGap(before id: UUID) {
        guard let next = document.index(id), next > 0 else { return }
        let previous = document.blocks[next - 1]
        let useEmptyParagraph = previous.kind == .paragraph && previous.textRange.length == 0
        let target = useEmptyParagraph ? next - 1 : next
        let block = document.blocks[target]
        guard let field = block.formatField(0) else { return }
        document.focus(block.id, part: 0, at: NSRange(location: field.location, length: 0))
        selection = NSRange(location: document.offset(of: target) + field.location, length: 0)
    }

    private func move(_ id: UUID, beside target: UUID, after: Bool) {
        host.keyWindow?.endEditing(true)
        session.editBody("移动段落") {
            if document.move(id, beside: target, after: after), let index = document.index(id) {
                selection = NSRange(location: document.offset(of: index), length: 0)
            }
        }
    }

    private func spacing(before block: IOSNoteBlock) -> CGFloat {
        guard let index = document.index(block.id), index > 0 else { return 0 }
        let previous = document.blocks[index - 1]
        if let depth = block.depth, let parent = previous.depth {
            if depth > parent { return (previous.checked == nil ? 8 : 4) * scale }
            if depth == parent, (block.ordinal == nil) != (previous.ordinal == nil) || (block.checked == nil) != (previous.checked == nil) {
                return 12 * scale
            }
            return CGFloat(6 + 4 * (parent - depth)) * scale
        }
        let gap = IOSTypography.paragraphGap
        let headingSpace: [CGFloat] = [34, 30, 26, 16, 12, 12]
        if let level = block.level { return headingSpace[level - 1] * scale }
        let panel = block.kind == .quote || block.kind == .code
        let previousPanel = previous.kind == .quote || previous.kind == .code
        if panel || (previousPanel && (block.kind == .paragraph || block.depth != nil)) {
            let previousInset: CGFloat = previousPanel ? 2 : 0
            return (gap + previousInset + (panel ? 2 : 0)) * scale
        }
        let compact = block.kind == .paragraph || block.depth != nil
        return (gap + (compact ? 0 : 4)) * scale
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
    private var startPoint = CGPoint.zero
    private var moved = false
    private weak var liftedRow: Row?
    private var timer: CADisplayLink?

    class Row: UIView {
        weak var owner: BlockReorder?
        var id: UUID?
        var canLift = false
        var stationaryRelease: (() -> Void)?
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
        var view = touch.view
        while let ancestor = view, ancestor !== scroll {
            if ancestor is PHLivePhotoView || ancestor.accessibilityIdentifier == "live-photo-player" { return false }
            view = ancestor.superview
        }
        guard let row = row(at: touch.location(in: scroll)) else { return false }
        return row.canLift || row.stationaryRelease != nil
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
            guard let row = row(at: point) else { return }
            source = row.id
            liftedRow = row
            startPoint = press.location(in: window)
            moved = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            guard row.canLift else { return }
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
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            timer = link
        case .changed: updatePosition()
        case .ended:
            updatePosition()
            if !moved, let action = liftedRow?.stationaryRelease {
                cancel()
                action()
                return
            }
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
        let travel = press.location(in: scroll.window).y - startPoint.y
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
        if hypot(touch.x - startPoint.x, touch.y - startPoint.y) > 9 { moved = true }
        guard source != nil else { return }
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
        liftedRow = nil
    }
}

private struct BlockDragArea: UIViewRepresentable {
    let reorder: BlockReorder
    let id: UUID?
    let canLift: Bool
    var stationaryRelease: (() -> Void)? = nil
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
        row.stationaryRelease = stationaryRelease
        row.drop = drop
        if row.window != nil { reorder.attach(row) }
    }
}

private struct IOSBlockRow: View {
    let host: NativeHost
    let session: IOSEditSession
    let document: IOSNoteBlocks
    let block: IOSNoteBlock
    @Environment(\.iosAppearance) private var appearance
    let tableScrollInset: CGFloat
    let hiddenTitleLength: Int
    @Binding var selection: NSRange
    @ScaledMetric(relativeTo: .body) private var bodyFontSize = IOSTypography.fontSize
    private var scale: CGFloat { bodyFontSize / IOSTypography.fontSize }
    @Environment(\.displayScale) private var displayScale
    @Environment(\.openURL) private var openURL
    private var active: Bool { document.focused == block.id }
    private var inline: Bool { block.level != nil || block.depth != nil || block.kind == .paragraph }

    var body: some View {
        HStack(alignment: .top, spacing: 6 * scale) {
            if block.depth != nil {
                let marker = document.listMarker(for: block)
                if case let .task(checked) = marker {
                    Button {
                        let replacement = block.prefix.replacingOccurrences(
                            of: checked ? "[x]" : "[ ]", with: checked ? "[ ]" : "[x]", options: .caseInsensitive)
                        session.editBody("切换待办") { document.update(block.id, to: replacement + block.payload) }
                    } label: {
                        listMarker(marker)
                    }.buttonStyle(.plain).accessibilityLabel(checked ? "标记为未完成" : "标记为已完成")
                } else {
                    listMarker(marker)
                }
            }
            switch block.kind {
            case .paragraph, .heading, .item:
                let range = hiddenTitleLength == 0 ? block.textRange
                    : NSRange(location: hiddenTitleLength, length: block.source.utf16.count - hiddenTitleLength)
                input(range)
            case .image:
                IOSMarkdown(host: host, source: block.source, path: session.path ?? "", intrinsicImages: true, showsImages: !session.imageLed)
            case .divider:
                Rectangle().fill(Color(uiColor: .separator)).frame(height: 1 / displayScale).frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore).accessibilityLabel("分隔线")
                    .accessibilityIdentifier("editor-horizontal-rule").padding(.vertical, 10)
            case .formula:
                let range = block.formulaField.range
                let latex = (block.source as NSString).substring(with: range)
                VStack(alignment: .center) {
                    Button {
                        activate(part: 0, start: range.location)
                    } label: {
                        Group {
                            if latex.isEmpty {
                                Text("输入公式").font(.footnote).foregroundStyle(.secondary)
                            } else {
                                BlockFormula(source: latex, size: 18 * scale, color: host.appearance.foreground.text).fixedSize()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 24 * scale)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("块公式")
                    .accessibilityValue(latex)
                    .accessibilityIdentifier("editor-block-formula")
                    if active { input(range, literal: true) }
                }
            case .code:
                let code = block.codeField
                IOSCodeBlockPanel(language: code.info?.language ?? "", appearance: host.appearance, scale: scale,
                                  changeLanguage: changeCodeLanguage) {
                    input(code.range, literal: true, compact: true, breaks: IOSNoteBlock.CodeField.breaks[code.indent])
                        .accessibilityAction(named: "复制代码") { UIPasteboard.general.string = block.codeText }
                }
            case .table:
                let table = IOSNoteTable(block)
                IOSDetailTable(table: table, appearance: host.appearance, scale: scale, scrollInset: tableScrollInset) { part, alignment, header in
                    input(table.fields[part].range, part: part, compact: true, alignment: alignment, weight: header ? .medium : .regular)
                }
            case .quote:
                quotation
            case .callout:
                let fields = block.calloutFields
                let opening = String(block.source.prefix { $0 != ">" })
                let icon = MarkdownTarget.attribute("data-callout-icon", in: opening)
                let color = host.appearance.calloutText(MarkdownTarget.attribute("data-callout-text-color", in: opening))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(fields.indices, id: \.self) { i in
                        if fields[i].range.length > 0 || fields.count == 1 || (active && document.focusedPart == i) {
                            HStack(alignment: .top, spacing: 6) {
                                if let marker = fields[i].marker {
                                    Text(marker).font(.system(size: 14 * scale)).foregroundStyle(Color(uiColor: color))
                                        .frame(minWidth: 18, minHeight: 24 * scale, alignment: .trailing)
                                }
                                input(fields[i].range, part: i, compact: true, color: color)
                            }
                            .padding(.top, calloutSpacing(fields, before: i))
                        }
                    }
                }
                .padding(.leading, icon == nil ? 16 : 48)
                .padding(.trailing, 12).padding(.vertical, 12)
                .padding(.bottom, fields.last?.marker == nil ? 0 : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: host.appearance.calloutFill(MarkdownTarget.attribute("data-callout", in: opening))),
                            in: RoundedRectangle(cornerRadius: host.appearance.corners.compact))
                .overlay(alignment: .topLeading) {
                    if let icon { Text(icon).frame(width: 24).padding(.leading, 12).padding(.top, 12) }
                }
            case .preserved:
                if active {
                    input(block.textRange, literal: true)
                } else {
                    BlockHTML(source: block.source, host: host, font: IOSTypography.noteFont(appearance["bodyFont"], size: 16 * scale))
                        .onTapGesture { activate(part: 0, start: 0) }
                }
            }
        }
        .padding(.leading, CGFloat(block.depth ?? 0) * 28 * scale)
        .padding(.trailing, block.depth.map { CGFloat(2 + 4 * $0) * scale } ?? 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func listMarker(_ marker: IOSNoteBlock.Marker, compact: Bool = false) -> some View {
        Group {
            switch marker {
            case let .bullet(level):
                if level > 2 { Rectangle().frame(width: 4 * scale, height: 4 * scale) }
                else if level == 2 { Circle().strokeBorder(lineWidth: scale).frame(width: 4 * scale, height: 4 * scale) }
                else { Circle().frame(width: 4 * scale, height: 4 * scale) }
            case let .number(n):
                Text("\(n).").font(Font(IOSTypography.noteFont(appearance["bodyFont"], size: (compact ? 14 : 16) * scale)))
                    .fixedSize()
            case let .task(checked):
                Image(systemName: checked ? "checkmark.square.fill" : "square").resizable().scaledToFit()
                    .frame(width: 16 * scale, height: 16 * scale)
                    .foregroundStyle(checked ? host.appearance.primaryText : host.appearance.secondaryIcon)
            }
        }
        .foregroundStyle(host.appearance.primaryText)
        .frame(width: 20 * scale, height: 24 * scale).contentShape(Rectangle())
    }

    private var quotation: some View {
        let fields = IOSQuoteField.fields(in: block.source, including: active ? document.focusedPart : nil)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                let previous = index > 0 ? fields[index - 1] : nil
                let gap = quoteSpacing(field, after: previous)
                HStack(alignment: .top, spacing: 8 * scale) {
                    if let marker = field.marker {
                        if case let .task(checked) = marker, let box = field.checkbox {
                            Button {
                                session.editBody("切换待办") {
                                    document.update(block.id, to: (block.source as NSString).replacingCharacters(in: box, with: checked ? " " : "x"))
                                }
                            } label: { listMarker(marker, compact: true) }
                            .buttonStyle(.plain).accessibilityLabel(checked ? "标记为未完成" : "标记为已完成")
                        } else { listMarker(marker, compact: true) }
                    }
                    input(field.range, part: field.id, compact: true, breaks: IOSQuoteField.lineBreak, continuation: field.continuation)
                }
                .padding(.leading, CGFloat(14 * field.quoteDepth + 28 * field.listDepth - (field.marker == nil ? 0 : 28)) * scale)
                .padding(.trailing, CGFloat(4 * field.listDepth) * scale)
                .padding(.top, gap)
                .padding(.bottom, index == fields.count - 1 ? CGFloat(field.listDepth * 4) * scale : 0)
                .overlay(alignment: .leading) {
                    ForEach(1..<max(1, field.quoteDepth), id: \.self) { level in
                        Rectangle().fill(Color.iosDivider).frame(width: 2 * scale)
                            .padding(.leading, CGFloat(14 * level) * scale)
                            .padding(.top, (previous?.quoteDepth ?? 0) > level ? 0 : gap)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) { Capsule().fill(Color.iosDivider).frame(width: 2 * scale) }
    }

    private func quoteSpacing(_ field: IOSQuoteField, after previous: IOSQuoteField?) -> CGFloat {
        guard let previous else { return 0 }
        if field.listDepth > previous.listDepth {
            if case .task = previous.marker { return 4 * scale }
            return (previous.listDepth == 0 ? 4 : 8) * scale
        }
        if field.marker != nil { return CGFloat(6 + 4 * (previous.listDepth - field.listDepth)) * scale }
        return IOSTypography.paragraphGap * scale
    }

    private func calloutSpacing(_ fields: [IOSNoteBlock.HTMLField], before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        guard fields[index].marker != nil else { return 8 }
        return fields[index - 1].marker == nil ? 4 : 6
    }

    private func activate(_ point: CGPoint? = nil, part: Int, start: Int) {
        document.nextFormat = nil
        document.touch = point
        document.focusedPart = part
        document.caret = NSRange(location: start, length: 0)
        document.focused = block.id
        record(document.caret)
    }
    private func record(_ range: NSRange, in id: UUID? = nil) {
        guard let i = document.index(id ?? block.id) else { return }
        selection = NSRange(location: document.offset(of: i) + range.location, length: range.length)
    }

    private func changeCodeLanguage(_ language: String) {
        if let input = session.bodyInput, input.markedTextRange != nil {
            session.pendingFormatCommand = "代码语言"
            input.afterComposition = { changeCodeLanguage(language) }
            return
        }
        session.bodyInput?.syncSelection?()
        guard let i = document.index(block.id), document.blocks[i].kind == .code else { return }
        let current = document.blocks[i]
        let newline = document.source.contains("\r\n") ? "\r\n" : "\n"
        let updated = current.changingCodeLanguage(to: language, newline: newline)
        guard current.source != updated.source else { return }
        session.editBody("更改代码语言") {
            document.blocks[i] = updated
            if document.focused == current.id {
                let field = current.codeField
                let start = updated.codeField.range.location
                func offset(_ position: Int) -> Int {
                    let length = min(max(position - field.range.location, 0), field.range.length)
                    return field.info != nil ? length : field.text(in: current.source as NSString, length: length, newline: newline).utf16.count
                }
                let from = offset(document.caret.location)
                let to = offset(NSMaxRange(document.caret))
                document.focus(current.id, part: 0, at: NSRange(location: start + from, length: to - from))
                record(document.caret)
            }
        }
    }

    private func input(_ range: NSRange, part: Int = 0, literal: Bool = false, compact: Bool = false,
                       alignment: NSTextAlignment = .natural, weight: UIFont.Weight = .regular, color: UIColor? = nil,
                       breaks: NSRegularExpression? = nil, continuation: String = "")
        -> some View
    {
        let heading = block.level ?? 0
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let sizes: [CGFloat] = [16, phone ? 26 : 32, phone ? 23 : 26, phone ? 20 : 22, 18, 16, 16]
        let heights: [CGFloat] = [appearance.bodyLineHeight, phone ? 34 : 40, phone ? 30 : 34, phone ? 26 : 28, 24, 24, 24]
        let size = (compact ? 14 : sizes[heading]) * scale
        let height = (compact && block.kind != .callout && block.kind != .quote ? 20 : heights[heading]) * scale
        let key = heading == 0 ? "bodyFont" : "headingFont"
        let name = appearance[key]
        // Menlo on iOS reproduces the Web code block's Monaco line lengths.
        let codeFont = block.kind == .code ? UIFont(name: "Menlo-Regular", size: size) : nil
        let font = codeFont ?? IOSTypography.noteFont(literal ? "mono" : name, size: size, bold: heading != 0, weight: weight)
        let source = block.source as NSString
        let field = IOSBlockText(
            value: source.substring(with: range), font: font,
            height: height, color: color ?? host.appearance.foreground.text,
            alignment: alignment, inlineRadius: host.appearance.corners.compact, tags: host.tagColors,
            literal: literal, codeLineNumberColor: block.kind == .code ? host.appearance.foreground.secondaryIcon : nil,
            sourceBreaks: breaks, pipeCell: block.kind == .table && !block.usesHTMLFields, editing: active && document.focusedPart == part,
            caret: NSRange(location: max(0, document.caret.location - range.location), length: document.caret.length),
            focusRevision: document.focusRevision, session: session,
            tap: document.touch,
            change: { text, position, typing in
                guard let i = document.index(block.id) else { return }
                let current = document.blocks[i]
                let code = current.kind == .code ? current.codeField : nil
                let formula = current.kind == .formula ? current.formulaField : nil
                let target = code?.range ?? formula?.range ?? current.formatField(part) ?? range
                guard NSMaxRange(target) <= current.source.utf16.count else { return }
                session.editBody("输入") {
                    let expandFormula = formula?.singleLine == true && text.contains(where: \.isNewline)
                    let newline = document.source.contains("\r\n") ? "\r\n" : "\n"
                    let prefix = code?.beforeText ?? (expandFormula ? newline : "")
                    let suffix = expandFormula ? newline : (code?.afterText ?? formula?.afterText ?? "")
                    let replacement = prefix + text + suffix
                    document.update(block.id, to: (current.source as NSString).replacingCharacters(in: target, with: replacement))
                    document.caret = NSRange(location: target.location + prefix.utf16.count + position, length: 0)
                    document.nextFormat = typing.map {
                        .init(block: block.id, location: document.caret.location, styles: $0.styles, html: $0.html)
                    }
                }
                record(document.caret)
            },
            encode: { replacement in
                if block.kind == .table && !block.usesHTMLFields {
                    return replacement.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
                }
                if block.usesHTMLFields {
                    return replacement.replacingOccurrences(of: "&", with: "&amp;")
                        .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                        .replacingOccurrences(of: "\n", with: "<br>")
                }
                guard replacement.utf8.contains(10),
                      block.kind == .quote || block.kind == .code || block.kind == .formula else { return replacement }
                let newline = document.source.contains("\r\n") ? "\r\n" : "\n"
                let separator = switch block.kind {
                case .quote: "  " + newline + continuation
                case .code: newline + String(repeating: " ", count: block.codeField.indent)
                default: newline
                }
                return replacement.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: separator)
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
                    if document.nextFormat?.location != adjusted.location || adjusted.length > 0 { document.nextFormat = nil }
                    document.caret = adjusted
                    record(adjusted)
                }
            },
            enter: (inline || block.kind == .quote) ? { selected in
                let adjusted = NSRange(location: range.location + selected.location, length: selected.length)
                session.editBody("换行") {
                    if block.kind == .quote { document.splitQuote(block.id, part: part, at: adjusted) }
                    else { document.split(block.id, at: adjusted) }
                }
            } : nil,
            merge: {
                guard session.backspaceAtStart(of: block.id, part: part) else { return false }
                if let target = document.focused { record(document.caret, in: target) }
                return true
            },
            begin: { point, sourceOffset, link in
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
                    activate(hiddenTitleLength == 0 ? point : nil, part: part, start: range.location + sourceOffset)
                }
            },
            finish: {
                let id = block.id
                DispatchQueue.main.async {
                    if document.focused == id, document.focusedPart == part, session.bodyInput == nil, !session.holdsBodyFocus {
                        document.focused = nil
                        document.load(session.body, reparse: true)
                    }
                }
            })
        return
            field
            .anchorPreference(key: CaptureCaretAnchor.self, value: .rect(session.tagSuggestion?.caret ?? .zero)) {
                active && document.focusedPart == part && session.tagSuggestion != nil ? $0 : nil
            }
            .frame(minHeight: height, alignment: .topLeading)
    }
}

private struct IOSCodeBlockPanel<Content: View>: View {
    let language: String
    let appearance: IOSAppearance
    let scale: CGFloat
    let changeLanguage: (String) -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.displayScale) private var displayScale

    private struct Language: Identifiable {
        let id, title: String
        let aliases: [String]

        init(_ id: String, _ title: String, aliases: [String] = []) {
            self.id = id
            self.title = title
            self.aliases = aliases
        }
    }

    private static var languages: [Language] {
        [
            Language("", "纯文本", aliases: ["text", "plain", "plaintext", "txt"]),
            Language("bash", "Bash", aliases: ["sh", "shell", "zsh"]),
            Language("blade", "Blade"), Language("c", "C"),
            Language("csharp", "C#", aliases: ["cs", "c#"]),
            Language("cpp", "C++", aliases: ["c++"]),
            Language("css", "CSS"), Language("cue", "CUE"),
            Language("clojure", "Clojure", aliases: ["clj"]),
            Language("cypher", "Cypher"), Language("dart", "Dart"), Language("diff", "Diff"),
            Language("elixir", "Elixir", aliases: ["ex", "exs"]), Language("excel", "Excel"),
            Language("go", "Go", aliases: ["golang"]), Language("html", "HTML"),
            Language("java", "Java"), Language("javascript", "JavaScript", aliases: ["js"]),
            Language("json", "JSON"), Language("kotlin", "Kotlin", aliases: ["kt"]),
            Language("lua", "Lua"), Language("markdown", "Markdown", aliases: ["md"]),
            Language("mermaid", "Mermaid"), Language("objectivec", "Objective-C", aliases: ["objc"]),
            Language("php", "PHP"), Language("python", "Python", aliases: ["py"]),
            Language("ruby", "Ruby", aliases: ["rb"]), Language("rust", "Rust", aliases: ["rs"]),
            Language("sql", "SQL"), Language("swift", "Swift"), Language("toml", "TOML"),
            Language("typescript", "TypeScript", aliases: ["ts"]), Language("xml", "XML"),
            Language("yaml", "YAML", aliases: ["yml"]),
        ]
    }

    var body: some View {
        let languages = Self.languages
        let key = language.lowercased()
        let known = languages.first { $0.id == key || $0.aliases.contains(key) }
        let current = known ?? Language(language, language)
        let shape = RoundedRectangle(cornerRadius: appearance.corners.element)
        let inset = 8 * scale
        VStack(alignment: .leading, spacing: 0) {
            Menu {
                Picker("代码语言", selection: Binding(get: { current.id }, set: {
                    if $0 != current.id { changeLanguage($0) }
                })) {
                    ForEach(known == nil ? [current] + languages : languages) { option in
                        Text(option.title).tag(option.id)
                    }
                }
            } label: {
                HStack(spacing: 5 * scale) {
                    Text(current.title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9 * scale, weight: .semibold))
                }
                .font(.system(size: 13 * scale))
                .foregroundStyle(appearance.secondaryText)
                .padding(inset)
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .menuIndicator(.hidden)
            .accessibilityLabel("代码语言")
            .accessibilityValue(current.title)
            .accessibilityIdentifier("editor-code-language")
            .frame(maxWidth: .infinity, alignment: .trailing)

            content()
                .padding([.horizontal, .bottom], inset)
        }
        .background(Color(uiColor: IOSSemanticColors.fillSubtle), in: shape)
        .overlay { shape.strokeBorder(Color(uiColor: IOSSemanticColors.borderSubtle), lineWidth: 1 / displayScale).allowsHitTesting(false) }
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

struct IOSBlockDisplayRow: Identifiable {
    let block: IOSNoteBlock
    var pictures: [IOSBlockPhoto]
    var id: UUID { block.id }
}

extension IOSNoteBlocks {
    func removingPhotoReferences(matching matches: (String) -> Bool, blockID: UUID?, occurrenceInBlock: Int) -> String {
        let references = imageReferencesByLine(includeRanges: true).values.flatMap { $0 }
            .filter { matches($0.target) }.compactMap(\.range).sorted { $0.location < $1.location }
        let result = NSMutableString(string: source)
        var edits: [NSRange] = []
        var cursor = 0
        for block in blocks {
            let start = cursor + block.before.utf16.count
            let length = block.source.utf16.count
            defer { cursor = start + length }
            guard blockID == nil || blockID == block.id else { continue }
            var hits = references.filter { $0.location >= start && NSMaxRange($0) <= start + length }
            if blockID != nil { hits = hits.indices.contains(occurrenceInBlock) ? [hits[occurrenceInBlock]] : [] }
            guard !hits.isEmpty else { continue }
            let remainder = NSMutableString(string: block.source)
            for hit in hits.reversed() { remainder.deleteCharacters(in: NSRange(location: hit.location - start, length: hit.length)) }
            // A figure's caption belongs to the figure until its last photo is removed.
            let empty = (remainder as String).replacingOccurrences(of: #"(?is)<figcaption\b[^>]*>.*?</figcaption>|</?figure\b[^>]*>"#,
                                                                 with: "", options: .regularExpression)
            if block.kind == .image, empty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                edits.append(NSRange(location: cursor, length: start + length - cursor))
            } else { edits.append(contentsOf: hits) }
        }
        for range in edits.reversed() { result.deleteCharacters(in: range) }
        if edits.first?.location == 0 { return String((result as String).drop(while: \.isNewline)) }
        return result as String
    }

    func imageLayout(imageNote: Bool, covers: [String], paths: [String: String], order: [String] = []) -> (gallery: [IOSBlockPhoto], rows: [IOSBlockDisplayRow]) {
        var gallery: [IOSBlockPhoto] = []
        var rows: [IOSBlockDisplayRow] = []
        var positions: [String: Int] = [:]
        func collect(_ photo: IOSBlockPhoto) {
            let key = paths[photo.target] ?? photo.target
            if let index = positions[key] {
                if gallery[index].caption == nil { gallery[index].caption = photo.caption }
                if gallery[index].blockID == nil { gallery[index].blockID = photo.blockID }
            } else {
                positions[key] = gallery.count
                gallery.append(photo)
            }
        }
        let references = imageNote ? imageReferencesByLine() : [:]
        var line = 1
        var followsGalleryImage = false
        if imageNote { for target in covers { collect(IOSBlockPhoto(target: target)) } }
        for block in blocks {
            var pictures = block.kind == .image ? IOSBlockPhoto.standalone(in: block) : []
            if imageNote {
                line += block.before.filter(\.isNewline).count
                let start = line
                line += block.source.filter(\.isNewline).count
                let embedded = block.source.isEmpty ? [] : (start...line).flatMap { references[$0] ?? [] }
                if pictures.isEmpty, block.kind == .image, embedded.allSatisfy(\.standalone) {
                    pictures = embedded.map { IOSBlockPhoto(target: $0.target, blockID: block.id) }
                }
                if !pictures.isEmpty {
                    pictures.forEach(collect)
                    followsGalleryImage = true
                    continue
                }
                if followsGalleryImage, block.kind == .paragraph, block.source.allSatisfy(\.isWhitespace), block.id != focused { continue }
                followsGalleryImage = false
                for reference in embedded {
                    collect(IOSBlockPhoto(target: reference.target, caption: reference.caption))
                }
            } else if !pictures.isEmpty, pictures.allSatisfy({ $0.caption == nil }),
                      let previous = rows.last, !previous.pictures.isEmpty, previous.pictures.allSatisfy({ $0.caption == nil }) {
                rows[rows.count - 1].pictures += pictures
                continue
            }
            rows.append(IOSBlockDisplayRow(block: block, pictures: pictures))
        }
        let ranking = NotePhotoOrder(order)
        // Occurrences distinguish repeated attachments, including those in separate inline galleries.
        var occurrences: [String: Int] = [:]
        for row in rows.indices where !rows[row].pictures.isEmpty {
            for index in rows[row].pictures.indices {
                let target = rows[row].pictures[index].target
                rows[row].pictures[index].occurrence = occurrences[target, default: 0]
                occurrences[target, default: 0] += 1
            }
            rows[row].pictures = ranking.sorted(rows[row].pictures, id: \.orderID)
        }
        return (ranking.sorted(gallery, id: \.orderID), rows)
    }
}

struct IOSBlockPhoto {
    let target: String
    var caption: String?
    var blockID: UUID?
    var occurrence = 0
    var orderID: String { NotePhotoOrder.id(target, occurrence: occurrence) }

    func afterRemoving(_ removed: Self) -> Self? {
        guard orderID != removed.orderID else { return nil }
        var photo = self
        if target == removed.target && occurrence > removed.occurrence { photo.occurrence -= 1 }
        return photo
    }

    fileprivate static func standalone(in block: IOSNoteBlock) -> [Self] {
        let source = block.source as NSString
        let tags = block.captures(#"(?i)(<img\b[^>]*>)"#).map { source.substring(with: $0) }
        if !tags.isEmpty {
            let remainder = block.source.replacingOccurrences(of: #"(?is)<figcaption\b[^>]*>.*?</figcaption>|</?figure\b[^>]*>|<img\b[^>]*>"#, with: "", options: .regularExpression)
            guard remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let groupCaption = block.captures(#"(?is)<figcaption[^>]*>(.*?)</figcaption>"#).first.map {
                MarkdownTarget.decodedEntities(source.substring(with: $0))
            }
            return tags.compactMap { tag in
                guard let target = MarkdownTarget.attribute("src", in: tag) else { return nil }
                let caption = MarkdownTarget.attribute("data-image-caption", in: tag) ?? groupCaption
                return Self(target: target, caption: caption?.isEmpty == false ? caption : nil, blockID: block.id)
            }
        }
        return (MarkdownTarget.standaloneImages(in: block.source) ?? []).map { Self(target: $0, blockID: block.id) }
    }
}

private struct IOSBlockImageRow: View {
    let host: NativeHost
    let path: String
    let photos: [IOSBlockPhoto]
    let spacing: CGFloat
    let reorder: BlockReorder
    let move: (UUID, UUID, Bool) -> Void
    let reorderPhotos: ([String], [String]) async throws -> Void
    let deletePhoto: (String) async throws -> String?
    var inlinePhoto: IOSBlockPhoto?
    var previewChanged: ((Bool) -> Void)?
    @State private var previewPhotos: [IOSBlockPhoto]?
    var initialAspectRatio: CGFloat?
    var openingPhoto: IOSNoteOpeningPhoto?
    var awaitingAspectRatio = false
    @State private var page: Int?
    @State private var deletionID: String?

    var body: some View {
        let photos = previewPhotos ?? self.photos
        let index = page ?? photos.firstIndex(where: { $0.target == openingPhoto?.target }) ?? 0
        let active = inlinePhoto ?? (photos.indices.contains(index) ? photos[index] : photos.first)
        VStack(spacing: 8) {
            IOSNoteImages(host: host, path: path, images: photos.map(\.target), captions: photos.map(\.caption),
                          photoIDs: photos.map(\.orderID), inlinePhotoID: inlinePhoto?.orderID, reorderPhotos: { original, ordered in
                              try await reorderPhotos(original, ordered)
                              if let items = previewPhotos { previewPhotos = NotePhotoOrder(ordered).sorted(items, id: \.orderID) }
                          }, deletePhoto: { id in
                              let neighbor = try await deletePhoto(id)
                              if let items = previewPhotos, let removed = items.first(where: { $0.orderID == id }) {
                                  previewPhotos = items.compactMap { $0.afterRemoving(removed) }
                              }
                              return neighbor
                          },
                          deletionID: $deletionID,
                          initialAspectRatio: initialAspectRatio, openingPhoto: openingPhoto, awaitingAspectRatio: awaitingAspectRatio,
                          onPageChange: { page = $0 }, onPreviewChange: { open in
                              guard let previewChanged else { return }
                              previewPhotos = open ? self.photos : nil
                              previewChanged(open)
                          })
            if let caption = active?.caption {
                Text(caption).font(.subheadline).foregroundStyle(host.appearance.secondaryText)
            }
        }
        .padding(.top, spacing)
        .background {
            if let active {
                let live = VaultStore.isLivePhotoCover(MarkdownTarget.link(active.target).target)
                BlockDragArea(reorder: reorder, id: active.blockID, canLift: active.blockID != nil,
                              stationaryRelease: live ? nil : { deletionID = active.orderID }) { id, after in
                    let bound = inlinePhoto ?? (after ? photos.last(where: { $0.blockID != nil }) : photos.first(where: { $0.blockID != nil }))
                    if let target = bound?.blockID ?? active.blockID { move(id, target, after) }
                }
            }
        }
    }
}
