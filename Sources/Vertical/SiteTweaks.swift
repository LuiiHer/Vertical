import Foundation

enum SiteTweaks {
    static let preference = "siteTweaks"
    static let maxHidden = 64

    enum Preset: String, CaseIterable {
        case largerText, widerLineSpacing, grayscale

        var rule: String {
            switch self {
            case .largerText: "html { font-size: 120% !important; }"
            case .widerLineSpacing: "body :is(p, li, blockquote) { line-height: 1.65 !important; }"
            case .grayscale: "html { filter: grayscale(1) !important; }"
            }
        }
    }

    static func selectorIsValid(_ selector: String) -> Bool {
        guard selector.utf8.count <= 1024 else { return false }
        let parts = selector.components(separatedBy: " > ")
        guard parts.first == "body", (2...17).contains(parts.count) else { return false }
        return parts.dropFirst().allSatisfy {
            $0.range(of: #"\A[a-z][a-z0-9-]{0,31}:nth-of-type\([1-9][0-9]{0,4}\)\z"#,
                     options: .regularExpression) != nil
        }
    }

    static func stylesheet(presets: [String], selectors: [String]) -> String {
        let rules = Set(presets.compactMap(Preset.init(rawValue:)))
        return (Preset.allCases.filter { rules.contains($0) }.map(\.rule)
            + selectors.prefix(maxHidden).filter(selectorIsValid).map { "\($0) { display: none !important; }" })
            .joined(separator: "\n")
    }
}
