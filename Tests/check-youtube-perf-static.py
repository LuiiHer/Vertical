#!/usr/bin/env python3
"""Static source-invariant regression checks for YouTube input/shield and idle/hibernation perf fixes.

Pure static file inspection only: compiles or executes no app, fixture, profile, or binary.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent


def read_rel(rel_path: str) -> str:
    return (ROOT / rel_path).read_text(encoding="utf-8")


def extract_block(text: str, marker: str, length: int = 1600) -> str:
    idx = text.find(marker)
    assert idx != -1, f"Missing marker: {marker}"
    return text[idx : idx + length]


def main() -> int:
    failures = []

    def check(cond: bool, label: str) -> None:
        if not cond:
            failures.append(label)

    # 1. BrowserPrivacy.swift: tracking area must not track during mouse drags.
    privacy = read_rel("Sources/Vertical/BrowserPrivacy.swift")
    tracking_view = extract_block(privacy, "final class BrowserTrackingView: NSView", 800)
    check(".enabledDuringMouseDrag" not in tracking_view,
          "BrowserTrackingView NSTrackingArea must exclude .enabledDuringMouseDrag")

    # 2. VerticalController.swift: drag hover bypass, targeted audio badge update, unified hibernation teardown.
    controller = read_rel("Sources/Vertical/VerticalController.swift")
    page_host_setup = extract_block(controller, "let host = PageHostView()", 300)
    check("cornerCurve = .continuous" in page_host_setup,
          "PageHostView layer must use .continuous cornerCurve")

    mouse_monitor = extract_block(controller, "return event\n            }\n            switch event.type {", 1200)
    check("case .leftMouseDragged:" in mouse_monitor and
          "self.qaHoverPoint == nil && self.hoverTimer == nil && self.hoverDeadline == nil" in mouse_monitor,
          "mouseMonitor must skip sampleHover() during non-hover mouse drags")

    sample_hover = extract_block(controller, "private func sampleHover()", 1100)
    drag_guard_idx = sample_hover.find("if qaHoverPoint == nil && NSEvent.pressedMouseButtons != 0")
    mouse_loc_idx = sample_hover.find("mouseLocationOutsideOfEventStream")
    check(drag_guard_idx != -1 and (mouse_loc_idx == -1 or drag_guard_idx < mouse_loc_idx),
          "sampleHover() must short-circuit pressed mouse buttons before querying window mouse location")

    audio_badge = extract_block(controller, "private func updateAudioBadge(for tab: Tab)", 500)
    check("updateNavigationPresentation(for: tab)" in audio_badge and "syncBrowserState()" not in audio_badge,
          "updateAudioBadge(for:) must perform targeted updateNavigationPresentation instead of full syncBrowserState()")

    nav_pres = extract_block(controller, "private func updateNavigationPresentation(for tab: Tab)", 1500)
    check("previous.hasAudioPlaying != next.hasAudioPlaying" in nav_pres,
          "updateNavigationPresentation(for:) must propagate audio/mute/discarded changes to favorites")

    probe_hib = extract_block(controller, "self.canHibernate(tab, web: web, now: currentTime)", 500)
    manual_hib = extract_block(controller, "private func performManualHibernate(_ tab: Tab, web: WKWebView)", 800)
    finish_hib = extract_block(controller, "private func finishTabHibernation(_ tab: Tab", 800)
    check("self.finishTabHibernation(tab, web: web, state: state, urlString: url.absoluteString)" in probe_hib,
          "probeHibernation must route teardown through finishTabHibernation")
    check("finishTabHibernation(tab, web: web, state: state, urlString: web.url?.absoluteString)" in manual_hib,
          "performManualHibernate must route teardown through finishTabHibernation")
    check("didCloseTab(tab, windowIsClosing: false)" in finish_hib
          and 'tab.data["hasAudioPlaying"] = false' in finish_hib
          and "tab.isColdRestored = false" in finish_hib,
          "finishTabHibernation must notify extension controller and reset audio/cold-restore flags")

    discard_web = extract_block(controller, "private func discardExternalWebView(_ web: WKWebView)", 500)
    check("lastWebInteraction.removeValue(forKey: ObjectIdentifier(web))" in discard_web,
          "discardExternalWebView(_:) must remove lastWebInteraction entry")

    # 3. NativeShellView.swift: avoid identity full-window RailTintMask and avoid extra clipShape over PageHostRepresentable.
    shell_view = read_rel("Sources/Vertical/UI/NativeShellView.swift")
    rail_bg = extract_block(shell_view, ".frame(maxWidth: .infinity, maxHeight: .infinity)\n        .background {", 700)
    check("if !isClearFloating && railUsesOwnBackdrop {" in rail_bg,
          "RailTintMask must only attach when floating hover rail uses its own backdrop")

    canvas_fn = extract_block(shell_view, "private func canvas(favoritesExpandedWidth: CGFloat)", 3200)
    check("if hasCanvasOverlay {" in canvas_fn,
          "canvas must scope overlay clipping to SwiftUI overlays rather than PageHostRepresentable")
    post_zstack = canvas_fn.split("        .padding(EdgeInsets(", 1)[0]
    trailing_modifiers = post_zstack[post_zstack.rfind("        .frame(maxWidth: .infinity, maxHeight: .infinity)") :]
    check(".clipShape(" not in trailing_modifiers,
          "canvas outer container wrapping PageHostRepresentable must not apply .clipShape()")

    # 4. VerticalShieldEngine.swift: ad-class gate in playerObs, ad-mute restore, and bounded/debounced body discovery.
    shield = read_rel("Sources/Vertical/VerticalShieldEngine.swift")
    shield_observer = extract_block(shield, "// 3. Fallback:", 6000)
    check("function onPlayerClassMutation()" in shield_observer
          and "playerObs = new MutationObserver(onPlayerClassMutation)" in shield_observer
          and "function isAdState(player)" in shield_observer
          and "function restoreAdMuteIfNeeded(player)" in shield_observer
          and "savedMutedBeforeAd" in shield_observer,
          "YouTube Shield playerObs must gate sweep scheduling on ad-showing/ad-interrupting and restore video.muted after ads")
    check("bodyDeadlineTimer = setTimeout(stopBodyDiscovery, 4000)" in shield_observer
          and re.search(r"visibilitychange", shield_observer) is not None
          and "clearSweepTimer()" in shield_observer,
          "YouTube Shield observer must bound body discovery duration and pause cleanly when document is hidden")

    # 5. YouTubePlayerFix.swift: disable -webkit-user-drag & dragstart hijack on YouTube sliders unconditionally.
    yt_fix = read_rel("Sources/Vertical/YouTubePlayerFix.swift")
    check("-webkit-user-drag: none !important" in yt_fix
          and "user-select: none !important" in yt_fix
          and 'addEventListener("dragstart"' in yt_fix
          and 'addEventListener("selectstart"' in yt_fix
          and "vertical-yt-volume-dragging" in yt_fix
          and "event.preventDefault()" in yt_fix,
          "YouTubePlayerFix must disable -webkit-user-drag, prevent capture dragstart/selectstart, and hold volume panel during drag")

    make_ext_web = extract_block(controller, "private func makeExternalWebView(", 2600)
    install_idx = make_ext_web.find("YouTubePlayerFix.install(in: pageConfig.userContentController)")
    supplied_guard_idx = make_ext_web.find("if !usesSuppliedConfig {")
    check(install_idx != -1 and supplied_guard_idx != -1 and install_idx < supplied_guard_idx,
          "VerticalController.makeExternalWebView must install YouTubePlayerFix before if !usesSuppliedConfig")

    create_web = extract_block(controller, "createWebViewWith configuration: WKWebViewConfiguration", 3800)
    check("YouTubePlayerFix.install(in: configuration.userContentController)" in create_web
          and "VerticalWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: configuration)" in create_web,
          "VerticalController createWebViewWith popup must use VerticalWebView and install YouTubePlayerFix")

    # 6. BrowserPreview.swift: Peek close() must notify closed callback once even without popoverDidClose,
    #    and VerticalWebView/PreviewInteractionPanel must block window-background drag inside pages.
    preview = read_rel("Sources/Vertical/BrowserPreview.swift")
    check("override var mouseDownCanMoveWindow: Bool { false }" in preview
          and "isMovableByWindowBackground = !inPage" in preview,
          "BrowserPreview must keep VerticalWebView.mouseDownCanMoveWindow false and guard Float window drag inside page")
    preview_close = extract_block(preview, "private func notifyClosedOnce()", 800)
    check("didNotifyClosed = true" in preview_close
          and "notifyClosedOnce()" in extract_block(preview, "@objc func close()", 500)
          and "notifyClosedOnce()" in extract_block(preview, "func popoverDidClose(_ notification: Notification)", 250),
          "BrowserPreview.close() and popoverDidClose() must invoke notifyClosedOnce() to release Peek WKWebView")

    # 7. NativeShellView.swift & AppKitSidebarTreeView.swift: RailWidthFrame decouples frame ticks from sidebar body; cell caches & O(N) removal.
    check("private struct RailWidthFrame: ViewModifier, Animatable" in shell_view
          and "if !singleSidebar && !pinned {" in shell_view,
          "RailReveal must isolate Animatable width frames into RailWidthFrame and skip hidden compact sidebar when pinned")
    tree_view = read_rel("Sources/Vertical/UI/AppKitSidebarTreeView.swift")
    check("private enum SidebarTitleHeightCache" in tree_view
          and "static func titleFontReduction(for titleWidth: CGFloat?)" in tree_view
          and "recycledIDs.contains(ObjectIdentifier($0))" in tree_view,
          "AppKitSidebarTreeView must use SidebarTitleHeightCache, normalized titleFontReduction, and Set-based exitingCells removal")

    for failure in failures:
        print(f"FAIL: {failure}", file=sys.stderr)
    print(f"[YOUTUBE_PERF_STATIC] 7 checks executed; {len(failures)} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
