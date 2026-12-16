import Foundation
import AppKit

final class LocalFaviconHelper {
    static let shared = LocalFaviconHelper()
    private let session: URLSession
    private let sameOriginSession: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config, delegate: IconRedirectPolicy(sameOriginOnly: false), delegateQueue: nil)
        sameOriginSession = URLSession(configuration: config, delegate: IconRedirectPolicy(sameOriginOnly: true), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
        sameOriginSession.invalidateAndCancel()
    }

    private final class IconRedirectPolicy: NSObject, URLSessionTaskDelegate {
        let sameOriginOnly: Bool

        init(sameOriginOnly: Bool) {
            self.sameOriginOnly = sameOriginOnly
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard let target = request.url, LocalFaviconHelper.isIconURL(target),
                  task.originalRequest?.url?.scheme != "https" || target.scheme == "https",
                  !sameOriginOnly || SiteIdentity.origin(target) == SiteIdentity.origin(task.originalRequest?.url) else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private static func isIconURL(_ url: URL) -> Bool {
        url.user == nil && url.password == nil && SiteIdentity.origin(url) != nil
    }

    static let maxDataURLLength = 131_072 // 128 KB limit
    static let maxCacheEntries = 150
    private struct Entry {
        let uri: String
        let requestURL: URL?
        let bytes: Int
    }

    private struct RequestKey: Hashable {
        let origin: String
        let iconURL: URL
    }

    private static let byteLimit = 4 * 1024 * 1024
    private var cache: [String: Entry] = [:]
    private var cachedBytes = 0
    private var cacheOrder: [String] = []
    private var failures: [RequestKey: TimeInterval] = [:]
    private var inFlight: [RequestKey: [(String?) -> Void]] = [:]
    private var shortcutLookups: [String: [(String?) -> Void]] = [:]
    private var shortcutMisses: [String: TimeInterval] = [:]
    private var latestRequest: [String: RequestKey] = [:]
    private let lock = NSLock()
    private static let imageLock = NSLock()

    private static let bundledIcons: [String: String] = {
        let sites = ["github.com", "google.com", "youtube.com", "x.com", "reddit.com", "chatgpt.com"]
        return Dictionary(uniqueKeysWithValues: sites.compactMap { host in
            guard let file = Bundle.main.url(forResource: host, withExtension: "png", subdirectory: "SiteIcons"),
                  let data = try? Data(contentsOf: file) else { return nil }
            return (host, "data:image/png;base64," + data.base64EncodedString())
        })
    }()

    static func bundledIcon(for host: String) -> String? {
        let normalized = host.lowercased()
        let name = normalized.hasPrefix("www.") ? String(normalized.dropFirst(4)) : normalized
        return bundledIcons[name]
    }

    static func cleanHost(_ hostOrURL: String) -> String {
        let base = hostOrURL.components(separatedBy: ":").first?.lowercased() ?? hostOrURL.lowercased()
        return base.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cachedIcon(for hostOrURL: String) -> String? {
        let host = Self.cleanHost(hostOrURL)
        let origin = SiteIdentity.origin(URL(string: hostOrURL))
            ?? SiteIdentity.origin(URL(string: "https://\(host)"))
        lock.lock()
        let cached = origin.flatMap { cache[$0]?.uri }
        lock.unlock()
        return cached ?? Self.bundledIcon(for: URL(string: hostOrURL)?.host ?? host)
    }

    func setCachedIcon(_ dataURI: String, for hostOrURL: String) {
        let origin = SiteIdentity.origin(URL(string: hostOrURL))
            ?? SiteIdentity.origin(URL(string: "https://\(Self.cleanHost(hostOrURL))"))
        guard let origin else { return }
        lock.lock()
        insert(dataURI, origin: origin, requestURL: nil)
        lock.unlock()
    }

    // One entry per origin. The icon URL identifies the request without storing a second copy.
    private func insert(_ uri: String, origin: String, requestURL: URL?) {
        let bytes = uri.utf8.count
        guard bytes <= Self.maxDataURLLength else { return }
        if let old = cache[origin] {
            cachedBytes -= old.bytes
            cacheOrder.removeAll { $0 == origin }
        }
        cache[origin] = Entry(uri: uri, requestURL: requestURL, bytes: bytes)
        cacheOrder.append(origin)
        cachedBytes += bytes
        trim(entries: Self.maxCacheEntries, bytes: Self.byteLimit)
    }

    private func trim(entries: Int, bytes: Int) {
        while cacheOrder.count > entries || cachedBytes > bytes {
            let oldest = cacheOrder.removeFirst()
            cachedBytes -= cache.removeValue(forKey: oldest)?.bytes ?? 0
        }
    }

    func trimToSoftLimit(maxEntries: Int) {
        lock.lock()
        defer { lock.unlock() }
        trim(entries: max(0, maxEntries), bytes: Self.byteLimit)
        if failures.count > maxEntries { failures.removeAll() }
    }

    /// Generates honest fallback data URI based on domain initial
    static func fallbackIcon(for domainOrHost: String) -> String {
        let clean = cleanHost(domainOrHost)
        let parts = clean.components(separatedBy: ".")
        let name = parts.count > 1 ? parts[parts.count - 2] : clean
        let initial = name.first?.uppercased() ?? "W"

        let colors = ["#3B82F6", "#10B981", "#8B5CF6", "#EC4899", "#F59E0B", "#06B6D4", "#6366F1", "#64748B"]
        let hash = abs(clean.hashValue)
        let color = colors[hash % colors.count]

        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" width="32" height="32">
          <rect width="32" height="32" rx="7" fill="\(color)"/>
          <text x="16" y="22" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="16" font-weight="bold" fill="white" text-anchor="middle">\(initial)</text>
        </svg>
        """
        let base64 = Data(svg.utf8).base64EncodedString()
        return "data:image/svg+xml;base64,\(base64)"
    }

    // Scope the presentation as well as the fetch. Renderers recognize the MIME parameter
    // and avoid retaining private or isolated icon bytes in process-wide image caches.
    static func scopedPresentation(_ uri: String?) -> String? {
        guard let uri, uri.hasPrefix("data:image/"), let separator = uri.firstIndex(of: ";") else { return uri }
        return String(uri[..<separator]) + ";vertical-scoped=1" + String(uri[separator...])
    }

    static func isScopedPresentation(_ uri: String) -> Bool {
        uri.prefix(while: { $0 != "," }).hasSuffix(";vertical-scoped=1;base64")
    }

    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 150
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    private static var failedImageKeys = Set<String>()

    static func trimImageCache() {
        images.removeAllObjects()
        imageLock.lock()
        failedImageKeys.removeAll()
        imageLock.unlock()
    }

    static func renderableImage(for faviconString: String) -> NSImage? {
        guard !faviconString.isEmpty else { return nil }
        let key = faviconString as NSString
        let useSharedCache = !isScopedPresentation(faviconString)
        if useSharedCache {
            if let cached = images.object(forKey: key) { return cached }
            imageLock.lock()
            let isKnownFailure = failedImageKeys.contains(faviconString)
            imageLock.unlock()
            if isKnownFailure { return nil }
        }
        let image: NSImage?
        if faviconString.hasPrefix("data:image/"), let comma = faviconString.firstIndex(of: ","),
           faviconString[..<comma].hasSuffix(";base64"),
           let data = Data(base64Encoded: String(faviconString[faviconString.index(after: comma)...])) {
            image = NSImage(data: data)
        } else if let file = URL(string: faviconString), file.isFileURL {
            image = NSImage(contentsOf: file)
        } else if faviconString.hasPrefix("/") {
            image = NSImage(contentsOfFile: faviconString)
        } else {
            image = nil
        }
        guard let image, let raster = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              hasVisiblePixels(raster) else {
            if useSharedCache {
                imageLock.lock()
                if failedImageKeys.count >= 256 { failedImageKeys.removeAll() }
                failedImageKeys.insert(faviconString)
                imageLock.unlock()
            }
            return nil
        }
        if useSharedCache {
            images.setObject(image, forKey: key, cost: raster.bytesPerRow * raster.height)
        }
        return image
    }

    // Legacy generated tile URIs used this fixed SVG header. They must not seed the site cache.
    private static let generatedFallbackPrefix: String = {
        let marker = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 32 32\" width=\"32\" height=\"32\">\n  <rect width=\"32\" height=\"32\" rx=\"7\" fill=\"".utf8)
        return "data:image/svg+xml;base64," + marker.prefix(marker.count / 3 * 3).base64EncodedString()
    }()

    static func isGeneratedFallback(_ icon: String) -> Bool {
        icon.hasPrefix(generatedFallbackPrefix)
    }

    private static func hasVisiblePixels(_ image: CGImage) -> Bool {
        let width = min(image.width, 32)
        let height = min(image.height, 32)
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        default: break
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                            CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return stride(from: 3, to: buffer.count, by: 4).contains { buffer[$0] != 0 }
        }
    }

    private static func normalizeToDataURI(_ data: Data) -> String? {
        guard let image = NSImage(data: data) else { return nil }
        let targetWidth = 32
        let targetHeight = 32
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let context = CGContext(data: nil,
                                      width: targetWidth,
                                      height: targetHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: targetWidth * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo.rawValue) else { return nil }

        var imageRect = NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        guard let cgImage = image.cgImage(forProposedRect: &imageRect, context: nil, hints: nil) else { return nil }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let outputCG = context.makeImage(), hasVisiblePixels(outputCG) else { return nil }

        let rep = NSBitmapImageRep(cgImage: outputCG)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return nil }

        let base64 = pngData.base64EncodedString()
        let dataURI = "data:image/png;base64,\(base64)"
        return dataURI.count <= maxDataURLLength ? dataURI : nil
    }

    /// Resolve a configured shortcut without loading a page in WebKit or
    /// contacting an icon service. Keep HTML discovery on-origin, while a
    /// site's icon endpoint may redirect to its own HTTPS asset host.
    func resolveShortcutIcon(for site: URL, completion: @escaping (String?) -> Void) {
        guard var homepage = URLComponents(url: site, resolvingAgainstBaseURL: false),
              site.user == nil, site.password == nil,
              let origin = SiteIdentity.origin(site),
              let standard = URL(string: origin + "/favicon.ico") else {
            completion(nil)
            return
        }
        if let cached = cachedIcon(for: site.absoluteString), !Self.isGeneratedFallback(cached),
           Self.renderableImage(for: cached) != nil {
            completion(cached)
            return
        }
        homepage.path = "/"
        homepage.query = nil
        homepage.fragment = nil
        lock.lock()
        if let retryAt = shortcutMisses[origin], retryAt > ProcessInfo.processInfo.systemUptime {
            lock.unlock()
            completion(nil)
            return
        }
        if shortcutLookups[origin] != nil {
            shortcutLookups[origin]?.append(completion)
            lock.unlock()
            return
        }
        shortcutLookups[origin] = [completion]
        lock.unlock()

        let finish: (String?) -> Void = { [weak self] icon in
            guard let self else { return }
            self.lock.lock()
            let waiting = self.shortcutLookups.removeValue(forKey: origin) ?? []
            if icon == nil {
                if self.shortcutMisses.count >= Self.maxCacheEntries {
                    self.shortcutMisses = self.shortcutMisses.filter { $0.value > ProcessInfo.processInfo.systemUptime }
                    if self.shortcutMisses.count >= Self.maxCacheEntries { self.shortcutMisses.removeAll() }
                }
                self.shortcutMisses[origin] = ProcessInfo.processInfo.systemUptime + 60
            }
            self.lock.unlock()
            DispatchQueue.main.async { waiting.forEach { $0(icon) } }
        }
        fetchFavicon(from: standard, forSiteURL: site) { [weak self] icon in
            guard let self, icon == nil, let page = homepage.url else {
                finish(icon)
                return
            }
            var request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            request.setValue("text/html", forHTTPHeaderField: "Accept")
            self.sameOriginSession.dataTask(with: request) { [weak self] data, response, _ in
                guard let self, let response = response as? HTTPURLResponse, response.statusCode == 200,
                      response.mimeType == "text/html", let data,
                      let declared = Self.declaredIcon(in: data, relativeTo: response.url ?? page),
                      SiteIdentity.origin(declared) == origin, declared != standard else {
                    finish(nil)
                    return
                }
                self.fetchFavicon(from: declared, forSiteURL: site, completion: finish)
            }.resume()
        }
    }

    private static func declaredIcon(in data: Data, relativeTo page: URL) -> URL? {
        let text = String(decoding: data.prefix(65_536), as: UTF8.self)
        let head = text.range(of: "</head", options: .caseInsensitive).map { String(text[..<$0.lowerBound]) } ?? text
        let links = #/(?i)<link\s+[^>]*>/#
        let attribute = #/(?i)\s+([a-z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/#
        for link in head.matches(of: links) {
            var rel: Substring?
            var href: Substring?
            for field in link.output.matches(of: attribute) {
                let name = field.output.1.lowercased()
                let value = field.output.2 ?? field.output.3 ?? field.output.4
                if name == "rel" { rel = value }
                if name == "href" { href = value }
            }
            guard let rel, rel.lowercased().split(whereSeparator: \.isWhitespace).contains("icon"),
                  let href, !href.isEmpty,
                  let candidate = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page)?.absoluteURL,
                  isIconURL(candidate), SiteIdentity.origin(candidate) == SiteIdentity.origin(page) else { continue }
            return candidate
        }
        return nil
    }

    /// Fetches an icon with request deduplication and negative caching inside this partition.
    func fetchFavicon(from iconURL: URL, forSiteURL siteURL: URL, completion: @escaping (String?) -> Void) {
        guard Self.isIconURL(iconURL), let origin = SiteIdentity.origin(siteURL) else {
            completion(nil)
            return
        }

        let key = RequestKey(origin: origin, iconURL: iconURL)
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if let entry = cache[origin], entry.requestURL == iconURL {
            lock.unlock()
            completion(entry.uri)
            return
        }
        if let retryAt = failures[key], now < retryAt {
            lock.unlock()
            completion(nil)
            return
        }
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        latestRequest[origin] = key
        lock.unlock()

        var request = URLRequest(url: iconURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4.0)
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            var resolvedURI: String? = nil

            if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
               let data = data, !data.isEmpty, data.count <= 1_048_576 {
                resolvedURI = Self.normalizeToDataURI(data)
            }

            lock.lock()
            let waiting = inFlight.removeValue(forKey: key) ?? []
            let isLatest = latestRequest[origin] == key
            if isLatest { latestRequest.removeValue(forKey: origin) }
            if let uri = resolvedURI {
                if isLatest { insert(uri, origin: origin, requestURL: iconURL) }
                failures.removeValue(forKey: key)
            } else {
                if failures.count >= Self.maxCacheEntries, let oldest = failures.min(by: { $0.value < $1.value })?.key {
                    failures.removeValue(forKey: oldest)
                }
                failures[key] = ProcessInfo.processInfo.systemUptime + 60
            }
            lock.unlock()

            DispatchQueue.main.async {
                for cb in waiting {
                    cb(resolvedURI)
                }
            }
        }.resume()
    }
}
