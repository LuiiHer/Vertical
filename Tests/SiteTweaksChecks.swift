import Foundation

@main
enum SiteTweaksChecks {
    static func main() {
        let selector = "body > main:nth-of-type(1) > article:nth-of-type(23)"
        precondition(SiteTweaks.selectorIsValid(selector))
        let invalid = [
            "body", "html > div:nth-of-type(1)", "body > div:nth-of-type(0)",
            "body > div:nth-of-type(01)", "body > div:nth-of-type(100000)",
            "body > div:nth-of-type(1), *", "body > div:nth-of-type(1)\n",
            "body > div:nth-of-type(1) { background: url(https://example.com); }",
            "body" + String(repeating: " > div:nth-of-type(1)", count: 17)
        ]
        precondition(invalid.allSatisfy { !SiteTweaks.selectorIsValid($0) })
        let css = SiteTweaks.stylesheet(presets: ["largerText", "largerText", "@import 'x'"],
                                        selectors: [selector] + invalid)
        precondition(css == "html { font-size: 120% !important; }\n\(selector) { display: none !important; }")
        precondition(SiteTweaks.stylesheet(presets: [], selectors: []).isEmpty)
        precondition(SiteTweaks.stylesheet(presets: [], selectors: Array(repeating: selector, count: 65))
            .split(separator: "\n").count == 64)
        print("Site tweaks checks passed")
    }
}
