import SwiftUI

struct IOSPhotoOrderItem: Identifiable {
    let id: String
    let target: String
}

struct IOSPhotoOrderEditor: View {
    let host: NativeHost
    let path: String
    let photos: [IOSPhotoOrderItem]
    let selectedID: String
    let cancel: () -> Void
    let save: ([String]) async throws -> Void

    @State private var order: [Int]
    @State private var saving = false
    @State private var error: String?

    init(host: NativeHost, path: String, photos: [IOSPhotoOrderItem], selectedID: String,
         cancel: @escaping () -> Void, save: @escaping ([String]) async throws -> Void) {
        self.host = host
        self.path = path
        self.photos = photos
        self.selectedID = selectedID
        self.cancel = cancel
        self.save = save
        _order = State(initialValue: Array(photos.indices))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                toolbarButton("取消", systemImage: "xmark", action: cancel)
                Spacer()
                toolbarButton("完成", systemImage: "checkmark") { Task { await finish() } }
            }
            .frame(minHeight: 44)
            .overlay { Text("调整图片顺序").font(.headline).accessibilityAddTraits(.isHeader).allowsHitTesting(false) }
            .padding(.horizontal, 16)
            IOSPhotoOrderGrid(items: order, id: \.self, layout: .detail, move: { source, destination in
                guard let from = order.firstIndex(of: source), let to = order.firstIndex(of: destination) else { return }
                order.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
            }) { index, position in
                tile(index, position: position)
            }
            .allowsHitTesting(!saving)
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .disabled(saving)
        .accessibilityAction(.escape) { if !saving { cancel() } }
        .alert("无法保存图片顺序", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func toolbarButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        let icon = Image(systemName: systemImage).font(.system(size: 20))
            .frame(width: 44, height: 44)
        return Button(action: action) {
            Group {
                if #available(iOS 26, *) { icon.glassEffect(.regular.interactive(), in: Circle()) }
                else { icon.editorGlass(in: Circle()) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    private func tile(_ index: Int, position: Int) -> some View {
        let photo = photos[index]
        let link = MarkdownTarget.link(photo.target)
        let shape = RoundedRectangle(cornerRadius: 8)
        return Color(white: 0.14)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                IOSResolvedImage(host: host, target: link.target, source: path, wiki: link.wiki, contentMode: .fill,
                                 preview: host.vault?.cachedCardImage(path: path, target: photo.target))
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(alignment: .bottomTrailing) {
                IOSPhotoBadge { Text(verbatim: "\(position + 1)") }
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(.white, lineWidth: photo.id == selectedID ? 2 : 0)
            }
            .foregroundStyle(.white)
    }

    private func finish() async {
        guard !saving else { return }
        guard order != Array(photos.indices) else { cancel(); return }
        saving = true
        defer { saving = false }
        do { try await save(order.map { photos[$0].id }) }
        catch { self.error = error.localizedDescription }
    }
}

enum IOSPhotoGridLayout {
    case detail, capture

    var spacing: CGFloat { self == .capture ? 4 : 8 }
    static let captureSide: CGFloat = 80

    func columns(in width: CGFloat) -> Int {
        self == .detail ? 3 : max(1, Int((width + spacing) / (Self.captureSide + spacing)))
    }
}

struct IOSPhotoOrderGrid<Item: Equatable, ID: Hashable, Tile: View>: UIViewControllerRepresentable {
    var items: [Item]
    let id: KeyPath<Item, ID>
    let layout: IOSPhotoGridLayout
    var canReorder = true
    var select: ((Item) -> Void)?
    let move: (Item, Item) -> Void
    @ViewBuilder let tile: (Item, Int) -> Tile

    func makeUIViewController(context: Context) -> Controller { Controller(grid: self) }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.update(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Controller, context: Context) -> CGSize? {
        guard layout == .capture, let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let columns = layout.columns(in: width)
        let rows = (items.count + columns - 1) / columns
        let height = CGFloat(rows) * IOSPhotoGridLayout.captureSide + CGFloat(max(0, rows - 1)) * layout.spacing
        return CGSize(width: width, height: height)
    }

    final class Controller: UICollectionViewController {
        var grid: IOSPhotoOrderGrid

        init(grid: IOSPhotoOrderGrid) {
            self.grid = grid
            let layout = UICollectionViewFlowLayout()
            layout.minimumLineSpacing = grid.layout.spacing
            layout.minimumInteritemSpacing = grid.layout.spacing
            super.init(collectionViewLayout: layout)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            collectionView.backgroundColor = grid.layout == .detail ? .black : .clear
            if grid.layout == .capture { collectionView.accessibilityIdentifier = "capture-photo-grid" }
            collectionView.alwaysBounceVertical = grid.layout == .detail
            collectionView.contentInsetAdjustmentBehavior = .never
            collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "photo")
            installsStandardGestureForInteractiveMovement = true
        }

        override func viewWillLayoutSubviews() {
            if let layout = collectionViewLayout as? UICollectionViewFlowLayout {
                let width = collectionView.bounds.width
                let insets: UIEdgeInsets
                let side: CGFloat
                switch grid.layout {
                case .detail:
                    insets = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
                    side = floor((width - 32 - 2 * layout.minimumInteritemSpacing) / 3)
                case .capture:
                    side = IOSPhotoGridLayout.captureSide
                    let columns = grid.layout.columns(in: width)
                    let occupied = CGFloat(columns) * side + CGFloat(columns - 1) * layout.minimumInteritemSpacing
                    // Flow layout distributes spare space between items. Leave it after the last column.
                    insets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: max(0, width - occupied))
                }
                if layout.sectionInset != insets { layout.sectionInset = insets }
                if side > 0, layout.itemSize.width != side { layout.itemSize = CGSize(width: side, height: side) }
            }
            super.viewWillLayoutSubviews()
        }

        func update(_ next: IOSPhotoOrderGrid) {
            let previous = grid
            guard isViewLoaded else { grid = next; return }
            let oldIDs = previous.items.map { $0[keyPath: previous.id] }
            let newIDs = next.items.map { $0[keyPath: next.id] }
            let changedIDs = oldIDs != newIDs
            if changedIDs || (previous.canReorder && !next.canReorder) { collectionView.cancelInteractiveMovement() }
            var survivors = previous.items
            if changedIDs {
                let remainingIDs = Set(newIDs)
                let removed = IndexSet(oldIDs.indices.filter { !remainingIDs.contains(oldIDs[$0]) })
                survivors.remove(atOffsets: removed)
                guard next.layout == .capture, !removed.isEmpty, survivors.map({ $0[keyPath: next.id] }) == newIDs else {
                    grid = next
                    collectionView.reloadData()
                    return
                }
                // Move surviving cells with their already-decoded thumbnails.
                collectionView.performBatchUpdates {
                    self.grid = next
                    self.collectionView.deleteItems(at: removed.map { IndexPath(item: $0, section: 0) })
                }
            } else { grid = next }
            if survivors != next.items || previous.canReorder != next.canReorder {
                let changed = collectionView.indexPathsForVisibleItems.filter {
                    next.items.indices.contains($0.item) &&
                    (previous.canReorder != next.canReorder || survivors[$0.item] != next.items[$0.item])
                }
                collectionView.reconfigureItems(at: changed)
            }
        }

        override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            grid.items.count
        }

        override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
            let position = indexPath.item
            let item = grid.items[position]
            cell.contentConfiguration = UIHostingConfiguration { grid.tile(item, position) }.margins(.all, 0)
            // Capture cells expose their preview and remove buttons individually.
            guard grid.layout == .detail else { return cell }
            cell.isAccessibilityElement = true
            cell.accessibilityIdentifier = "photo-order-item-\(item[keyPath: grid.id])"
            cell.accessibilityLabel = "第 \(position + 1) 张图片，共 \(grid.items.count) 张"
            cell.accessibilityCustomActions = [(-1, "向前移"), (1, "向后移")].compactMap { step, name in
                guard grid.items.indices.contains(position + step) else { return nil }
                return UIAccessibilityCustomAction(name: name) { [weak self] _ in
                    guard let self, let current = self.grid.items.firstIndex(of: item),
                          self.grid.items.indices.contains(current + step) else { return false }
                    let from = IndexPath(item: current, section: 0)
                    let to = IndexPath(item: current + step, section: 0)
                    self.collectionView.moveItem(at: from, to: to)
                    self.collectionView(self.collectionView, moveItemAt: from, to: to)
                    return true
                }
            }
            return cell
        }

        override func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
            grid.canReorder && grid.items.count > 1
        }

        override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            grid.select?(grid.items[indexPath.item])
        }

        override func collectionView(_ collectionView: UICollectionView, moveItemAt source: IndexPath, to destination: IndexPath) {
            let from = source.item, to = destination.item
            guard from != to else { return }
            let moved = grid.items[from], target = grid.items[to]
            grid.items.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
            grid.move(moved, target)
            if grid.layout == .detail {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.collectionView.reconfigureItems(at: self.collectionView.indexPathsForVisibleItems)
                }
            }
        }
    }
}
