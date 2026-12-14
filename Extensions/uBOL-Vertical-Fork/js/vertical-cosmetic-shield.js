(() => {
    if (globalThis.__verticalUbolCosmeticInstalled) return;
    globalThis.__verticalUbolCosmeticInstalled = true;

    const style = document.createElement('style');
    style.textContent = `
        ins.adsbygoogle,
        .adsbygoogle,
        .vast-blocker,
        [id^="google_ads_iframe_"],
        [data-ad-overlay="true"] {
            display: none !important;
            visibility: hidden !important;
            pointer-events: none !important;
        }
    `;
    (document.head || document.documentElement).appendChild(style);
})();
