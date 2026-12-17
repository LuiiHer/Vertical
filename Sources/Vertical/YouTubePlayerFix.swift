import Foundation
import WebKit

/// Fixes WebKit native drag-session hijacking and autohide collapse on YouTube player controls.
///
/// YouTube marks `.ytp-volume-slider` (and scrubber elements) `draggable="true"`, which
/// maps to `-webkit-user-drag: element` in WebKit and starts an AppKit drag-and-drop session
/// on pointer drag, stalling `mousemove`/`volumechange` until mouse-up. Disabling
/// `-webkit-user-drag`, stripping `draggable` on slider interaction, preventing capture-phase
/// `dragstart`/`selectstart`, and holding `.ytp-volume-panel` open while dragging keeps
/// pointer dragging continuous in normal tabs, popups, Peek, and Float windows.
@MainActor
enum YouTubePlayerFix {
    static let playerSliderSelector = [
        ".html5-video-player .ytp-volume-area",
        ".html5-video-player .ytp-mute-button",
        ".html5-video-player .ytp-volume-panel",
        ".html5-video-player .ytp-volume-slider",
        ".html5-video-player .ytp-volume-slider *",
        ".html5-video-player .ytp-volume-slider-handle",
        ".html5-video-player .ytp-progress-bar",
        ".html5-video-player .ytp-progress-bar *",
        ".html5-video-player .ytp-progress-bar-container",
        ".html5-video-player .ytp-scrubber-container",
        ".html5-video-player .ytp-slider",
        ".html5-video-player .ytp-slider *",
        ".html5-video-player [role=\"slider\"]"
    ].joined(separator: ", ")

    private static let volumeSliderSelector = [
        ".html5-video-player .ytp-volume-slider",
        ".html5-video-player .ytp-volume-slider *",
        ".html5-video-player .ytp-volume-slider-handle",
        ".html5-video-player .ytp-volume-panel"
    ].joined(separator: ", ")

    private static let installedFlags = NSMapTable<WKUserContentController, NSNumber>.weakToStrongObjects()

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
          var VOLUME_SLIDER_SELECTOR = '\(volumeSliderSelector)';
          var STYLE_ID = "vertical-yt-player-drag-fix";
          var DRAG_CLASS = "vertical-yt-volume-dragging";
          var activeVolumeDrag = false;
          var bootObserver = null;

          function ensureStyle() {
            if (document.getElementById(STYLE_ID)) return true;
            var target = document.head || document.documentElement;
            if (!target) return false;
            var style = document.createElement("style");
            style.id = STYLE_ID;
            style.textContent =
              SLIDER_SELECTOR + " { " +
              "-webkit-user-drag: none !important; " +
              "user-select: none !important; " +
              "-webkit-user-select: none !important; " +
              "touch-action: none; " +
              "} " +
              "html." + DRAG_CLASS + " .html5-video-player .ytp-chrome-bottom { " +
              "opacity: 1 !important; pointer-events: auto !important; " +
              "} " +
              "html." + DRAG_CLASS + " .html5-video-player .ytp-volume-panel { " +
              "width: 52px !important; margin-right: 3px !important; " +
              "} " +
              "html." + DRAG_CLASS + " .html5-video-player.ytp-big-mode .ytp-volume-panel { " +
              "width: 78px !important; margin-right: 5px !important; " +
              "}";
            target.appendChild(style);
            if (bootObserver) {
              bootObserver.disconnect();
              bootObserver = null;
            }
            return true;
          }

          if (!ensureStyle()) {
            if (typeof MutationObserver === "function") {
              bootObserver = new MutationObserver(function () {
                ensureStyle();
              });
              bootObserver.observe(document, { childList: true, subtree: true });
            }
            if (document.readyState === "loading") {
              document.addEventListener("DOMContentLoaded", ensureStyle, { once: true });
            }
          }
          document.addEventListener("yt-navigate-finish", ensureStyle, { passive: true });

          function elementFromTarget(target) {
            return target && target.nodeType === 1 ? target : (target && target.parentElement);
          }

          function clearDraggableInPlayer(element) {
            var player = element.closest(".html5-video-player");
            var cur = element;
            while (cur && cur !== player && cur !== document.documentElement) {
              if (cur.draggable || cur.hasAttribute("draggable")) {
                cur.draggable = false;
                cur.removeAttribute("draggable");
              }
              cur = cur.parentElement;
            }
          }

          function startSliderInteraction(event) {
            if (event.button !== undefined && event.button !== 0) return;
            var element = elementFromTarget(event.target);
            if (!element || typeof element.closest !== "function") return;
            var sliderEl = element.closest(SLIDER_SELECTOR);
            if (!sliderEl) return;
            ensureStyle();
            clearDraggableInPlayer(element);
            if (element.closest(VOLUME_SLIDER_SELECTOR)) {
              activeVolumeDrag = true;
              if (document.documentElement) {
                document.documentElement.classList.add(DRAG_CLASS);
              }
            }
          }

          function endSliderInteraction() {
            if (!activeVolumeDrag) return;
            activeVolumeDrag = false;
            if (document.documentElement) {
              document.documentElement.classList.remove(DRAG_CLASS);
            }
          }

          document.addEventListener("pointerdown", startSliderInteraction, true);
          document.addEventListener("mousedown", startSliderInteraction, true);
          document.addEventListener("pointerup", endSliderInteraction, true);
          document.addEventListener("mouseup", endSliderInteraction, true);
          document.addEventListener("pointercancel", endSliderInteraction, true);
          window.addEventListener("blur", function (event) {
            if (event.target === window) endSliderInteraction();
          }, false);

          document.addEventListener("dragstart", function (event) {
            var element = elementFromTarget(event.target);
            if (activeVolumeDrag || (element && typeof element.closest === "function" && element.closest(SLIDER_SELECTOR))) {
              event.preventDefault();
            }
          }, true);

          document.addEventListener("selectstart", function (event) {
            var element = elementFromTarget(event.target);
            if (activeVolumeDrag || (element && typeof element.closest === "function" && element.closest(SLIDER_SELECTOR))) {
              event.preventDefault();
            }
          }, true);
        })();
        """

        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }

    static let sharedUserScript: WKUserScript = makeUserScript(allowLoopbackFixture: false)

    static func install(in controller: WKUserContentController, allowLoopbackFixture: Bool = false) {
        let bit = allowLoopbackFixture ? 2 : 1
        let existing = installedFlags.object(forKey: controller)?.intValue ?? 0
        guard (existing & bit) == 0 else { return }
        installedFlags.setObject(NSNumber(value: existing | bit), forKey: controller)
        let script = allowLoopbackFixture ? makeUserScript(allowLoopbackFixture: true) : sharedUserScript
        controller.addUserScript(script)
    }
}
