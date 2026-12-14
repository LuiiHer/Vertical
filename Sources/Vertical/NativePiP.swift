import AppKit
import Foundation
import WebKit
import WebKitAudioSPI

/// Native macOS Picture-in-Picture support via WebKit's system PiP window (not a custom floating window).
///
/// Attribution (MIT License):
/// macOS WebKit PiP enablement (`_setAllowsPictureInPictureMediaPlayback:`), App Nap assertion lifecycle
/// while a tab holds a system PiP window, window occlusion pause/restore during active PiP
/// (`_setWindowOcclusionDetectionEnabled:`), return-to-inline tab restoration
/// (`_webViewFullscreenMayReturnToInline:`), and largest-ready-video DOM selection script are adapted
/// under the MIT License from `driceroland/Search`
/// (`Sources/Search/NativePiP.swift`, `Tab.swift`, `Stage.swift`, and `Browser.swift`,
/// commit `3e37194be6b4186f7bf97fbede6ac79ef55e054a`), Copyright (c) 2026 Office Commun.
/// See `licenses/Search-MIT.txt`.
///
/// All experimental WebKit selectors are invoked exclusively through guarded runtime signature checks
/// in `WebKitAudioSPI` with automatic no-op fallback if unsupported, and strictly respect site
/// playback/DRM/presentation restrictions without bypassing security controls.
enum NativePiP {
    @MainActor private static let activeTabs = NSHashTable<Tab>.weakObjects()
    @MainActor private static var activity: NSObjectProtocol?
    @MainActor private static var sweepTimer: Timer?

    /// Enables or disables WebKit's Picture-in-Picture preference via guarded SPI.
    /// Returns `false` cleanly if the runtime does not expose the selector.
    @discardableResult
    static func allow(_ preferences: WKPreferences, on: Bool = true) -> Bool {
        VerticalSetAllowsPictureInPictureMediaPlayback(preferences, on)
    }

    #if VERTICAL_ISOLATED_BUILD
    @MainActor
    static var qaIsAwake: Bool { activity != nil }
    #endif

    @MainActor
    static func keepAwake(for tab: Tab, active: Bool) {
        if active {
            activeTabs.add(tab)
        } else {
            activeTabs.remove(tab)
        }
        settleActivity()
    }

    @MainActor
    private static func settleActivity() {
        let needed = !activeTabs.allObjects.isEmpty
        if needed, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Picture in Picture"
            )
            sweepTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
                MainActor.assumeIsolated { settleActivity() }
            }
            sweepTimer?.tolerance = 5.0
        } else if !needed, let token = activity {
            activity = nil
            sweepTimer?.invalidate()
            sweepTimer = nil
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    @MainActor
    static func occlusionDetectionEnabled(_ web: WKWebView) -> Bool {
        VerticalWindowOcclusionDetectionEnabled(web)
    }

    @MainActor
    @discardableResult
    static func setOcclusionDetection(_ web: WKWebView, enabled: Bool) -> Bool {
        VerticalSetWindowOcclusionDetectionEnabled(web, enabled)
    }

    /// Toggles macOS native Picture-in-Picture on the largest ready/playing video via public DOM APIs.
    /// Returns `"in"`, `"out"`, `"none"`, or `"refused"`. Never bypasses DRM or presentation locks.
    static func toggleScript(allowPaused: Bool = true) -> String {
        """
        (function () {
          var allowPaused = \(allowPaused ? "true" : "false");
          var videos = document.querySelectorAll('video');
          for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            if (v.webkitPresentationMode === 'picture-in-picture') {
              try { v.webkitSetPresentationMode('inline'); return 'out'; } catch (e) { return 'refused'; }
            }
          }
          var best = null, area = 0;
          for (var j = 0; j < videos.length; j++) {
            var w = videos[j];
            if (w.paused || w.ended || w.readyState < 2) continue;
            var box = w.getBoundingClientRect();
            if (box.width * box.height >= area) { area = box.width * box.height; best = w; }
          }
          if (!best && allowPaused) {
            for (var k = 0; k < videos.length; k++) {
              var u = videos[k];
              if (u.readyState < 2) continue;
              var b = u.getBoundingClientRect();
              if (b.width * b.height >= area) { area = b.width * b.height; best = u; }
            }
          }
          if (!best) return 'none';
          if (typeof best.webkitSupportsPresentationMode !== 'function' ||
              !best.webkitSupportsPresentationMode('picture-in-picture')) {
            return 'refused';
          }
          try { best.webkitSetPresentationMode('picture-in-picture'); return 'in'; } catch (e) { return 'refused'; }
        })();
        """
    }

    /// Returns any active Picture-in-Picture video in the document back inline.
    static let exitScript = """
    (function () {
      var videos = document.querySelectorAll('video'), out = false;
      for (var i = 0; i < videos.length; i++) {
        if (videos[i].webkitPresentationMode === 'picture-in-picture') {
          try { videos[i].webkitSetPresentationMode('inline'); out = true; } catch (e) {}
        }
      }
      return out ? 'out' : 'none';
    })();
    """
}
