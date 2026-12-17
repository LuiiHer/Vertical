import Foundation
import WebKit

/// Native, MIT-licensed Vertical Shield scriptlet engine for first-party ad filtering
/// (e.g. YouTube preroll/midroll `adPlacements`/`playerAds`/`adSlots` and sponsored feed cards)
/// using 100% public `WKUserScript` APIs.
///
/// Strictly respects `shieldEnabled` and per-site `shieldExceptions`, never touches
/// login/OAuth domains or extension contexts, and never calls `removeAllUserScripts()`
/// on live `WKWebView`s so other user scripts (`TabHibernation`, `CWSInstallHelper`, etc.)
/// remain intact.
@MainActor
enum VerticalShieldEngine {
    private static var scriptInstalledViews: Set<ObjectIdentifier> = []

    /// Hostnames where the YouTube first-party Shield scriptlet is permitted to attach.
    static func isYouTubeHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "youtube.com" || h.hasSuffix(".youtube.com")
            || h == "youtube-nocookie.com" || h.hasSuffix(".youtube-nocookie.com")
    }

    static func syncUserScripts(for url: URL, enabled: Bool, in web: WKWebView, allowLoopbackFixture: Bool = false) {
        let host = url.host?.lowercased()
        let matchesYT = isYouTubeHost(host) || (allowLoopbackFixture && (host == "127.0.0.1" || host == "localhost"))
        let token = ObjectIdentifier(web)

        if enabled && matchesYT {
            if scriptInstalledViews.insert(token).inserted {
                web.configuration.userContentController.addUserScript(makeYouTubeShieldScript(allowLoopbackFixture: allowLoopbackFixture))
            }
            web.evaluateJavaScript("window.__verticalShieldActive = true;", in: nil, in: .page) { _ in }
        } else if scriptInstalledViews.contains(token) {
            web.evaluateJavaScript("window.__verticalShieldActive = false;", in: nil, in: .page) { _ in }
        }
    }

    static func unregister(_ web: WKWebView) {
        scriptInstalledViews.remove(ObjectIdentifier(web))
    }

    static func makeYouTubeShieldScript(allowLoopbackFixture: Bool = false) -> WKUserScript {
        let hostCheck = allowLoopbackFixture
            ? "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com') || h === '127.0.0.1' || h === 'localhost')) return;"
            : "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com'))) return;"

        let source = """
        (function () {
          "use strict";
          \(hostCheck)
          if (window.__verticalYTShieldInstalled) return;
          Object.defineProperty(window, "__verticalYTShieldInstalled", { value: true, configurable: false });
          if (typeof window.__verticalShieldActive === "undefined") {
            window.__verticalShieldActive = true;
          }

          var AD_KEYS = ["adPlacements", "playerAds", "adSlots", "adBreakHeartbeatParams"];
          var AD_RENDERER_KEYS = {
            adSlotRenderer: true,
            promotedSparklesWebRenderer: true,
            promotedSparklesTextSearchRenderer: true,
            inFeedAdLayoutRenderer: true,
            displayAdRenderer: true,
            actionCompanionAdRenderer: true,
            companionSlotRenderer: true,
            bannerPromoRenderer: true,
            statementBannerRenderer: true,
            brandVideoSingletonRenderer: true,
            brandVideoShelfRenderer: true
          };

          function isAdEntry(item) {
            if (!item || typeof item !== "object") return false;
            var keys = Object.keys(item);
            for (var i = 0; i < keys.length; i++) {
              if (AD_RENDERER_KEYS[keys[i]]) return true;
            }
            if (item.richItemRenderer && item.richItemRenderer.content && isAdEntry(item.richItemRenderer.content)) {
              return true;
            }
            return false;
          }

          function prunePayload(obj, depth) {
            if (!window.__verticalShieldActive || !obj || typeof obj !== "object" || depth > 14) return obj;
            if (Array.isArray(obj)) {
              var write = 0;
              for (var i = 0; i < obj.length; i++) {
                var el = obj[i];
                if (isAdEntry(el)) continue;
                prunePayload(el, depth + 1);
                obj[write++] = el;
              }
              obj.length = write;
              return obj;
            }
            for (var k = 0; k < AD_KEYS.length; k++) {
              var ak = AD_KEYS[k];
              if (ak in obj) {
                if (Array.isArray(obj[ak])) obj[ak] = [];
                else delete obj[ak];
              }
            }
            var keys = Object.keys(obj);
            for (var j = 0; j < keys.length; j++) {
              var key = keys[j];
              if (AD_RENDERER_KEYS[key]) {
                delete obj[key];
                continue;
              }
              var val = obj[key];
              if (val && typeof val === "object") {
                prunePayload(val, depth + 1);
              }
            }
            return obj;
          }

          // 1. Intercept window.ytInitialPlayerResponse and window.ytInitialData before YouTube reads them.
          function trapGlobal(name) {
            try {
              var current = window[name];
              if (current && typeof current === "object") prunePayload(current, 0);
              Object.defineProperty(window, name, {
                configurable: true,
                enumerable: true,
                get: function () { return current; },
                set: function (val) {
                  if (val && typeof val === "object" && window.__verticalShieldActive) {
                    try { prunePayload(val, 0); } catch (_) {}
                  }
                  current = val;
                }
              });
            } catch (_) {}
          }
          trapGlobal("ytInitialPlayerResponse");
          trapGlobal("ytInitialData");

          // 2. Prune /youtubei/v1/{player,next,browse,search} JSON responses from fetch().
          var TARGET_PATH = /\\/youtubei\\/v1\\/(player|next|browse|search)(\\?|$)/;
          var origFetch = window.fetch;
          if (typeof origFetch === "function") {
            window.fetch = function (input, init) {
              var urlStr = typeof input === "string" ? input : (input && input.url ? input.url : "");
              var promise = origFetch.apply(this, arguments);
              if (!window.__verticalShieldActive || !TARGET_PATH.test(urlStr)) return promise;
              return promise.then(function (resp) {
                try {
                  var ct = resp.headers && resp.headers.get("content-type") || "";
                  if (ct.indexOf("application/json") === -1) return resp;
                  return resp.clone().text().then(function (txt) {
                    try {
                      var parsed = JSON.parse(txt);
                      prunePayload(parsed, 0);
                      var headers = new Headers(resp.headers);
                      headers.delete("content-length");
                      return new Response(JSON.stringify(parsed), {
                        status: resp.status,
                        statusText: resp.statusText,
                        headers: headers
                      });
                    } catch (_) {
                      return resp;
                    }
                  }, function () { return resp; });
                } catch (_) {
                  return resp;
                }
              });
            };
          }

          // 3. Fallback: if an inline ad still enters `.ad-showing` state, fast-forward/skip ONLY while ad is active.
          var sweepTimer = null;
          var bodyScanTimer = null;
          var bodyDeadlineTimer = null;
          var observedPlayer = null;
          var playerObs = null;
          var bodyObs = null;

          function clearSweepTimer() {
            if (sweepTimer !== null) {
              clearTimeout(sweepTimer);
              sweepTimer = null;
            }
          }

          function stopBodyDiscovery() {
            if (bodyScanTimer !== null) {
              clearTimeout(bodyScanTimer);
              bodyScanTimer = null;
            }
            if (bodyDeadlineTimer !== null) {
              clearTimeout(bodyDeadlineTimer);
              bodyDeadlineTimer = null;
            }
            if (bodyObs) {
              bodyObs.disconnect();
            }
          }

          var savedMutedBeforeAd = null;

          function isAdState(player) {
            return !!(player && (player.classList.contains("ad-showing") || player.classList.contains("ad-interrupting")));
          }

          function restoreAdMuteIfNeeded(player) {
            if (savedMutedBeforeAd === null) return;
            var targetMuted = savedMutedBeforeAd;
            savedMutedBeforeAd = null;
            var p = (player && player.isConnected) ? player : document.querySelector(".html5-video-player");
            var video = p ? p.querySelector("video") : null;
            if (video && video.muted !== targetMuted) {
              video.muted = targetMuted;
            }
          }

          function sweepPlayerAd() {
            sweepTimer = null;
            if (!window.__verticalShieldActive) {
              restoreAdMuteIfNeeded(observedPlayer);
              return;
            }
            var player = observedPlayer && observedPlayer.isConnected ? observedPlayer : document.querySelector(".html5-video-player");
            if (!player) return;
            if (player !== observedPlayer) {
              attachPlayerObserver(player);
            }
            if (isAdState(player)) {
              var video = player.querySelector("video");
              if (video) {
                if (savedMutedBeforeAd === null) {
                  savedMutedBeforeAd = !!video.muted;
                }
                if (!video.muted) {
                  video.muted = true;
                }
                if (isFinite(video.duration) && video.duration > 0 && video.currentTime < video.duration - 0.1) {
                  try { video.currentTime = video.duration; } catch (_) {}
                }
              }
              var skipBtn = player.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern");
              if (skipBtn && typeof skipBtn.click === "function") {
                try { skipBtn.click(); } catch (_) {}
              }
            } else {
              restoreAdMuteIfNeeded(player);
            }
          }

          function scheduleSweep() {
            if (sweepTimer !== null) return;
            sweepTimer = setTimeout(sweepPlayerAd, 120);
          }

          function onPlayerClassMutation() {
            if (!window.__verticalShieldActive || !isAdState(observedPlayer)) {
              clearSweepTimer();
              restoreAdMuteIfNeeded(observedPlayer);
              return;
            }
            scheduleSweep();
          }

          function attachPlayerObserver(player) {
            if (playerObs) { playerObs.disconnect(); }
            observedPlayer = player;
            playerObs = new MutationObserver(onPlayerClassMutation);
            playerObs.observe(player, { attributes: true, attributeFilter: ["class"] });
            stopBodyDiscovery();
          }

          function scanForPlayer() {
            bodyScanTimer = null;
            if (!window.__verticalShieldActive || document.hidden || !document.body) return;
            var found = document.querySelector(".html5-video-player");
            if (found) {
              attachPlayerObserver(found);
              if (isAdState(found)) { scheduleSweep(); }
            }
          }

          if (typeof MutationObserver === "function") {
            var startObserver = function () {
              stopBodyDiscovery();
              if (!window.__verticalShieldActive || document.hidden || !document.body) return;
              if (observedPlayer && observedPlayer.isConnected) {
                if (isAdState(observedPlayer)) { sweepPlayerAd(); }
                return;
              }
              var player = document.querySelector(".html5-video-player");
              if (player) {
                attachPlayerObserver(player);
                if (isAdState(player)) { sweepPlayerAd(); }
                return;
              }
              if (!bodyObs) {
                bodyObs = new MutationObserver(function () {
                  if (bodyScanTimer !== null || document.hidden) return;
                  bodyScanTimer = setTimeout(scanForPlayer, 150);
                });
              }
              bodyObs.observe(document.body, { childList: true, subtree: true });
              // Avoid leaving a subtree observer attached indefinitely on non-player feeds (Home, Search, Subscriptions).
              bodyDeadlineTimer = setTimeout(stopBodyDiscovery, 4000);
            };
            if (document.readyState === "loading") {
              document.addEventListener("DOMContentLoaded", startObserver, { once: true });
            } else {
              startObserver();
            }
            document.addEventListener("yt-navigate-finish", startObserver, { passive: true });
            document.addEventListener("visibilitychange", function () {
              if (document.hidden) {
                clearSweepTimer();
                stopBodyDiscovery();
              } else if (!observedPlayer || !observedPlayer.isConnected) {
                startObserver();
              }
            }, { passive: true });
          }
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }
}
