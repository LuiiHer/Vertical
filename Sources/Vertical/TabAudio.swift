import WebKit

enum TabAudio {
    static let world = WKContentWorld.world(name: "vertical.tab-audio")
    static let handler = "verticalAudioState"

    // The content controller can outlive the tab's original window.
    final class MessageHandler: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let owner = message.webView?.navigationDelegate as? VerticalController
            owner?.userContentController(controller, didReceive: message)
        }
    }

    // HTML media activity is a heuristic. Public WebKit APIs do not expose
    // audible output from a page or from arbitrary Web Audio graphs.
    static let monitor = WKUserScript(source: """
        (() => {
            const documentID = crypto.randomUUID?.() ??
                Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-');
            const playing = new Set();
            let lastPlaying = false;
            let lastAudible = false;

            function report() {
                const active = playing.size > 0;
                const audible = active && [...playing].some(media => hasAudioTrack(media) && !media.muted && media.volume > 0);
                if (active === lastPlaying && audible === lastAudible) return;
                lastPlaying = active;
                lastAudible = audible;
                window.webkit.messageHandlers.verticalAudioState.postMessage({ documentID, audible, playing: active });
            }

            function isPlaying(media) {
                return media.isConnected && !media.paused && !media.ended && media.readyState >= 2;
            }

            function hasAudioTrack(media) {
                return media.localName === 'audio' || media.audioTracks?.length > 0 ||
                    media.webkitAudioDecodedByteCount > 0;
            }

            function update(event) {
                const media = event.target;
                if (!(media instanceof HTMLMediaElement)) return;
                if (event.type === 'waiting' || !isPlaying(media)) playing.delete(media);
                else playing.add(media);
                for (const candidate of playing) {
                    if (!isPlaying(candidate)) playing.delete(candidate);
                }
                report();
            }

            for (const event of ['playing', 'pause', 'ended', 'volumechange', 'emptied',
                                 'loadeddata', 'waiting']) {
                addEventListener(event, update, { capture: true, passive: true });
            }
            addEventListener('pagehide', () => {
                playing.clear();
                report();
            });
            addEventListener('pageshow', () => {
                for (const media of document.querySelectorAll('video, audio')) {
                    if (isPlaying(media)) playing.add(media);
                }
                report();
            });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    static let progressScript = """
        const list = document.querySelectorAll('video, audio');
        for (const m of list) {
            if (m.isConnected && !m.paused && !m.ended && m.readyState >= 1 && Number.isFinite(m.duration) && m.duration > 0) {
                const ratio = m.currentTime / m.duration;
                return Number.isFinite(ratio) ? Math.max(0, Math.min(1, ratio)) : null;
            }
        }
        return null;
        """

    static let seekScript = """
        const list = [...document.querySelectorAll('video, audio')];
        const media = list.find(m => m.isConnected && !m.paused && !m.ended && m.readyState >= 1)
            ?? list.find(m => m.isConnected && m.readyState >= 1);
        if (!media) return null;
        const dur = Number.isFinite(media.duration) && media.duration > 0 ? media.duration : null;
        const cur = Number.isFinite(media.currentTime) ? media.currentTime : 0;
        let target = Math.max(0, cur + delta);
        if (dur !== null) target = Math.min(dur, target);
        if (media.seekable && media.seekable.length > 0) {
            const start = media.seekable.start(0);
            const end = media.seekable.end(media.seekable.length - 1);
            if (Number.isFinite(start) && Number.isFinite(end) && end >= start) {
                target = Math.max(start, Math.min(end, target));
            }
        }
        try { media.currentTime = target; } catch (_) { return null; }
        return (dur !== null && dur > 0) ? Math.max(0, Math.min(1, target / dur)) : null;
        """
}
