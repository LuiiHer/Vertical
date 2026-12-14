# Privacy

Privacy is a right, not a premium feature. This is Vertical's pre-release privacy policy. It describes our design commitments and known limitations; it does not represent an independently completed privacy or network-traffic audit.

## Your browser, your data

Vertical does not require a Vertical account or cloud profile. Browser preferences, Spaces, bookmarks, history, session state and other browsing data are designed to be stored locally. WebKit manages website storage, including cookies (separated per Space when Space session isolation is enabled, and ephemeral in Private windows). Local credentials use macOS Keychain-backed storage where supported. Third-party password managers have their own privacy policies and storage behavior. Note: a formal third-party "zero-telemetry" / zero-unexpected-network audit has not yet been completed; macOS system frameworks, WebKit, DNS lookups, search engines, favicons, extensions, and any future configured update endpoints can still generate network traffic.

Vertical is designed without tracking browsing activity or selling browsing data. An optional installation activity counter is planned for a later version. It is not currently implemented. Its exact data handling and consent controls will be documented before release. Network behavior, including experimental integrations, remains subject to verification before public distribution.

## Network activity

An isolated idle check observed no Internet sockets in five samples of the main process. The check did not cover WebKit, XPC, system traffic, or connections between samples.

Browsing necessarily communicates with websites, search providers and their infrastructure. Extensions can contact their own services subject to their permissions. Browser migration, extension installation, favicon retrieval and future update checks may involve network requests depending on the feature and configuration.

The planned updater will retrieve release metadata and packages from project-controlled distribution endpoints once a public release channel is configured. These requests may expose ordinary network metadata such as IP address and request time to the hosting provider. An updater is not yet a verified public feature.

## Content protection

Vertical Shield uses local WebKit content rules. Supported content-blocking extensions may provide additional protection. Blocking effectiveness varies by website, rules and extension compatibility. Experimental fingerprinting protections are not independently validated; Vertical does not promise anonymity, untrackability or comprehensive fingerprint resistance.

## Permissions and private browsing

Website and extension permissions start restricted by default:

- **Camera and microphone (and geolocation on supported macOS versions):** Unset HTTPS origins start blocked and reject requests silently when no recent user interaction occurred inside the active page. On a genuine user-initiated request on an eligible visible HTTPS page, Vertical displays a native confirmation sheet (`Permitir` / `Bloquear`). Selecting **Permitir** stores `"Preguntar"` (`prompt`) for that origin scoped to the active Space (`space:<UUID>|<origin>` for Isolated Spaces, `<origin>` for Shared Spaces) and approves that user interaction; selecting **Bloquear** (or blocking in Shield → *Gestionar permisos*) stores `"Bloqueado"` (`deny`) and keeps subsequent calls silently denied until manually changed.
- **Notifications:** Unset HTTPS origins start at default and prompt only on a page user gesture, scoped per origin and Space.
- **Private browsing:** Private windows use non-persistent WebKit stores, expose denied notification defaults, keep temporary media permission choices strictly in memory without writing them to disk configuration, and are designed to isolate state from regular windows rather than conceal traffic from websites or network operators.

Downloaded files may remain on disk. Review permissions before granting access to sensitive information.

## Import, export and deletion

Your data belongs to you. Migration should be opt-in, with explicit category selection where supported. Credentials should be imported or exported only through authorized mechanisms. Password CSV files and unencrypted bookmark/session exports contain sensitive data; warnings are shown before export—protect those files and remove them securely when no longer needed.

Use the available browser controls to clear local data. Removing the application alone may not remove its profile or exported files. Migration and deletion behavior remain under pre-release testing.

## Feedback and public services

Public repositories, issues, discussions and any future support services operate under their respective hosting privacy policies. Feedback is voluntary. Never post credentials, cookies, tokens, private browsing history or unredacted diagnostic logs. Report security vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

We will verify this policy against each public release and update it when material data-handling practices change. Privacy questions may be submitted through the project's verified contact channels; sensitive reports should follow [SECURITY.md](SECURITY.md).

[Philosophy](PHILOSOPHY.md) · [Known limitations](KNOWN_ISSUES.md) · [Security](SECURITY.md)
