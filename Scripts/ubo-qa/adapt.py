"""Apply the Vertical QA host adaptation to a verified, freshly unpacked release."""
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
manifest_path = root / 'manifest.json'
manifest = json.loads(manifest_path.read_text())
assert manifest['version'] == '1.76.0' and manifest['manifest_version'] == 2
manifest['background']['persistent'] = False
manifest['permissions'].remove('webRequestBlocking')
manifest['permissions'].append('nativeMessaging')
# Upstream guards these URLs with a blocking listener. Keep them private here.
manifest['web_accessible_resources'] = []
manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')


def replace(path, before, after):
    file = root / 'js' / path
    text = file.read_text()
    if text.count(before) != 1:
        raise ValueError(f'Unexpected upstream source in {path}')
    file.write_text(text.replace(before, after))


replace('webext.js', 'const thisArg = chrome.privacy[category][setting];',
        'const thisArg = chrome.privacy?.[category]?.[setting];\n        if (!thisArg) { continue; }')
replace('vapi-background.js', """    browser.webRequest.onBeforeRequest.addListener(
        guard,
        {
            urls: [ root + 'web_accessible_resources/*' ]
        },
        [ 'blocking' ]
    );""", '')
replace('vapi-background.js', """        browser.webRequest.onBeforeRequest.addListener(
            details => {
                this.normalizeDetails(details);
                if ( this.suspendDepth !== 0 && details.tabId >= 0 ) {
                    return this.suspendOneRequest(details);
                }
                return this.onBeforeSuspendableRequest(details);
            },
            this.denormalizeFilters({ urls: [ 'http://*/*', 'https://*/*' ] }),
            [ 'blocking' ]
        );""", '')
replace('vapi-background.js', 'browser.webRequest.handlerBehaviorChanged();',
        'browser.webRequest.handlerBehaviorChanged?.();')
replace('start.js', '    webRequest.start();', """    // Native policy is applied by the Vertical host. Do not log observational
    // events as if the MV2 listener had enforced a network decision.
    void webRequest;
    await publishPolicy(µb);""")
replace('start.js', 'browser.runtime.onUpdateAvailable.addListener(',
        'browser.runtime.onUpdateAvailable?.addListener(')
replace('start.js', "import webRequest from './traffic.js';",
        "import webRequest from './traffic.js';\nimport { publishPolicy } from './vertical-policy.js';")
replace('storage.js', '    return io.put(this.userFiltersPath, content);',
        '    return io.put(this.userFiltersPath, content).then(async result => {\n'
        '        await publishPolicy(this, content);\n        return result;\n    });')
replace('storage.js', "    vAPI.storage.set({ netWhitelist: this.trustedSites.toLines() });",
        "    vAPI.storage.set({ netWhitelist: this.trustedSites.toLines() });\n    void publishPolicy(this);")
replace('storage.js', '    return vAPI.storage.set({ selectedFilterLists: newKeys });',
        '    return vAPI.storage.set({ selectedFilterLists: newKeys }).then(async result => {\n'
        '        if (oldKeys.includes(this.userFiltersPath) !== newKeys.includes(this.userFiltersPath)) {\n'
        '            await publishPolicy(this);\n        }\n        return result;\n    });')
file = root / 'js/storage.js'
file.write_text("import { publishPolicy } from './vertical-policy.js';\n" + file.read_text())
(root / 'js/vertical-policy.js').write_bytes(Path(__file__).with_name('policy.js').read_bytes())
(root / 'js/vertical-projection.js').write_bytes(Path(__file__).with_name('projection.js').read_bytes())
file = root / 'background.html'
file.write_text(file.read_text().replace('src="js/start.js"', 'src="js/vertical-bootstrap.js"'))
(root / 'js/vertical-bootstrap.js').write_text("""void import('./start.js').then(async () => {
    const core = (await import('./background.js')).default;
    return core.isReadyPromise;
}).catch(error => browser.runtime.sendNativeMessage('vertical-ubo-policy', {
    failure: String(error) + ' ' + (error.stack || ''),
}));
""")
replace('vapi-common.js', "const extensionOrigin = browser.runtime.getURL('');",
        "const extensionOrigin = browser.runtime.getURL('/');")
replace('vapi-common.js', 'vAPI.getURL = browser.runtime.getURL;',
        "vAPI.getURL = path => browser.runtime.getURL(path || '/');")
replace('vapi-background.js', 'browser.webNavigation.onCreatedNavigationTarget.addListener(',
        'browser.webNavigation.onCreatedNavigationTarget?.addListener(')
replace('vapi-background.js', """        port.onMessage.addListener((request, port) =>
            this.onPortMessage(request, port)
        );""", """        port.onMessage.addListener(request => this.onPortMessage(request, port));""")
replace('vapi-background.js', """        portDetails.privileged = origin !== undefined
            ? origin === this.PRIVILEGED_ORIGIN
            : url.startsWith(this.PRIVILEGED_ORIGIN);""", """        // WebKit owns sender.url. Only this exact extension origin is privileged.
        portDetails.privileged = typeof url === 'string' &&
            url.startsWith(this.PRIVILEGED_ORIGIN + '/');""")
replace('vapi-background.js', '        port.sender = undefined;', '')
replace('popup-fenix.js', """            await new Promise(resolve => {
                self.requestAnimationFrame(( ) => { resolve(); });
            });""", """            await new Promise(resolve => {
                const timer = self.setTimeout(resolve, 60);
                self.requestAnimationFrame(() => {
                    self.clearTimeout(timer);
                    resolve();
                });
            });""")
replace('popup-fenix.js', """            checkViewport();
        }
    });
}""", """            checkViewport();
        }
    }).catch(error => {
        document.body.dataset.verticalError = String(error);
    });
}""")
popup = root / 'popup-fenix.html'
popup.write_text(popup.read_text().replace('</head>', '<link rel="stylesheet" href="css/vertical-partial.css">\n</head>'))
(root / 'css/vertical-partial.css').write_text("""
#basicStats, #firewall, #firewall-vspacer, #gotoZap, #gotoPick, #gotoReport,
#no-popups, #no-large-media, #no-remote-fonts, #no-scripting,
a[target="uBOLogger"] { display: none !important; }
""")
popup.write_text(popup.read_text().replace('src="js/popup-fenix.js"', 'src="js/vertical-popup.js"'))
(root / 'js/vertical-popup.js').write_text("""try {
    await import('./popup-fenix.js');
} catch (error) {
    document.body.dataset.verticalError = String(error) + ' ' + (error.stack || '');
}
""")
replace('vapi.js', 'var vAPI = self.vAPI;', """// The system WKWebView does not expose idle callbacks in every world.
if ( typeof self.requestIdleCallback !== 'function' ) {
    self.requestIdleCallback = callback => self.setTimeout(() =>
        callback({ didTimeout: true, timeRemaining: () => 0 }), 1);
    self.cancelIdleCallback = id => self.clearTimeout(id);
}
var vAPI = self.vAPI;""")
replace('i18n.js', 'const i18n$ = (...args) => i18n.getMessage(...args);',
        "const i18n$ = (name, ...args) => name ? i18n.getMessage(name, ...args) : '';")
popup.write_text(popup.read_text().replace('<html id="uBO-popup-panel">', '<html id="uBO-popup-panel" class="vertical-ubo-compact">'))
with (root / 'css/vertical-partial.css').open('a') as style:
    style.write("""
:root.vertical-ubo-compact body { margin: 0; width: 260px; min-width: 0; }
:root.vertical-ubo-compact #panes { display: block; }
:root.vertical-ubo-compact #main { width: 260px; min-width: 0; max-width: none; }
:root.vertical-ubo-compact #moreOrLess,
:root.vertical-ubo-compact hr[data-more] { display: none !important; }
:root.vertical-ubo-compact #basicTools { display: flex !important; }
""")
replace('popup-fenix.js', """    let url = dom.attr(ev.target, 'href');""", """    let url = this.getAttribute('href');
    if ( url === 'dashboard.html' ) {
        self.location.assign(vAPI.getURL('/dashboard.html'));
        return;
    }""")

# WebKit can resolve relative extension navigations against the MV2 background
# page. Set the dashboard fragment in place and give its iframe an absolute URL.
replace('dashboard.js', '        self.location.replace(`#${pane}`);',
        "        self.history.replaceState(null, '', browser.runtime.getURL(`dashboard.html#${pane}`));")
replace('dashboard.js', '        iframe.contentWindow.location.replace(pane);',
        '        iframe.contentWindow.location.replace(browser.runtime.getURL(pane));')
