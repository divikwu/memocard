import SwiftUI

struct IOSDetailTable<Field: View>: View {
    let table: IOSNoteTable
    let appearance: IOSAppearance
    let scale: CGFloat
    @ViewBuilder let field: (Int, NSTextAlignment, Bool) -> Field
    @State private var viewport: CGFloat = 0
    @State private var tableWidth: CGFloat = 0

    var body: some View {
        let minimum = 98 * scale
        let shape = RoundedRectangle(cornerRadius: appearance.corners.compact)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    DetailTableLayout(table: table, width: max(0, viewport - 2), minimum: minimum, rowMinimum: 20 * scale + 17) {
                        ForEach(table.cells) { cell in
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(cell.fields, id: \.self) { part in
                                    HStack(alignment: .top, spacing: 6) {
                                        if let marker = table.fields[part].marker { Text(marker) }
                                        field(part, cell.alignment.textAlignment, cell.header)
                                    }
                                }
                            }
                            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(cell.header ? appearance.muted : .clear)
                            .overlay(alignment: .top) {
                                if cell.row > 0 { Color.iosDivider.frame(height: 1) }
                            }
                        }
                    }
                    .padding(1)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Color(uiColor: IOSSemanticColors.border), lineWidth: 1) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tableWidth = $0 }
                    if let caption = table.caption, !caption.isEmpty {
                        Text(caption).font(.system(size: 14 * scale)).foregroundStyle(appearance.secondaryText)
                            .multilineTextAlignment(.center).padding(.top, 12).frame(width: tableWidth)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            if viewport > 0, tableWidth > viewport + 0.5 {
                Text("左右滚动查看完整表格").font(.caption).foregroundStyle(appearance.secondaryText).padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
    }
}

private extension IOSNoteTable.Alignment {
    var textAlignment: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }
}

/// Measure native text at the final column widths before assigning heights to spanning cells.
private struct DetailTableLayout: Layout {
    let table: IOSNoteTable
    let width, minimum, rowMinimum: CGFloat

    struct Cache {
        var columns: [CGFloat]
        var rows: [CGFloat]
    }
    func makeCache(subviews: Subviews) -> Cache { measure(subviews) }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = measure(subviews) }

    private func measure(_ subviews: Subviews) -> Cache {
        var rows = Array(repeating: rowMinimum, count: table.rowCount)
        guard table.columnCount > 0 else { return Cache(columns: [0], rows: [0]) }
        // Size each track from its own cells before distributing a merged cell's excess.
        let byColumnSpan = table.cells.indices.sorted { table.cells[$0].columnSpan < table.cells[$1].columnSpan }
        func measuredColumns(_ proposal: ProposedViewSize, startingWith widths: [CGFloat]) -> [CGFloat] {
            var columns = widths
            for index in byColumnSpan {
                let cell = table.cells[index]
                let range = cell.column..<cell.column + cell.columnSpan
                let extra = subviews[index].sizeThatFits(proposal).width - columns[range].reduce(0, +)
                if extra > 0 {
                    for c in range { columns[c] += extra / CGFloat(cell.columnSpan) }
                }
            }
            return columns
        }
        let minima = measuredColumns(.zero, startingWith: Array(repeating: minimum, count: table.columnCount))
        var columns = measuredColumns(.unspecified, startingWith: minima)
        let natural = columns.reduce(0, +), base = minima.reduce(0, +)
        if natural <= width {
            columns = columns.map { $0 * width / natural }
        } else if natural > base {
            let fraction = max(0, width - base) / (natural - base)
            columns = zip(minima, columns).map { $0 + ($1 - $0) * fraction }
        }
        let x = columns.reduce(into: [CGFloat.zero]) { $0.append($0.last! + $1) }
        for index in table.cells.indices.sorted(by: { table.cells[$0].rowSpan < table.cells[$1].rowSpan }) {
            let cell = table.cells[index]
            let w = x[cell.column + cell.columnSpan] - x[cell.column]
            let h = subviews[index].sizeThatFits(.init(width: w, height: nil)).height
            let range = cell.row..<cell.row + cell.rowSpan
            let extra = h - rows[range].reduce(0, +)
            if extra > 0 {
                for r in range { rows[r] += extra / CGFloat(cell.rowSpan) }
            }
        }
        return Cache(columns: x, rows: rows.reduce(into: [CGFloat.zero]) { $0.append($0.last! + $1) })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        CGSize(width: cache.columns.last ?? 0, height: cache.rows.last ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (cell, view) in zip(table.cells, subviews) {
            let x = cache.columns[cell.column], y = cache.rows[cell.row]
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                       proposal: .init(width: cache.columns[cell.column + cell.columnSpan] - x,
                                       height: cache.rows[cell.row + cell.rowSpan] - y))
        }
    }
}
