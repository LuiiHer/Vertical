import SwiftUI

/// Groups related interactive glass surfaces into a single `GlassEffectContainer` on macOS 26+
/// so adjacent controls share sampling and morphing without multiplying backdrop passes.
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat = 6
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Applies a subtle iOS-style elastic hover and press response while respecting Reduce Motion.
struct LiquidGlassInteractiveButtonStyle: ButtonStyle {
    var isHovered: Bool = false
    var hoverScale: CGFloat = 1.05
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let scale: CGFloat = reduceMotion ? 1.0 : (configuration.isPressed ? 0.93 : (isHovered ? hoverScale : 1.0))
        configuration.label
            .scaleEffect(scale)
            .animation(
                reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.68),
                value: configuration.isPressed
            )
            .animation(
                reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.70),
                value: isHovered
            )
    }
}

private struct PanelControlFillKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesPanelControlFill: Bool {
        get { self[PanelControlFillKey.self] }
        set { self[PanelControlFillKey.self] = newValue }
    }
}

/// Reusable interactive glass surface for compact chrome buttons (hovered, pressed, or active only).
struct LiquidGlassButtonBackground<S: InsettableShape>: View {
    let shape: S
    let isHovered: Bool
    let isActive: Bool
    let isPressed: Bool
    var tintColor: Color? = nil

    @Environment(\.usesPanelControlFill) private var usesPanelControlFill
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let engaged = isHovered || isActive || isPressed
        if engaged {
            if #available(macOS 26.0, *), !reduceTransparency, !usesPanelControlFill {
                Color.clear
                    .glassEffect(
                        (isActive ? Glass.regular.tint(tintColor) : Glass.regular).interactive(),
                        in: shape
                    )
                    .overlay {
                        shape.strokeBorder(
                            Color.white.opacity(isActive ? 0.34 : 0.22),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                    }
            } else {
                shape
                    .fill(Color.primary.opacity(isActive ? 0.12 : (isPressed ? 0.10 : 0.07)))
                    .overlay {
                        shape.strokeBorder(
                            Color.primary.opacity(isActive ? 0.18 : 0.10),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                    }
            }
        }
    }
}

/// The moving selection is a fill beneath the label, without a backdrop sampling layer.
struct SettingsSegmentedControl<Option: Hashable>: View {
    let label: String
    @Binding var selection: Option
    let options: [(Option, String)]
    var compact: Bool = false

    @Namespace private var selectionNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let track = RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
        let selectionShape = RoundedRectangle(cornerRadius: compact ? 5.5 : 6.5, style: .continuous)

        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let selected = selection == value
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                        selection = value
                    }
                } label: {
                    Text(title)
                        .font(.system(size: compact ? 11 : 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, compact ? 4 : 5)
                        .background {
                            if selected {
                                let pill = selectionShape
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .overlay { selectionShape.fill(Color.primary.opacity(0.045)) }
                                    .overlay { selectionShape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75) }
                                if reduceMotion {
                                    pill
                                } else {
                                    pill.matchedGeometryEffect(id: "segmentSelection", in: selectionNS)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(LiquidGlassInteractiveButtonStyle())
                .accessibilityLabel(tr("%@: %@", label, title))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2.5)
        .background(track.fill(Color.primary.opacity(reduceTransparency ? 0.08 : 0.055)))
        .overlay(track.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
    }
}
