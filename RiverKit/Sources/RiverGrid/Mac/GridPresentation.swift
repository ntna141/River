#if os(macOS)
import CoreGraphics

public enum GridPresentation: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let cardSize: CGSize
        public let topInset: CGFloat
        public let bottomInset: CGFloat
        public let edgeInset: CGFloat
        public let spacing: CGFloat

        public init(cardSize: CGSize, topInset: CGFloat, bottomInset: CGFloat, edgeInset: CGFloat, spacing: CGFloat) {
            self.cardSize = cardSize
            self.topInset = topInset
            self.bottomInset = bottomInset
            self.edgeInset = edgeInset
            self.spacing = spacing
        }

        public var height: CGFloat {
            cardSize.height + topInset + bottomInset
        }
    }

    public struct Grid: Equatable, Sendable {
        public let margin: CGFloat
        public let gap: CGFloat
        public let rowHeight: CGFloat
        public let minimumWidth: CGFloat
        public let topInset: CGFloat
        public let bottomInset: CGFloat
        public let headerHeight: CGFloat
        public let headerTopGap: CGFloat
        public let headerBottomGap: CGFloat
        public let collapsedRows: Int
        public let cardInset: CGFloat

        public static let library = Grid(
            margin: 32, gap: 18, rowHeight: 228, minimumWidth: 240, topInset: 24, bottomInset: 82,
            headerHeight: 66, headerTopGap: 14, headerBottomGap: 14, collapsedRows: 2, cardInset: 20
        )

        public static let compact = Grid(
            margin: 16, gap: 12, rowHeight: 192, minimumWidth: 168, topInset: 10, bottomInset: 76,
            headerHeight: 66, headerTopGap: 14, headerBottomGap: 14, collapsedRows: 2, cardInset: 14
        )

        public static let compactWidth: CGFloat = 700

        public func span(of entry: GridCard) -> Int {
            entry.isTall && collapsedRows > 1 ? 2 : 1
        }

        public func height(rows: Int) -> CGFloat {
            rowHeight * CGFloat(rows) + gap * CGFloat(rows - 1)
        }
    }

    case grid
    case row(Row)

    public var grid: Grid {
        .library
    }

    public func grid(in width: CGFloat) -> Grid {
        width < Grid.compactWidth ? .compact : .library
    }

    public static let notchRow = Row(
        cardSize: CGSize(width: 200, height: 158),
        topInset: 12,
        bottomInset: 10,
        edgeInset: 22,
        spacing: 12
    )

    public var row: Row? {
        if case .row(let row) = self { row } else { nil }
    }
}
#endif
