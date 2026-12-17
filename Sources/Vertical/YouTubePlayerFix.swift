import Foundation
import WebKit

/// Fixes WebKit native drag-session hijacking on YouTube player controls.
///
/// YouTube marks `.ytp-volume-slider` (and scrubber elements) `draggable="true"`, which
/// maps to `-webkit-user-drag: element` in WebKit and starts an AppKit drag-and-drop session
/// on pointer drag, stalling `mousemove`/`volumechange` until mouse-up. Disabling
/// `-webkit-user-drag` on player slider controls and preventing capture-phase `dragstart`
/// keeps mouse/pointer dragging continuous in both normal tabs and Peek/Float views.
@MainActor
enum YouTubePlayerFix {
    static let playerSliderSelector = [
        ".html5-video-player .ytp-volume-slider",
        ".html5-video-player .ytp-volume-slider-handle",
        ".html5-video-player .ytp-volume-panel",
        ".html5-video-player .ytp-progress-bar",
        ".html5-video-player .ytp-progress-bar-container",
        ".html5-video-player .ytp-scrubber-container",
        ".html5-video-player .ytp-slider",
        ".html5-video-player [role=\"slider\"]"
    ].joined(separator: ", ")

    static func makeUserScript(allowLoopbackFixture: Bool = false) -> WKUserScript {
        let hostCheck = allowLoopbackFixture
            ? "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com') || h === '127.0.0.1' || h === 'localhost')) return;"
            : "var h = (location.hostname || '').toLowerCase(); if (!(h === 'youtube.com' || h.endsWith('.youtube.com') || h === 'youtube-nocookie.com' || h.endsWith('.youtube-nocookie.com'))) return;"

        let source = """
        (function () {
          "use strict";
          \(hostCheck)
          if (window.__verticalYTPlayerFixInstalled) return;
          Object.defineProperty(window, "__verticalYTPlayerFixInstalled", { value: true, configurable: false });

          var SLIDER_SELECTOR = '\(playerSliderSelector)';
          var STYLE_ID = "vertical-yt-player-drag-fix";

          function ensureStyle() {
            if (document.getElementById(STYLE_ID)) return;
            var target = document.head || document.documentElement;
            if (!target) return;
            var style = document.createElement("style");
            style.id = STYLE_ID;
            style.textContent =
              SLIDER_SELECTOR + " { " +
              "-webkit-user-drag: none !important; " +
              "user-select: none !important; " +
              "-webkit-user-select: none !important; " +
              "touch-action: none; " +
              "}";
            target.appendChild(style);
          }

          ensureStyle();
          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", ensureStyle, { once: true });
          }

          document.addEventListener("dragstart", function (event) {
            var target = event.target;
            var element = target && target.nodeType === 1 ? target : (target && target.parentElement);
            if (!element || typeof element.closest !== "function") return;
            if (element.closest(SLIDER_SELECTOR)) {
              event.preventDefault();
            }
          }, true);
        })();
        """

        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }

    static let sharedUserScript: WKUserScript = makeUserScript(allowLoopbackFixture: false)

    static func install(in controller: WKUserContentController, allowLoopbackFixture: Bool = false) {
        let script = allowLoopbackFixture ? makeUserScript(allowLoopbackFixture: true) : sharedUserScript
        controller.addUserScript(script)
    }
}
