import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct WidgetDragPayload: Codable, Transferable {
    let widget: OverviewWidget
    let session: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "local.kesedar.widget-layout-drag"))
    }
}

enum WidgetDropTarget {
    case before(OverviewWidget)
    case card(OverviewWidget)
    case vacant(OverviewWidget, OverviewColumn)
    case end
}

enum WidgetPlacement {
    struct Result {
        let order: [OverviewWidget]
        let columns: [OverviewWidget: OverviewColumn]
        let rowStarts: Set<OverviewWidget>
    }

    private struct Slots {
        var full: OverviewWidget?
        var left: OverviewWidget?
        var right: OverviewWidget?
        var ordered: [OverviewWidget] { [full, left, right].compactMap { $0 } }

        mutating func replace(_ widget: OverviewWidget, with replacement: OverviewWidget?) {
            if full == widget { full = replacement }
            if left == widget { left = replacement }
            if right == widget { right = replacement }
        }
    }

    static func move(_ source: OverviewWidget, to target: WidgetDropTarget,
                     order: [OverviewWidget], sizes: [OverviewWidget: OverviewSize],
                     columns: [OverviewWidget: OverviewColumn], rowStarts: Set<OverviewWidget>,
                     compact: Bool) -> Result? {
        var rows = OverviewGrid.rows(order, sizes: sizes, columns: columns, rowStarts: rowStarts, compactEnabled: compact).map { row in
            if !row.compact { return Slots(full: row.widgets.first) }
            if row.widgets.count == 2 { return Slots(left: row.widgets[0], right: row.widgets[1]) }
            return row.alignRight ? Slots(right: row.widgets.first) : Slots(left: row.widgets.first)
        }
        guard let from = rows.firstIndex(where: { $0.ordered.contains(source) }) else { return nil }
        let isSmall = compact && OverviewGrid.size(source, sizes: sizes) == .small
        var single = Slots(full: source)
        if isSmall {
            single = rows[from].right == source ? Slots(right: source) : Slots(left: source)
        }
        func index(_ widget: OverviewWidget) -> Int? { rows.firstIndex { $0.ordered.contains(widget) } }

        switch target {
        case .card(let other):
            guard other != source, let to = index(other) else { return nil }
            let targetSmall = rows[to].full == nil
            if isSmall == targetSmall {
                if from == to {
                    let left = rows[from].left
                    rows[from].left = rows[from].right
                    rows[from].right = left
                } else {
                    rows[from].replace(source, with: other)
                    rows[to].replace(other, with: source)
                }
            } else {
                rows[from].replace(source, with: nil)
                rows.insert(single, at: to)
            }
        case .vacant(let anchor, let column):
            guard isSmall, anchor != source || from == index(anchor),
                  let to = index(anchor), rows[to].full == nil else { return nil }
            switch column {
            case .left:
                guard rows[to].left == nil else { return nil }
                rows[from].replace(source, with: nil); rows[to].left = source
            case .right:
                guard rows[to].right == nil else { return nil }
                rows[from].replace(source, with: nil); rows[to].right = source
            case .automatic: return nil
            }
        case .before(let anchor):
            guard let to = index(anchor), !(from == to && rows[from].ordered.count == 1) else { return nil }
            rows[from].replace(source, with: nil)
            rows.insert(single, at: to)
        case .end:
            guard !(from == rows.count - 1 && rows[from].ordered.count == 1) else { return nil }
            rows[from].replace(source, with: nil)
            rows.append(single)
        }

        let ordered = rows.flatMap(\.ordered)
        guard ordered.count == order.count, Set(ordered) == Set(order) else { return nil }
        if !compact {
            // In accessibility layouts all cards occupy a full row; keep their regular-width placement settings.
            return Result(order: ordered, columns: columns, rowStarts: rowStarts)
        }
        var sides: [OverviewWidget: OverviewColumn] = [:]
        var starts = Set<OverviewWidget>()
        for row in rows {
            if let first = row.ordered.first { starts.insert(first) }
            if let left = row.left { sides[left] = .left }
            if let right = row.right { sides[right] = .right }
        }
        return Result(order: ordered, columns: sides, rowStarts: starts)
    }
}
