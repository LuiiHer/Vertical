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
            if (globalThis.verticalTabAudio) return;
            const documentID = crypto.randomUUID?.() ??
                Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-');
            const playing = new Set();
            let stripPaused = new WeakSet();
            const stripPausedRefs = [];
            let lastMediaRef = null;
            let suppressPlayTracking = false;
            let lastPlaying = false;
            let lastAudible = false;

            function report(inPagePlay = false) {
                const active = playing.size > 0;
                const audible = active && [...playing].some(media => hasAudioTrack(media) && !media.muted && media.volume > 0);
                if (active === lastPlaying && audible === lastAudible && !inPagePlay) return;
                lastPlaying = active;
                lastAudible = audible;
                const payload = { documentID, audible, playing: active };
                if (inPagePlay) payload.inPagePlay = true;
                window.webkit.messageHandlers.verticalAudioState.postMessage(payload);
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
                let inPagePlay = false;
                if (event.type === 'play') {
                    stripPaused.delete(media);
                    lastMediaRef = new WeakRef(media);
                    inPagePlay = !suppressPlayTracking;
                } else if (event.type === 'playing') {
                    lastMediaRef = new WeakRef(media);
                }
                if (event.type === 'waiting' || !isPlaying(media)) playing.delete(media);
                else playing.add(media);
                for (const candidate of playing) {
                    if (!isPlaying(candidate)) playing.delete(candidate);
                }
                report(inPagePlay);
            }

            globalThis.verticalTabAudio = {
                pause() {
                    const active = new Set();
                    for (const media of playing) {
                        if (media.isConnected && !media.paused && !media.ended) active.add(media);
                    }
                    for (const media of document.querySelectorAll('video, audio')) {
                        if (media.isConnected && !media.paused && !media.ended) active.add(media);
                    }
                    stripPaused = new WeakSet();
                    stripPausedRefs.length = 0;
                    for (const media of active) {
                        stripPaused.add(media);
                        stripPausedRefs.push(new WeakRef(media));
                        lastMediaRef = new WeakRef(media);
                        try { media.pause(); } catch (_) {}
                        playing.delete(media);
                    }
                    report();
                    return active.size > 0;
                },
                resume() {
                    const targets = [];
                    const seen = new Set();
                    for (const ref of stripPausedRefs) {
                        const media = ref.deref();
                        if (media && media.isConnected && stripPaused.has(media) && !media.ended && !seen.has(media)) {
                            seen.add(media);
                            targets.push(media);
                        }
                    }
                    stripPaused = new WeakSet();
                    stripPausedRefs.length = 0;
                    if (targets.length === 0) {
                        const recent = lastMediaRef?.deref();
                        if (recent && recent.isConnected && !recent.ended) {
                            targets.push(recent);
                        } else {
                            const list = [...document.querySelectorAll('video, audio')];
                            const fallback = list.find(m => m.isConnected && !m.ended && m.readyState >= 1)
                                ?? list.find(m => m.isConnected && !m.ended);
                            if (fallback) targets.push(fallback);
                        }
                    }
                    suppressPlayTracking = true;
                    try {
                        for (const media of targets) {
                            lastMediaRef = new WeakRef(media);
                            try {
                                const result = media.play();
                                if (result && typeof result.catch === 'function') result.catch(() => {});
                            } catch (_) {}
                        }
                    } finally {
                        suppressPlayTracking = false;
                    }
                    return targets.length > 0;
                }
            };

            for (const event of ['play', 'playing', 'pause', 'ended', 'volumechange', 'emptied',
                                 'loadeddata', 'waiting']) {
                addEventListener(event, update, { capture: true, passive: true });
            }
            addEventListener('pagehide', () => {
                playing.clear();
                stripPaused = new WeakSet();
                stripPausedRefs.length = 0;
                lastMediaRef = null;
                report();
            });
            addEventListener('pageshow', () => {
                for (const media of document.querySelectorAll('video, audio')) {
                    if (isPlaying(media)) {
                        playing.add(media);
                        lastMediaRef ??= new WeakRef(media);
                    }
                }
                report();
            });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    static let pauseScript = """
        if (globalThis.verticalTabAudio) {
            return globalThis.verticalTabAudio.pause();
        }
        let count = 0;
        for (const m of document.querySelectorAll('video, audio')) {
            if (m.isConnected && !m.paused && !m.ended) {
                try { m.pause(); count++; } catch (_) {}
            }
        }
        return count > 0;
        """

    static let resumeScript = """
        if (globalThis.verticalTabAudio) {
            return globalThis.verticalTabAudio.resume();
        }
        const list = [...document.querySelectorAll('video, audio')];
        const m = list.find(el => el.isConnected && !el.ended && el.readyState >= 1)
            ?? list.find(el => el.isConnected && !el.ended);
        if (!m) return false;
        try {
            const p = m.play();
            if (p && typeof p.catch === 'function') p.catch(() => {});
            return true;
        } catch (_) {
            return false;
        }
        """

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
