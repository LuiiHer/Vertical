import Foundation
import WebKit

final class ShellResources: NSObject, WKURLSchemeHandler {
    static let home = URL(string: "vertical-ui://app/index.html")!
    private let root: URL

    init(root: URL) { self.root = root.resolvingSymlinksInPath() }

    static func isShell(_ url: URL?) -> Bool { url == home }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "app",
              task.request.httpMethod == "GET" else {
            task.didFailWithError(URLError(.unsupportedURL)); return
        }
        let resource = root.appendingPathComponent(String(url.path.dropFirst())).resolvingSymlinksInPath()
        guard resource.path.hasPrefix(root.path + "/"),
              let body = try? Data(contentsOf: resource) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
                     "css": "text/css; charset=utf-8", "png": "image/png", "svg": "image/svg+xml",
                     "wav": "audio/wav", "woff2": "font/woff2", "ico": "image/x-icon"]
        let headers = [
            "Content-Type": types[resource.pathExtension] ?? "application/octet-stream",
            "Access-Control-Allow-Origin": "*",
            "Content-Security-Policy": "default-src 'none'; script-src vertical-ui:; style-src vertical-ui: 'unsafe-inline'; img-src vertical-ui: data:; font-src vertical-ui:; media-src vertical-ui: data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'",
            "X-Content-Type-Options": "nosniff"
        ]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(body)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

enum BridgeFailure: LocalizedError {
    case invalid, unsupported, unauthorized
    var errorDescription: String? {
        switch self {
        case .invalid: return tr("Datos de la operación inválidos")
        case .unsupported: return tr("Operación aún no disponible en Vertical Alpha")
        case .unauthorized: return tr("Origen del puente no autorizado")
        }
    }
}
