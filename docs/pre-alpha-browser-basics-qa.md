# Browser basics QA

These checks use the isolated arm64 QA bundle, a loopback fixture and a public page without an account.

| Command or flow | Evidence |
| --- | --- |
| ⌘F, ⌘G, ⇧⌘G, Escape | Keyboard events opened and focused the AppKit bar. Searched two matches on loopback and found “documentation” on Example Domain. Escape dismissed the bar. |
| ⌘P | macOS Print sheet opened. Save as PDF produced two pages. PDFKit confirmed the expected text on each page. Also opened Print from an inline PDF. |
| ⌘S | Saved Example Domain as a Web Archive. A cookie-protected inline PDF downloaded through WebKit and matched the source bytes. |
| ⌘O | The macOS chooser opened a local PDF. Both pages rendered. File access is limited to the selection, in a tab with a nonpersistent WebKit store. |
| ⌘L, ⌘T, ⌘W | Navigated to the fixture and public page using the address field. Opened a new tab and closed the selected document. |
| ⌘,, ⌘N, ⇧⌘N | Opened Settings, another normal window and a private window through the keyboard. |
| Ctrl+Tab, Ctrl+Shift+Tab | Tab switching exercised from real web views. The sustained MRU sequence and Space geometry have prior known failures. |
| ⇧⌘T, ⌘R, ⇧⌘R, ⌘D | Reopened a closed tab, reloaded normally and from origin, and saved a favorite from the keyboard. |
| ⌘+/−/0 | Measured the HTML viewport change from 1008 to 916 CSS pixels and back. ⌘= also zoomed in. PDF zoom was outside that measurement. |
| ⌘[/] | Menu targets reviewed. The test did not confirm both keyboard directions across web and PDF. |
| ⌘A/Z and ⇧⌘Z | Selected all in a real HTML input, replaced its text, undid, and redid the edit. |
| ⌘C/V/X | Menu uses AppKit's responder chain. Native paste isolation uses a fixture pasteboard. Full system clipboard replay is pending. |

Remote PDFs use the originating WebKit session. A PDF attachment downloaded without navigation and matched the source bytes. Saving sends another WebKit download request against the current URL, so a one-use URL can still reject the download. Local PDF tabs are excluded from session restoration and the extension tab list.

## Picture in Picture

A temporary diagnostic invoked WebKit's public DOM methods for both a playing H.264 fixture and Big Buck Bunny on YouTube. Both reported PiP unavailable. The macOS WebKit embedder default is disabled. WebKit's own MiniBrowser enables it with a private preference, and the public configuration property in the SDK is in the iOS-family section. The diagnostic was removed from the candidate. PiP remains a release blocker for this sprint.

- [WebKit embedder defaults](https://github.com/WebKit/WebKit/blob/main/Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml)
- [WebKit MiniBrowser configuration](https://github.com/WebKit/WebKit/blob/main/Tools/MiniBrowser/mac/AppDelegate.m)
- [Public WebKit configuration header](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/Cocoa/WKWebViewConfiguration.h)
