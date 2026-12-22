import AppKit
import CoreImage
import SwiftUI

enum NewTabLogo: String, CaseIterable, Identifiable {
    static let preference = "newTabLogo"
    static let adaptivePreference = "newTabLogoAdaptive"
    static let intensityPreference = "newTabLogoAdaptiveIntensity"

    static func isAdaptiveEnabled(_ preferences: [String: String]) -> Bool {
        guard let raw = preferences[adaptivePreference] else { return true }
        return raw != "false" && raw != "0"
    }

    static func adaptiveIntensity(_ preferences: [String: String]) -> Double {
        guard let raw = preferences[intensityPreference], let val = Double(raw) else { return 0.75 }
        return min(max(val, 0), 1)
    }

    case principal, dark, crystalPurple, oceanBlue, palletePink, whistleGreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return tr("Midnight")
        case .principal: return tr("Principal")
        case .crystalPurple: return tr("Crystal Purple")
        case .oceanBlue: return tr("Ocean Blue")
        case .palletePink: return tr("Palette Pink")
        case .whistleGreen: return tr("Whistle Green")
        }
    }

    private static let images: [Self: NSImage] = Dictionary(uniqueKeysWithValues: allCases.compactMap { logo in
        guard let url = Bundle.main.url(forResource: logo.rawValue, withExtension: "png", subdirectory: "NewTabLogos"),
              let image = NSImage(contentsOf: url) else { return nil }
        return (logo, image)
    })

    static var available: [Self] { allCases.filter { images[$0] != nil } }

    static func resolve(_ preference: String?) -> Self? {
        if let preference, let logo = Self(rawValue: preference), images[logo] != nil { return logo }
        return available.first
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let adaptiveCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private static func subtleChromaTint(_ ciInput: CIImage, tintColor: NSColor, strength: Double, softLightBoost: Double = 0) -> CIImage {
        guard strength > 0.005 else { return ciInput }
        let srgb = tintColor.usingColorSpace(.sRGB) ?? tintColor
        let ciTint = CIImage(color: CIColor(red: srgb.redComponent,
                                            green: srgb.greenComponent,
                                            blue: srgb.blueComponent,
                                            alpha: 1.0)).cropped(to: ciInput.extent)
        guard let colorBlend = CIFilter(name: "CIColorBlendMode"),
              let alphaMask = CIFilter(name: "CISourceInCompositing"),
              let dissolve = CIFilter(name: "CIDissolveTransition") else {
            return ciInput
        }
        colorBlend.setValue(ciInput, forKey: kCIInputBackgroundImageKey)
        colorBlend.setValue(ciTint, forKey: kCIInputImageKey)
        guard var colored = colorBlend.outputImage else { return ciInput }

        if softLightBoost > 0.001,
           let softLight = CIFilter(name: "CISoftLightBlendMode"),
           let boostDissolve = CIFilter(name: "CIDissolveTransition") {
            softLight.setValue(colored, forKey: kCIInputBackgroundImageKey)
            softLight.setValue(ciTint, forKey: kCIInputImageKey)
            if let softOut = softLight.outputImage {
                boostDissolve.setValue(colored, forKey: kCIInputImageKey)
                boostDissolve.setValue(softOut, forKey: kCIInputTargetImageKey)
                boostDissolve.setValue(softLightBoost, forKey: kCIInputTimeKey)
                colored = boostDissolve.outputImage ?? colored
            }
        }

        alphaMask.setValue(colored, forKey: kCIInputImageKey)
        alphaMask.setValue(ciInput, forKey: kCIInputBackgroundImageKey)
        guard let maskedTinted = alphaMask.outputImage else { return ciInput }

        dissolve.setValue(ciInput, forKey: kCIInputImageKey)
        dissolve.setValue(maskedTinted, forKey: kCIInputTargetImageKey)
        dissolve.setValue(min(max(strength, 0), 1), forKey: kCIInputTimeKey)
        return dissolve.outputImage ?? ciInput
    }

    func adaptiveNSImage(accent: Color, dark: Bool, intensity: Double) -> NSImage? {
        guard let base = Self.images[self] else { return nil }

        let nsAccent = NSColor(accent).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        nsAccent.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let clampedIntensity = min(max(intensity, 0), 1)
        guard clampedIntensity > 0.01, s >= 0.05 else { return base }

        let qH = Int((h * 255).rounded())
        let qS = Int((s * 255).rounded())
        let qB = Int((b * 255).rounded())
        let qI = Int((clampedIntensity * 100).rounded())
        let key = "\(rawValue)-\(qH)-\(qS)-\(qB)-\(dark ? 1 : 0)-\(qI)" as NSString
        if let cached = Self.adaptiveCache.object(forKey: key) {
            return cached
        }

        guard let cgInputImage = base.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return base }
        let ciInput = CIImage(cgImage: cgInputImage)

        let tintColor = NSColor(hue: h, saturation: min(s, 0.92), brightness: max(0.48, min(0.88, b * 0.85)), alpha: 1)
        let blended = Self.subtleChromaTint(ciInput, tintColor: tintColor, strength: clampedIntensity * 0.84, softLightBoost: 0.36)
        guard let cgOut = Self.ciContext.createCGImage(blended, from: ciInput.extent) else {
            return base
        }

        let result = NSImage(cgImage: cgOut, size: base.size)
        let cost = max(1, cgOut.width * cgOut.height * 4)
        Self.adaptiveCache.setObject(result, forKey: key, cost: cost)
        return result
    }

    func image(size: CGFloat) -> some View {
        Group {
            if let asset = Self.images[self] {
                Image(nsImage: asset).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
    }

    func ntpImage(size: CGFloat) -> some View {
        image(size: size)
    }
}

struct NewTabLogoPicker: View {
    let selection: String?
    let onSelect: (String) -> Void

    var body: some View {
        let selected = NewTabLogo.resolve(selection)
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Logo en pantalla Nueva pestaña")).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 104), spacing: 8)], spacing: 8) {
                ForEach(NewTabLogo.available) { logo in
                    Button {
                        onSelect(logo.rawValue)
                    } label: {
                        VStack(spacing: 2) {
                            logo.image(size: 38)
                                .frame(height: 48)
                                .accessibilityHidden(true)
                            Text(logo.title)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(5)
                        .background(
                            selected == logo ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04),
                            in: .rect(cornerRadius: 8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == logo ? .isSelected : [])
                }
            }
        }
    }
}

struct NewTabBrand: View {
    let logo: NewTabLogo
    let entrance: Bool
    var accentColor: Color = .accentColor
    var adaptiveEnabled: Bool = true
    var adaptiveIntensity: Double = 0.75

    @Environment(\.colorScheme) private var colorScheme
    private let size: CGFloat = 88
    private var motion = NewTabElasticMotion()

    init(
        logo: NewTabLogo,
        entrance: Bool,
        accentColor: Color = .accentColor,
        adaptiveEnabled: Bool = true,
        adaptiveIntensity: Double = 0.75
    ) {
        self.logo = logo
        self.entrance = entrance
        self.accentColor = accentColor
        self.adaptiveEnabled = adaptiveEnabled
        self.adaptiveIntensity = adaptiveIntensity
    }

    var body: some View {
        let renderedImage: NSImage? = adaptiveEnabled
            ? logo.adaptiveNSImage(accent: accentColor, dark: colorScheme == .dark, intensity: adaptiveIntensity)
            : nil
        let brandView = Group {
            if let renderedImage {
                Image(nsImage: renderedImage).resizable().scaledToFit().frame(width: size, height: size)
            } else {
                logo.ntpImage(size: size)
            }
        }
        motion.transform(
            motion.handle(
                brandView
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.14), radius: 10, y: 4)
                    .overlay {
                        NewTabSpecularSweep(entrance: entrance) {
                            logo.ntpImage(size: size)
                                .overlay {
                                    logo.ntpImage(size: size)
                                        .scaleEffect(0.965)
                                        .blendMode(.destinationOut)
                                }
                                .compositingGroup()
                        }
                        .opacity(0.75)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 20))
            )
        )
        .modifier(NewTabGlassArrival(entrance: entrance))
        .frame(width: 110, height: 110)
        .accessibilityHidden(true)
    }
}

struct NewTabAppearanceControl: View {
    var state: BrowserState
    let palette: ChromePalette
    let onSetColor: (String) -> Void
    let onSetPreference: (String, String) -> Void
    @Binding var isPresented: Bool

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "paintbrush.pointed")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isPresented ? palette.text : palette.secondary)
                .frame(width: 34, height: 34)
                .background(
                    isPresented ? palette.control : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tr("Personalizar apariencia"))
        .accessibilityLabel(tr("Personalizar apariencia"))
    }
}

struct NewTabAppearanceInspector: View {
    enum Tab: String, CaseIterable, Identifiable {
        case color, logo, layout
        var id: String { rawValue }
        var title: String {
            switch self {
            case .color: return tr("Color")
            case .logo: return tr("Logo")
            case .layout: return tr("Diseño")
            }
        }
    }

    var state: BrowserState
    let palette: ChromePalette
    let onSetColor: (String) -> Void
    let onSetPreference: (String, String) -> Void
    let onClose: () -> Void

    @State private var selectedTab: Tab = .color

    var body: some View {
        let global = state.preferences["spaceThemeMode"] == "global"
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker("", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                        .frame(width: 24, height: 24)
                        .background(palette.control.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .help(tr("Cerrar"))
                .accessibilityLabel(tr("Cerrar"))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedTab {
                    case .color:
                        colorTab(global: global)
                    case .logo:
                        logoTab
                    case .layout:
                        layoutTab
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
        .padding(14)
        .frame(width: 348)
        .frame(maxHeight: 460)
        .foregroundStyle(palette.isPureSurface ? palette.text : .primary)
        .background {
            if palette.isPureSurface {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.isSoftWhite ? palette.surface : palette.canvas)
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.regularMaterial)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.isPureSurface ? palette.border : palette.border.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .onExitCommand(perform: onClose)
    }

    @ViewBuilder
    private func colorTab(global: Bool) -> some View {
        SpatialThemeDial(state: state, onPreference: onSetPreference)
            .id(global ? "global" : state.activeSpaceId)
    }

    @ViewBuilder
    private var logoTab: some View {
        if !NewTabLogo.available.isEmpty {
            NewTabLogoPicker(selection: state.preferences[NewTabLogo.preference]) { logo in
                onSetPreference(NewTabLogo.preference, logo)
            }
            Divider()
            let adaptiveEnabled = NewTabLogo.isAdaptiveEnabled(state.preferences)
            let adaptiveBinding = Binding<Bool>(
                get: { adaptiveEnabled },
                set: { onSetPreference(NewTabLogo.adaptivePreference, $0 ? "true" : "false") }
            )
            Picker(tr("Color del logo"), selection: adaptiveBinding) {
                Text(tr("Color original")).tag(false)
                Text(tr("Adaptar al color del Space")).tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if adaptiveEnabled {
                let intensityBinding = Binding<Double>(
                    get: { NewTabLogo.adaptiveIntensity(state.preferences) },
                    set: { onSetPreference(NewTabLogo.intensityPreference, String(format: "%.2f", $0)) }
                )
                HStack(spacing: 10) {
                    Text(tr("Intensidad"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: intensityBinding, in: 0.15...1.0, step: 0.05)
                    Text(intensityBinding.wrappedValue.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.locale)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }

    private var layoutTab: some View {
        let sidebarBinding = Binding<String>(
            get: { state.preferences["sidebarMode"] ?? state.sidebarMode.rawValue },
            set: { onSetPreference("sidebarMode", $0) }
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text(tr("Distribución"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Picker(tr("Distribución"), selection: sidebarBinding) {
                Text(tr("Expandida")).tag("expanded")
                Text(tr("Compacta")).tag("compact")
                Text(tr("Auto-ocultar")).tag("autoHide")
                Text(tr("Oculta")).tag("hidden")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

struct NewTabElasticMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.74)))
    private var translation: CGSize = .zero
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.74)))
    private var magnification: CGFloat = 1

    private var offset: CGSize {
        let distance = hypot(translation.width, translation.height)
        let resistance = 12 / (40 + distance)
        return CGSize(width: translation.width * resistance, height: translation.height * resistance)
    }

    func handle<Content: View>(_ content: Content, enabled: Bool = true) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .updating($translation) { value, state, _ in state = value.translation },
                including: enabled && !reduceMotion ? .all : .none
            )
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.03)
                    .updating($magnification) { value, state, _ in state = value.magnification },
                including: enabled && !reduceMotion ? .all : .none
            )
    }

    func transform<Content: View>(_ content: Content, enabled: Bool = true) -> some View {
        let displacement = enabled && !reduceMotion ? offset : .zero
        let pinch = enabled && !reduceMotion ? min(0.045, max(-0.045, (magnification - 1) * 0.22)) : 0
        return content
            .scaleEffect(x: 1 + abs(displacement.width) * 0.0025 + pinch,
                         y: 1 + abs(displacement.height) * 0.0025 + pinch)
            .offset(displacement)
    }
}

struct NewTabSpecularSweep<Edge: View>: View {
    let entrance: Bool
    @ViewBuilder let edge: () -> Edge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var angle = -45.0
    @State private var visible = false

    var body: some View {
        AngularGradient(colors: [.clear, .clear, .white.opacity(0.82), .clear, .clear],
                        center: .center, angle: .degrees(angle))
            .mask { if visible { edge() } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: entrance) {
                guard entrance, !reduceMotion, !reduceTransparency else { return }
                visible = true
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 1.0)) { angle = 315 }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.16)) { visible = false }
            }
    }
}

struct NewTabGlassArrival: ViewModifier {
    let entrance: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = true

    func body(content: Content) -> some View {
        content
            .scaleEffect(settled ? 1 : 0.974)
            .offset(y: settled ? 0 : 4)
            .task(id: entrance) {
                guard entrance, !reduceMotion else { return }
                settled = false
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.48, dampingFraction: 0.73)) { settled = true }
            }
    }
}
