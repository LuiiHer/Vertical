import CoreGraphics

struct FavoriteGridMetrics {
    static let preferredRows = 1
    static let rowChoices = 1...6
    static let inset: CGFloat = 8
    static let maximumHoverWidth: CGFloat = 260
    private static let minimumHoverWidth: CGFloat = 184
    private static let referenceTileWidth: CGFloat = 54
    private static let expandedGap: CGFloat = 8

    static func hoverWidth(for requestedColumns: Int) -> CGFloat {
        let columns = min(5, max(1, requestedColumns == 0 ? 3 : requestedColumns))
        let width = CGFloat(columns) * referenceTileWidth + CGFloat(columns - 1) * expandedGap + inset * 2
        return min(maximumHoverWidth, max(minimumHoverWidth, width))
    }

    /// Computes a constrained viewport rect when a hover-expanded rail clips or overshoots
    /// the window, returning `nil` while the clip is narrower only due to pre-layout/animation
    /// or when the full rail fits symmetrically.
    static func resolvedHoverViewport(
        railWidth: CGFloat,
        edgeInset: CGFloat,
        onRight: Bool,
        windowBoundsInClip: CGRect,
        clipBounds: CGRect,
        contentWidth: CGFloat
    ) -> CGRect? {
        let fitsInWindow = contentWidth >= railWidth + edgeInset - 0.5
        if fitsInWindow && clipBounds.width < railWidth - 0.5 {
            return nil
        }
        let center = onRight ? windowBoundsInClip.maxX - edgeInset - railWidth / 2
            : windowBoundsInClip.minX + edgeInset + railWidth / 2
        let halfWidth = min(railWidth / 2, center - clipBounds.minX, clipBounds.maxX - center)
        guard halfWidth > 0.5 else { return nil }
        let rawViewport = CGRect(x: center - halfWidth - clipBounds.minX, y: 0,
                                 width: halfWidth * 2, height: 0)
        let fullRail = abs(rawViewport.width - railWidth) <= 0.5 && abs(rawViewport.minX) <= 0.5
        return fullRail ? nil : rawViewport
    }

    let width: CGFloat
    let compact: Bool
    let requestedColumns: Int
    var hoverLayout = false

    var gap: CGFloat { compact ? 4 : Self.expandedGap }
    var availableWidth: CGFloat { max(1, width - Self.inset * 2) }
    var columnLimit: Int {
        compact ? 1 : max(1, min(5, Int((availableWidth + gap) / (42 + gap))))
    }
    var columns: Int {
        min(columnLimit, max(1, requestedColumns == 0 ? 3 : requestedColumns))
    }
    var tileWidth: CGFloat {
        let distributed = floor((availableWidth - CGFloat(columns - 1) * gap) / CGFloat(columns))
        let maximum = hoverLayout ? 64 : Self.referenceTileWidth
        return compact ? availableWidth : min(maximum, distributed)
    }
    var gridWidth: CGFloat { CGFloat(columns) * (tileWidth + gap) - gap }
    var tileHeight: CGFloat { compact ? 34 : min(46, max(36, (tileWidth * 41 / Self.referenceTileWidth).rounded())) }

    func faviconSize(railIconSize: CGFloat) -> CGFloat {
        if compact { return min(24, railIconSize + 1) }
        return min(20, floor(min(tileWidth, tileHeight) * 0.50))
    }

    func rows(for itemCount: Int) -> Int { (itemCount + columns - 1) / columns }

    func insertionIndex(at point: CGPoint, in block: CGRect, itemCount: Int, topInset: CGFloat, insertingNewItem: Bool) -> Int {
        let left = block.midX - gridWidth / 2
        let stride = tileWidth + gap
        let offset = insertingNewItem ? stride / 2 : gap / 2
        let lastColumn = insertingNewItem ? columns : columns - 1
        let column = min(lastColumn, max(0, Int(floor((point.x - left + offset) / stride))))
        let row = max(0, Int(floor((point.y - block.minY - topInset + gap / 2) / (tileHeight + gap))))
        return min(itemCount, row * columns + column)
    }
}
