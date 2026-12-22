import SwiftUI

struct SpatialThemeGradient: View {
    let colors: [Color]
    let points: [UnitPoint]

    var body: some View {
        GeometryReader { proxy in
            let radius = max(proxy.size.width, proxy.size.height) * 0.72
            ZStack {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(colors.indices, id: \.self) { index in
                    RadialGradient(colors: [colors[index], colors[index].opacity(0)],
                                   center: points[index], startRadius: 0, endRadius: radius)
                }
            }
        }
    }
}

struct SpatialThemeDial: View {
    let state: BrowserState
    let onPreference: (String, String) -> Void
    @State private var selected = 0
    @State private var dragOrigin: UnitPoint?
    @State private var dragColor: DialColor?
    @State private var advanced = false
    @State private var hexDraft = ""

    private var stops: [String] { state.chromeGradientStops }
    private var colors: [Color] { stops.map { Color(hex: $0) ?? .blue } }
    private var index: Int { min(selected, stops.count - 1) }
    private var points: [UnitPoint] {
        let x = state.chromeGradientPositions
        let y = state.chromeGradientVerticalPositions
        return stops.indices.map { index in
            let location = x.count == stops.count ? x[index] : Double(index) / Double(max(1, stops.count - 1))
            if y.count == stops.count { return UnitPoint(x: location, y: y[index]) }
            if stops.count == 1 { return .center }
            switch state.chromeGradientDirection {
            case "leftToRight": return UnitPoint(x: location, y: 0.5)
            case "diagonal", "radial": return UnitPoint(x: location, y: location)
            default: return UnitPoint(x: 0.28 + 0.44 * Double(index) / Double(stops.count - 1), y: location)
            }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                appearance("system", "sparkles", tr("Sistema"))
                appearance("light", "sun.max", tr("Claro"))
                appearanceSwatch("softWhite", Color(hex: SpatialThemeSwatches.softWhiteHex)!, tr("Blanco suave"))
                appearance("dark", "moon", tr("Oscuro"))
                appearanceSwatch("pureBlack", Color.black, tr("Negro puro"))
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Button {
                    hexDraft = stops[index]
                    advanced.toggle()
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(tr("Ajustes del tema"))
                .accessibilityLabel(tr("Ajustes del tema"))
                .popover(isPresented: $advanced, arrowEdge: .trailing) { advancedControls }
            }

            field
                .frame(height: 184)
                .accessibilityHint(tr("Arrastra para mover y matizar el color. Usa Opción para mover sin cambiar el tono."))

            HStack(spacing: 30) {
                action("minus", tr("Quitar color seleccionado"), disabled: stops.count <= 1) {
                    var remaining = stops
                    var locations = points
                    remaining.remove(at: index)
                    locations.remove(at: index)
                    selected = min(index, remaining.count - 1)
                    publish(remaining, locations)
                }
                action("plus", tr("Añadir color al gradiente"), disabled: stops.count >= 3) {
                    let candidates = [UnitPoint(x: 0.22, y: 0.25), UnitPoint(x: 0.75, y: 0.3),
                                      UnitPoint(x: 0.49, y: 0.78)]
                    func distance(_ point: UnitPoint) -> Double {
                        points.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? 0
                    }
                    let point = candidates.max { distance($0) < distance($1) } ?? .center
                    selected = stops.count
                    publish(stops + [SpatialThemeSwatches.colors[stops.count * 3]], points + [point])
                }
            }

            SpatialThemeSwatches(
                selection: stops[index],
                activeColorScheme: state.preferences[AppearanceMode.preference],
                onSelect: selectPastelSwatch,
                onSelectAppearance: { mode in onPreference(AppearanceMode.preference, mode) }
            )

            HStack(spacing: 18) {
                surfaceControl
                grainControl
            }
            .padding(.top, 3)
        }
        .onChange(of: state.activeSpaceId) { selected = 0 }
    }

    @Environment(\.colorScheme) private var colorScheme

    private func appearance(_ value: String, _ symbol: String, _ label: String) -> some View {
        let active = state.preferences["colorScheme"] == value
        return Button { onPreference("colorScheme", value) } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? Color.primary : .secondary)
                .frame(width: 30, height: 28)
                .background(.primary.opacity(active ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func appearanceSwatch(_ value: String, _ fill: Color, _ label: String) -> some View {
        let active = state.preferences["colorScheme"] == value
        let ringColor = colorScheme == .dark ? Color.white.opacity(0.45) : Color.black.opacity(0.32)
        return Button { onPreference("colorScheme", value) } label: {
            Circle()
                .fill(fill)
                .frame(width: 15, height: 15)
                .overlay(Circle().strokeBorder(ringColor, lineWidth: 1))
                .frame(width: 30, height: 28)
                .background(.primary.opacity(active ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func action(_ symbol: String, _ label: String, disabled: Bool,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var field: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 14
            let width = max(1, proxy.size.width - 2 * inset)
            let height = max(1, proxy.size.height - 2 * inset)
            ZStack {
                if colors.count > 1 {
                    SpatialThemeGradient(colors: colors, points: points).opacity(0.17)
                } else {
                    colors[0].opacity(0.17)
                }
                LinearGradient(colors: [.cyan, .purple, .pink, .orange, .green],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .mask(ThemeDotField())
                    .opacity(0.46)
                ForEach(stops.indices, id: \.self) { node in
                    let point = points[node]
                    Button { selected = node } label: {
                        Circle().fill(colors[node])
                            .overlay(Circle().strokeBorder(.white.opacity(node == index ? 0.96 : 0.63),
                                                            lineWidth: node == index ? 2.8 : 1.8))
                            .frame(width: node == index ? 25 : 21, height: node == index ? 25 : 21)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .zIndex(node == index ? 1 : 0)
                    .position(x: inset + point.x * width, y: inset + point.y * height)
                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("spatialTheme"))
                        .onChanged { drag in
                            if dragOrigin == nil {
                                selected = node
                                dragOrigin = point
                                dragColor = DialColor(hex: stops[node])
                            }
                            guard let start = dragOrigin else { return }
                            let next = UnitPoint(x: unit(start.x + drag.translation.width / width),
                                                 y: unit(start.y + drag.translation.height / height))
                            var color = dragColor
                            if !NSEvent.modifierFlags.contains(.option), var adjusted = color {
                                adjusted.hue = (adjusted.hue + (next.x - start.x) * 360 + 360)
                                    .truncatingRemainder(dividingBy: 360)
                                adjusted.saturation = unit(adjusted.saturation + (next.y - start.y))
                                color = adjusted
                            }
                            move(node, to: next, color: color?.hex)
                        }
                        .onEnded { _ in dragOrigin = nil; dragColor = nil })
                    .accessibilityLabel(tr("Color %d", node + 1))
                    .accessibilityValue("\(stops[node]), X \(percent(point.x)), Y \(percent(point.y))")
                    .accessibilityAddTraits(node == index ? .isSelected : [])
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: adjust(node, x: 0.05)
                        case .decrement: adjust(node, x: -0.05)
                        @unknown default: break
                        }
                    }
                    .accessibilityAction(named: Text(tr("Subir punto"))) { adjust(node, y: -0.05) }
                    .accessibilityAction(named: Text(tr("Bajar punto"))) { adjust(node, y: 0.05) }
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: adjust(node, x: -0.05)
                        case .right: adjust(node, x: 0.05)
                        case .up: adjust(node, y: -0.05)
                        case .down: adjust(node, y: 0.05)
                        @unknown default: break
                        }
                    }
                }
            }
            .coordinateSpace(name: "spatialTheme")
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var surfaceAmount: Double {
        (state.chromeIntensity + 1 - state.chromeTranslucency) / 2
    }

    private var surfaceControl: some View {
        GeometryReader { proxy in
            let pad: CGFloat = 8
            let width = max(1, proxy.size.width - pad * 2)
            let thumbX = pad + unit(surfaceAmount) * width
            let waveStyle = StrokeStyle(lineWidth: 3.0, lineCap: .round, lineJoin: .round)
            ZStack(alignment: .leading) {
                ThemeWave()
                    .stroke(.primary.opacity(0.24), style: waveStyle)
                    .frame(height: 20)
                    .padding(.horizontal, pad)
                ThemeWave()
                    .stroke(.primary.opacity(0.92), style: waveStyle)
                    .frame(height: 20)
                    .padding(.horizontal, pad)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: max(0, thumbX))
                    }
                Capsule()
                    .fill(LinearGradient(colors: [.white, Color(white: 0.90)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(.black.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.24), radius: 2.5, y: 1.5)
                    .frame(width: 11, height: 26)
                    .position(x: thumbX, y: proxy.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                setAmount("chromeSurfaceMix", (drag.location.x - pad) / width)
            })
        }
        .frame(height: 36)
        .help(tr("Más tinte, menos transparencia"))
        .focusable()
        .onMoveCommand { direction in
            if direction == .right { setAmount("chromeSurfaceMix", surfaceAmount + 0.05) }
            if direction == .left { setAmount("chromeSurfaceMix", surfaceAmount - 0.05) }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Más tinte, menos transparencia"))
        .accessibilityValue(percent(surfaceAmount))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setAmount("chromeSurfaceMix", surfaceAmount + 0.05)
            case .decrement: setAmount("chromeSurfaceMix", surfaceAmount - 0.05)
            @unknown default: break
            }
        }
    }

    private var grainControl: some View {
        let amount = state.chromeGrainAmount
        return ZStack {
            Circle().strokeBorder(.primary.opacity(0.15)).padding(8)
            GrainTicks().stroke(.primary.opacity(0.44), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            Circle().fill(.primary).frame(width: 5, height: 5)
                .offset(x: 19)
                .rotationEffect(.degrees(135 + amount * 270))
            Text(percent(amount)).font(.system(size: 9, weight: .medium).monospacedDigit())
        }
        .frame(width: 49, height: 49)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            let x = drag.location.x - 24.5
            let y = drag.location.y - 24.5
            guard hypot(x, y) > 8 else { return }
            let sweep = (DialColor.angle(x: x, y: y) + 225).truncatingRemainder(dividingBy: 360)
            setAmount("chromeGrainAmount", sweep <= 270 ? sweep / 270 : sweep < 315 ? 1 : 0)
        })
        .help(tr("Intensidad del granulado"))
        .focusable()
        .onMoveCommand { direction in
            if direction == .right || direction == .up { setAmount("chromeGrainAmount", amount + 0.05) }
            if direction == .left || direction == .down { setAmount("chromeGrainAmount", amount - 0.05) }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Intensidad del granulado"))
        .accessibilityValue(percent(amount))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setAmount("chromeGrainAmount", amount + 0.05)
            case .decrement: setAmount("chromeGrainAmount", amount - 0.05)
            @unknown default: break
            }
        }
    }

    private var advancedControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker(tr("Aplicar tema"), selection: Binding(
                get: { state.preferences["spaceThemeMode"] ?? "per-space" },
                set: { onPreference("spaceThemeMode", $0) })) {
                Text(tr("Por espacio")).tag("per-space")
                Text(tr("Global")).tag("global")
            }
            Button(tr("Por horario")) { onPreference("colorScheme", "scheduled") }
            HStack {
                TextField("HEX", text: $hexDraft).font(.system(.body, design: .monospaced))
                    .onSubmit { setColor(hexDraft) }
                Button(tr("Aplicar")) { setColor(hexDraft) }
            }
            Slider(value: Binding(get: { state.chromeIntensity }, set: { setAmount("chromeIntensity", $0) }),
                   in: 0...1) { Text(tr("Intensidad")) }
            Slider(value: Binding(get: { state.chromeTranslucency }, set: { setAmount("chromeTranslucency", $0) }),
                   in: 0...1) { Text(tr("Transparencia")) }
            Button(tr("Restablecer")) { onPreference("chromeStyleReset", "true"); hexDraft = state.colorDialHex }
        }
        .padding(12)
        .frame(width: 240)
    }

    private func unit(_ number: Double) -> Double { min(1, max(0, number)) }
    private func rounded(_ number: Double) -> Double { (unit(number) * 100).rounded() / 100 }
    private func percent(_ number: Double) -> String { unit(number).formatted(.percent.precision(.fractionLength(0))) }
    private func setAmount(_ key: String, _ value: Double) {
        let amount = rounded(value)
        let current: Double
        switch key {
        case "chromeGrainAmount": current = state.chromeGrainAmount
        case "chromeIntensity": current = state.chromeIntensity
        case "chromeTranslucency": current = state.chromeTranslucency
        default: current = surfaceAmount
        }
        if amount != rounded(current) { onPreference(key, String(amount)) }
    }

    private func selectPastelSwatch(_ raw: String) {
        setColor(raw)
        switch state.preferences[AppearanceMode.preference] {
        case AppearanceMode.softWhite.rawValue:
            onPreference(AppearanceMode.preference, AppearanceMode.light.rawValue)
        case AppearanceMode.pureBlack.rawValue:
            onPreference(AppearanceMode.preference, AppearanceMode.dark.rawValue)
        default:
            break
        }
    }

    private func setColor(_ raw: String) {
        guard let color = DialColor(hex: raw) else { return }
        hexDraft = color.hex
        move(index, to: points[index], color: color.hex)
    }

    private func adjust(_ node: Int, x: Double = 0, y: Double = 0) {
        selected = node
        let point = points[node]
        move(node, to: UnitPoint(x: unit(point.x + x), y: unit(point.y + y)))
    }

    private func move(_ node: Int, to point: UnitPoint, color: String? = nil) {
        var locations = points
        var edited = stops
        let next = UnitPoint(x: rounded(point.x), y: rounded(point.y))
        if let color { edited[node] = color }
        guard next != locations[node] || edited != stops else { return }
        locations[node] = next
        publish(edited, locations)
    }

    private func publish(_ colors: [String], _ positions: [UnitPoint]) {
        let encoded = zip(colors, positions).map { hex, point in "\(hex)@\(point.x)@\(point.y)" }
        onPreference("chromeGradientNodes", encoded.joined(separator: ","))
    }
}

private struct ThemeDotField: Shape {
    private static let dots: Path = {
        var path = Path()
        for row in 0..<15 {
            for col in 0..<25 {
                let x = CGFloat(6 + col * 12)
                let y = CGFloat(5 + row * 12)
                path.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
            }
        }
        return path
    }()

    func path(in rect: CGRect) -> Path {
        Self.dots.applying(CGAffineTransform(scaleX: rect.width / 300, y: rect.height / 180))
    }
}

private struct ThemeWave: Shape {
    private static let normalized: Path = {
        var path = Path()
        let steps = 200
        let cycles = 9.5
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let y = 0.5 - 0.5 * sin(t * cycles * 2.0 * .pi)
            let point = CGPoint(x: t, y: y)
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }()

    func path(in rect: CGRect) -> Path {
        let waveHeight = min(rect.height - 4, 12.0)
        let yOffset = rect.midY - waveHeight * 0.5
        return Self.normalized.applying(
            CGAffineTransform(translationX: rect.minX, y: yOffset)
                .scaledBy(x: max(1, rect.width), y: max(1, waveHeight))
        )
    }
}

private struct GrainTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for tick in 0...18 {
            let angle = Double(135 + tick * 15) * .pi / 180
            func point(_ radius: Double) -> CGPoint {
                CGPoint(x: rect.midX + cos(angle) * radius, y: rect.midY + sin(angle) * radius)
            }
            path.move(to: point(rect.width / 2 - 2))
            path.addLine(to: point(rect.width / 2 - 4))
        }
        return path
    }
}

struct SpatialThemeSwatches: View {
    let selection: String
    var activeColorScheme: String? = nil
    let onSelect: (String) -> Void
    var onSelectAppearance: ((String) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    static let softWhiteHex = "#F6F6F4"
    static let pureBlackHex = "#000000"
    static let colors = ["#ECA5AF", "#EAC29B", "#E4D986", "#ADD29B", "#8BC9B9",
                         "#91BADB", "#AAA8D5", "#D0A3D2", "#E2A3C0"]

    private var isPureSurfaceActive: Bool {
        activeColorScheme == AppearanceMode.softWhite.rawValue
            || activeColorScheme == AppearanceMode.pureBlack.rawValue
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.colors, id: \.self) { hex in
                let isSelected = !isPureSurfaceActive && selection.caseInsensitiveCompare(hex) == .orderedSame
                Button { onSelect(hex) } label: {
                    Circle().fill(Color(hex: hex) ?? .clear).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.primary.opacity(isSelected ? 0.85 : 0.16), lineWidth: isSelected ? 1.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Preset: %@", hex))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(hex)
            }

            if let onSelectAppearance {
                surfaceSwatch(
                    hex: Self.softWhiteHex,
                    fill: Color(hex: Self.softWhiteHex)!,
                    selected: activeColorScheme == AppearanceMode.softWhite.rawValue,
                    label: tr("Blanco suave"),
                    helpText: tr("Blanco suave (%@)", Self.softWhiteHex)
                ) {
                    onSelectAppearance(AppearanceMode.softWhite.rawValue)
                }

                surfaceSwatch(
                    hex: Self.pureBlackHex,
                    fill: Color.black,
                    selected: activeColorScheme == AppearanceMode.pureBlack.rawValue,
                    label: tr("Negro puro"),
                    helpText: tr("Negro puro (%@)", Self.pureBlackHex)
                ) {
                    onSelectAppearance(AppearanceMode.pureBlack.rawValue)
                }
            }
        }
    }

    private func surfaceSwatch(
        hex: String,
        fill: Color,
        selected: Bool,
        label: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        let baseRing = colorScheme == .dark ? Color.white.opacity(0.38) : Color.black.opacity(0.28)
        return Button(action: action) {
            Circle()
                .fill(fill)
                .frame(width: 20, height: 20)
                .overlay(
                    Circle()
                        .strokeBorder(selected ? Color.accentColor : baseRing, lineWidth: selected ? 2 : 1.25)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(helpText)
    }
}
