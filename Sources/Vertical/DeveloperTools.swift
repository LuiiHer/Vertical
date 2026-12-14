import SwiftUI
import Security
import WebKit

struct SourceInspectorView: View {
    let urlString: String
    let html: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(urlString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button(tr("Copiar código fuente")) {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(html, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(html)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
        .frame(minWidth: 640, minHeight: 480)
    }
}

enum TLSInspector {
    struct Summary {
        let host: String
        let isHTTPS: Bool
        let certificates: [String]
    }

    static func inspect(webView: WKWebView?) -> Summary? {
        guard let url = webView?.url, let host = url.host else { return nil }
        let isHTTPS = url.scheme?.lowercased() == "https"
        var certs: [String] = []
        if let trust = webView?.serverTrust,
           let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] {
            for cert in chain {
                let summary = SecCertificateCopySubjectSummary(cert) as String? ?? tr("Certificado")
                certs.append(summary)
            }
        }
        return Summary(host: host, isHTTPS: isHTTPS, certificates: certs)
    }
}
