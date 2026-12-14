import AppKit

enum GoogleSearchUserAgent {
    // Google’s published Search domains. Only the apex and www hosts use the override.
    // https://www.google.com/supported_domains
    private static let searchDomains = Set("""
        google.com google.ad google.ae google.com.af google.com.ag google.al google.am google.co.ao google.com.ar
        google.as google.at google.com.au google.az google.ba google.com.bd google.be google.bf google.bg google.com.bh
        google.bi google.bj google.com.bn google.com.bo google.com.br google.bs google.bt google.co.bw google.by
        google.com.bz google.ca google.cd google.cf google.cg google.ch google.ci google.co.ck google.cl google.cm
        google.cn google.com.co google.co.cr google.com.cu google.cv google.com.cy google.cz google.de google.dj
        google.dk google.dm google.com.do google.dz google.com.ec google.ee google.com.eg google.es google.com.et
        google.fi google.com.fj google.fm google.fr google.ga google.ge google.gg google.com.gh google.com.gi google.gl
        google.gm google.gr google.com.gt google.gy google.com.hk google.hn google.hr google.ht google.hu google.co.id
        google.ie google.co.il google.im google.co.in google.iq google.is google.it google.je google.com.jm google.jo
        google.co.jp google.co.ke google.com.kh google.ki google.kg google.co.kr google.com.kw google.kz google.la
        google.com.lb google.li google.lk google.co.ls google.lt google.lu google.lv google.com.ly google.co.ma
        google.md google.me google.mg google.mk google.ml google.com.mm google.mn google.com.mt google.mu google.mv
        google.mw google.com.mx google.com.my google.co.mz google.com.na google.com.ng google.com.ni google.ne google.nl
        google.no google.com.np google.nr google.nu google.co.nz google.com.om google.com.pa google.com.pe google.com.pg
        google.com.ph google.com.pk google.pl google.pn google.com.pr google.ps google.pt google.com.py google.com.qa
        google.ro google.ru google.rw google.com.sa google.com.sb google.sc google.se google.com.sg google.sh google.si
        google.sk google.com.sl google.sn google.so google.sm google.sr google.st google.com.sv google.td google.tg
        google.co.th google.com.tj google.tl google.tm google.tn google.to google.com.tr google.tt google.com.tw
        google.co.tz google.com.ua google.co.ug google.co.uk google.com.uy google.co.uz google.com.vc google.co.ve
        google.co.vi google.com.vn google.vu google.ws google.rs google.co.za google.co.zm google.co.zw google.cat
        """.split(whereSeparator: \.isWhitespace))

    static let safariVersion: String? = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
              let safari = Bundle(url: url), safari.bundleIdentifier == "com.apple.Safari",
              let version = safari.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              version.range(of: #"^[0-9]+(?:\.[0-9]+)+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return version
    }()

    static var safariApplicationName: String? {
        guard let version = safariVersion else { return nil }
        return "Version/\(version) Safari/605.1.15"
    }

    static let desktop: String? = {
        guard let appName = safariApplicationName else { return nil }
        // WebKit uses a frozen macOS and engine token on desktop. Safari adds
        // its installed version to those same tokens.
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) \(appName)"
    }()

    static func matches(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", var host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return searchDomains.contains(Substring(host))
    }
}
