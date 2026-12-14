import SwiftUI

enum ChromeLayout: String, CaseIterable {
    case normal, clear, clearFavicons, clearFloatingRail, clearFixed

    var title: String {
        switch self {
        case .normal: return tr("Normal")
        case .clear: return tr("Clear")
        case .clearFavicons: return tr("Clear con favicons")
        case .clearFloatingRail: return tr("Floating Rail")
        case .clearFixed: return tr("Clear con lateral fija")
        }
    }

    var isClear: Bool { self != .normal }
    var usesFaviconRail: Bool { self == .clearFavicons || self == .clearFloatingRail }

    static func railWidth(_ preference: String?) -> CGFloat {
        preference == "96" ? 96 : 84
    }

    static func railIconSize(_ preference: String?) -> CGFloat {
        if let preference, let val = Double(preference), (12...24).contains(val) {
            return CGFloat(val.rounded())
        }
        return 21
    }

    static func fixedWidth(_ preferred: CGFloat, windowWidth: CGFloat) -> CGFloat {
        min(max(190, preferred), max(190, windowWidth * 0.40))
    }
}

struct ChromeLayoutPicker: View {
    let selection: ChromeLayout
    let palette: ChromePalette
    let sidebarOnRight: Bool
    let normalSidebarMode: String
    let onSelect: (ChromeLayout) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                previews
            }
            .frame(minWidth: 560)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: 2),
                      spacing: 12) {
                previews
            }
        }
        .frame(maxWidth: 580, alignment: .leading)
    }

    private var previews: some View {
        ForEach(ChromeLayout.allCases, id: \.self) { layout in
            Button { onSelect(layout) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: sidebarOnRight && layout != .clearFavicons ? .trailing : .leading) {
                        VStack(spacing: 2) {
                            if !layout.isClear { Rectangle().fill(palette.control).frame(height: 6) }
                            HStack(spacing: 2) {
                                if !sidebarOnRight || layout == .clearFavicons {
                                    if layout != .clearFloatingRail { sidebar(for: layout) }
                                }
                                RoundedRectangle(cornerRadius: 3).fill(palette.surface)
                                if sidebarOnRight && layout != .clearFavicons {
                                    if layout != .clearFloatingRail { sidebar(for: layout) }
                                }
                            }
                        }
                        if layout == .clearFloatingRail {
                            VStack(spacing: 3) {
                                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 1.5).frame(width: 4, height: 4) }
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 4)
                            .foregroundStyle(palette.secondary)
                            .frame(width: 10)
                            .background(palette.control, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(palette.border))
                            .padding(3)
                        }
                    }
                    .padding(3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .background(palette.canvas, in: RoundedRectangle(cornerRadius: 5))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(selection == layout ? palette.accent : palette.border)
                    }
                    .accessibilityHidden(true)
                    Text(layout.title).font(.system(size: 12, weight: selection == layout ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(LiquidGlassInteractiveButtonStyle())
            .accessibilityAddTraits(selection == layout ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func sidebar(for layout: ChromeLayout) -> some View {
        if layout == .clearFavicons {
            VStack(spacing: 3) {
                HStack(spacing: 1) {
                    ForEach(0..<3) { _ in Circle().frame(width: 2, height: 2) }
                }
                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 1).frame(width: 4, height: 4) }
                Spacer(minLength: 0)
            }
            .padding(.top, 3)
            .foregroundStyle(palette.secondary)
            .frame(width: 10)
            .background(palette.control)
        } else if layout == .clearFixed || (layout == .normal && normalSidebarMode != "hidden") {
            Rectangle().fill(palette.control)
                .frame(width: layout == .normal && normalSidebarMode == "compact" ? 8 : 24)
        }
    }

}
