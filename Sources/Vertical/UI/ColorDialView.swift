import SwiftUI
import AppKit

struct DialColor {
    var hue: Double
    var saturation: Double
    var brightness: Double

    init?(hex: String) {
        let raw = hex.trimmingCharacters(in: .whitespacesAndNewlines).trimmingPrefix("#")
        guard raw.count == 6, let rgb = UInt32(raw, radix: 16) else { return nil }
        let color = NSColor(srgbRed: Double((rgb >> 16) & 255) / 255,
                            green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
        hue = color.hueComponent * 360
        saturation = color.saturationComponent
        brightness = color.brightnessComponent
    }

    private var channels: [Double] {
        [5.0, 3, 1].map { offset in
            let position = (offset + hue / 60).truncatingRemainder(dividingBy: 6)
            return brightness * (1 - saturation * max(0, min(position, 4 - position, 1)))
        }
    }

    var hex: String {
        channels.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined().withHash
    }

    var color: Color {
        let rgb = channels
        return Color(.sRGB, red: rgb[0], green: rgb[1], blue: rgb[2])
    }

    static func angle(x: Double, y: Double) -> Double {
        (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}

private extension String {
    var withHash: String { "#" + self }
}

struct ColorDialView: View {
    let hex: String
    let onChange: (String) -> Void
    var stops: [String] = []
    var intensity: Double = 0.55
    var translucency: Double = 0.76
    var direction: String = "topToBottom"
    var grainAmount: Double = 0
    var positions: [Double] = []
    var onNodesChange: (([String], [Double]) -> Void)? = nil
    var onIntensityChange: ((Double) -> Void)? = nil
    var onTranslucencyChange: ((Double) -> Void)? = nil
    var onDirectionChange: ((String) -> Void)? = nil
    var onGrainChange: ((Double) -> Void)? = nil
    var onReset: (() -> Void)? = nil

    @State private var selection: DialColor
    @State private var hexInput: String
    @State private var activeStopIndex: Int = 0
    @FocusState private var editingHex: Bool

    private static let presets: [(String, String)] = [
        (tr("Cobalto"), "#3B82F6"),
        (tr("Violeta"), "#7C3AED"),
        (tr("Esmeralda"), "#10B981"),
        (tr("Ámbar"), "#F59E0B"),
        (tr("Rosa"), "#EC4899"),
        (tr("Cian"), "#06B6D4"),
        (tr("Grafito"), "#475569")
    ]

    init(
        hex: String,
        onChange: @escaping (String) -> Void,
        stops: [String] = [],
        intensity: Double = 0.55,
        translucency: Double = 0.76,
        direction: String = "topToBottom",
        grainAmount: Double = 0,
        positions: [Double] = [],
        onNodesChange: (([String], [Double]) -> Void)? = nil,
        onIntensityChange: ((Double) -> Void)? = nil,
        onTranslucencyChange: ((Double) -> Void)? = nil,
        onDirectionChange: ((String) -> Void)? = nil,
        onGrainChange: ((Double) -> Void)? = nil,
        onReset: (() -> Void)? = nil
    ) {
        self.hex = hex
        self.onChange = onChange
        self.stops = stops
        self.intensity = intensity
        self.translucency = translucency
        self.direction = direction
        self.grainAmount = grainAmount
        self.positions = positions
        self.onNodesChange = onNodesChange
        self.onIntensityChange = onIntensityChange
        self.onTranslucencyChange = onTranslucencyChange
        self.onDirectionChange = onDirectionChange
        self.onGrainChange = onGrainChange
        self.onReset = onReset
        let initialHex = stops.first ?? hex
        let initial = DialColor(hex: initialHex) ?? DialColor(hex: "#3B82F6")!
        _selection = State(initialValue: initial)
        _hexInput = State(initialValue: initial.hex)
    }

    private var effectiveStops: [String] {
        stops.isEmpty ? [hex] : Array(stops.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                GeometryReader { geometry in
                    let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    let radius = center.x - 9
                    let angle = selection.hue * .pi / 180
                    ZStack {
                        Circle().strokeBorder(AngularGradient(colors: hueStops, center: .center), lineWidth: 18)
                        Circle().fill(selection.color).frame(width: 57, height: 57)
                        Circle().fill(.white)
                            .overlay(Circle().strokeBorder(.black.opacity(0.4)))
                            .frame(width: 16, height: 16)
                            .position(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                    }
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let x = drag.location.x - center.x
                        let y = drag.location.y - center.y
                        guard hypot(x, y) > 8 else { return }
                        selection.hue = DialColor.angle(x: x, y: y)
                        publish()
                    })
                }
                .frame(width: 94, height: 94)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    Slider(value: component(\.hue), in: 0...359.999) { Text(tr("Matiz")) }
                    Slider(value: component(\.saturation), in: 0...1) { Text(tr("Saturación")) }
                    Slider(value: component(\.brightness), in: 0...1) { Text(tr("Brillo")) }
                    HStack(spacing: 8) {
                        TextField("HEX", text: $hexInput)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($editingHex)
                            .frame(width: 90)
                            .onSubmit { commitHex() }
                            .onChange(of: editingHex) { if !editingHex { commitHex() } }
                        if let onReset {
                            Button(tr("Restablecer"), action: onReset)
                                .font(.system(size: 11))
                        }
                    }
                }
                .frame(maxWidth: 250)
            }

            // Presets
            HStack(spacing: 8) {
                Text(tr("Presets"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(Self.presets, id: \.1) { name, presetHex in
                    Button {
                        if let c = DialColor(hex: presetHex) {
                            selection = c
                            publish()
                        }
                    } label: {
                        Circle()
                            .fill(Color(hex: presetHex) ?? .blue)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(selection.hex == presetHex ? Color.primary : Color.primary.opacity(0.2), lineWidth: selection.hex == presetHex ? 2 : 0.75))
                    }
                    .buttonStyle(.plain)
                    .help(name)
                    .accessibilityLabel(tr("Preset: %@", name))
                }
            }

            if let onNodesChange {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        nodeField
                        Button {
                            let anchors = ([0, 1] + locations).sorted()
                            let widest = zip(anchors, anchors.dropFirst()).max { $0.1 - $0.0 < $1.1 - $1.0 }
                            let position = widest.map { ($0.0 + $0.1) / 2 } ?? 0.5
                            activeStopIndex = effectiveStops.count
                            onNodesChange(effectiveStops + [selection.hex], locations + [position])
                        } label: {
                            Image(systemName: "plus.circle")
                        }
                        .buttonStyle(.plain)
                        .disabled(effectiveStops.count == 3)
                        .help(tr("Añadir color al gradiente"))
                        .accessibilityLabel(tr("Añadir color al gradiente"))

                        Button {
                            guard effectiveStops.count > 1 else { return }
                            let index = min(activeStopIndex, effectiveStops.count - 1)
                            var colors = effectiveStops
                            var updatedPositions = locations
                            colors.remove(at: index)
                            updatedPositions.remove(at: index)
                            activeStopIndex = min(index, colors.count - 1)
                            loadSelection(colors[activeStopIndex])
                            onNodesChange(colors, updatedPositions)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .disabled(effectiveStops.count == 1)
                        .help(tr("Quitar color seleccionado"))
                        .accessibilityLabel(tr("Quitar color seleccionado"))
                    }

                    if effectiveStops.count > 1, let onDirectionChange {
                        SettingsSegmentedControl(
                            label: tr("Dirección"),
                            selection: Binding(
                                get: { direction },
                                set: { onDirectionChange($0) }
                            ),
                            options: [
                                ("topToBottom", "Vertical"),
                                ("leftToRight", "Horizontal"),
                                ("diagonal", "Diagonal"),
                                ("radial", "Radial")
                            ],
                            compact: true
                        )
                        .frame(maxWidth: 320)
                    }
                }
            }

            if let onIntensityChange, let onTranslucencyChange, let onGrainChange {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Slider(value: Binding(get: { intensity }, set: onIntensityChange), in: 0.15...1) {
                            Text(tr("Intensidad"))
                        }
                        .background(alignment: .bottom) {
                            TintWave().stroke(.secondary.opacity(0.24), lineWidth: 1)
                                .frame(height: 6).padding(.horizontal, 6).allowsHitTesting(false)
                        }
                        .help(tr("Intensidad del tinte"))
                        Slider(value: Binding(get: { translucency }, set: onTranslucencyChange), in: 0...1) {
                            Text(tr("Transparencia"))
                        }
                        .help(tr("Transparencia"))
                    }
                    GrainDial(amount: grainAmount, onChange: onGrainChange)
                }
            }
        }
        .onChange(of: effectiveStops) {
            activeStopIndex = min(activeStopIndex, effectiveStops.count - 1)
            loadSelection(effectiveStops[activeStopIndex])
        }
    }

    private var locations: [Double] {
        if positions.count == effectiveStops.count { return positions }
        let intervals = max(1, effectiveStops.count - 1)
        return effectiveStops.indices.map { Double($0) / Double(intervals) }
    }

    private var nodeField: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 10
            let span = max(1, geometry.size.width - 2 * inset)
            let colors = effectiveStops.map { Color(hex: $0) ?? .blue }
            let gradient = Gradient(stops: zip(colors, locations).map { .init(color: $0, location: $1) }
                .sorted { $0.location < $1.location })
            ZStack(alignment: .leading) {
                Capsule().fill(colors.count == 1 ? AnyShapeStyle(colors[0]) :
                    AnyShapeStyle(LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)))
                    .frame(height: 14)
                ForEach(effectiveStops.indices, id: \.self) { index in
                    Button {
                        selectNode(index)
                    } label: {
                        Circle().fill(colors[index])
                            .overlay(Circle().strokeBorder(index == activeStopIndex ? Color.primary : .secondary, lineWidth: 2))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .position(x: inset + locations[index] * span, y: geometry.size.height / 2)
                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("themeNodes"))
                        .onChanged { drag in
                            if activeStopIndex != index { selectNode(index) }
                            moveNode(index, to: (drag.location.x - inset) / span)
                        })
                    .help(tr("Posición del color"))
                    .accessibilityLabel(tr("Color %d", index + 1))
                    .accessibilityValue(locations[index].formatted(.percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: moveNode(index, to: locations[index] + 0.05)
                        case .decrement: moveNode(index, to: locations[index] - 0.05)
                        @unknown default: break
                        }
                    }
                    .onMoveCommand { direction in
                        if direction == .left { moveNode(index, to: locations[index] - 0.05) }
                        if direction == .right { moveNode(index, to: locations[index] + 0.05) }
                    }
                }
            }
            .coordinateSpace(name: "themeNodes")
        }
        .frame(height: 24)
    }

    private func selectNode(_ index: Int) {
        activeStopIndex = index
        loadSelection(effectiveStops[index])
    }

    private func loadSelection(_ hex: String) {
        guard let color = DialColor(hex: hex), color.hex != selection.hex else { return }
        selection = color
        if !editingHex { hexInput = color.hex }
    }

    private func moveNode(_ index: Int, to location: Double) {
        var updated = locations
        let value = (min(1, max(0, location)) * 100).rounded() / 100
        guard value != updated[index] else { return }
        updated[index] = value
        onNodesChange?(effectiveStops, updated)
    }

    private var hueStops: [Color] {
        ["#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF", "#FF00FF", "#FF0000"]
            .compactMap { DialColor(hex: $0)?.color }
    }

    private func component(_ key: WritableKeyPath<DialColor, Double>) -> Binding<Double> {
        Binding(get: { selection[keyPath: key] }, set: {
            selection[keyPath: key] = $0
            publish()
        })
    }

    private func publish() {
        let value = selection.hex
        if !editingHex { hexInput = value }
        if let onNodesChange {
            var updated = effectiveStops
            let index = min(activeStopIndex, updated.count - 1)
            guard updated[index] != value else { return }
            updated[index] = value
            onNodesChange(updated, locations)
        } else if value != hex {
            onChange(value)
        }
    }

    private func commitHex() {
        if let color = DialColor(hex: hexInput) {
            selection = color
            publish()
        }
        hexInput = selection.hex
    }
}

private struct TintWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
                      control1: CGPoint(x: rect.width / 3, y: rect.maxY),
                      control2: CGPoint(x: rect.width * 2 / 3, y: rect.minY))
        return path
    }
}

private struct GrainDial: View {
    let amount: Double
    let onChange: (Double) -> Void

    private func setAmount(_ value: Double) {
        let next = (min(1, max(0, value)) * 100).rounded() / 100
        if next != amount { onChange(next) }
    }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(.secondary.opacity(0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().trim(from: 0, to: amount * 0.75).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .rotationEffect(.degrees(135))
            .overlay {
                Text(amount.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
            }
            .frame(width: 38, height: 38)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let x = drag.location.x - 19
                let y = drag.location.y - 19
                guard hypot(x, y) > 6 else { return }
                let angle = DialColor.angle(x: x, y: y)
                let sweep = (angle + 225).truncatingRemainder(dividingBy: 360)
                setAmount(sweep <= 270 ? sweep / 270 : sweep < 315 ? 1 : 0)
            })
            .focusable()
            .onMoveCommand { direction in
                switch direction {
                case .up, .right: setAmount(amount + 0.05)
                case .down, .left: setAmount(amount - 0.05)
                @unknown default: break
                }
            }
            Text(tr("Granulado")).font(.system(size: 10))
        }
        .help(tr("Intensidad del granulado"))
        .accessibilityRepresentation {
            Slider(value: Binding(get: { amount }, set: setAmount), in: 0...1, step: 0.05) {
                Text(tr("Intensidad del granulado"))
            }
        }
    }
}
