import CryptoKit
import Foundation
import Security

/// Creates a deterministic, locally adapted copy of an already-verified Chrome MV2/MV3 extension
/// inside the extension's own staging directory, preserving the original CRX3 archive intact.
///
/// Attribution (MIT License):
/// Compatibility prelude patterns (`Symbol.dispose`, `Symbol.asyncDispose`, `requestIdleCallback`,
/// worker `WebSocket` bridge avoiding WebKit's main-thread `WorkerThreadableWebSocketChannel` deadlock,
/// token-scoped same-origin `BroadcastChannel` relays for `chrome.storage.onChanged` and
/// `chrome.runtime.sendMessage`, `storage.set` null-prototype normalization, and
/// `port.onMessage`/`port.onDisconnect` pinning) are adapted under the MIT License from
/// `driceroland/Search` (`Sources/Search/ExtensionShims.swift` & `ExtensionSocket.swift`,
/// commits `e1e383f3051dbe55fa7c9210570a8528f28d5e47` and `cc88ef4a4f193b992805524102d5b95a5c0812ce`), Copyright (c) driceroland.
enum ExtensionAdaptationLayer {
    static let adaptationVersion = 7
    static let compatScriptFilename = "vertical-ext-compat.js"
    static let frameCompatScriptFilename = "vertical-ext-frame-compat.js"
    static let manifestFilename = "adaptation-manifest.json"
    static let startMarker = "/* VERTICAL_EXT_COMPAT_START */"
    static let endMarker = "/* VERTICAL_EXT_COMPAT_END */"
    static let attributionNotice =
        "Includes MV3 WebKit compatibility shims (worker WebSocket deadlock fix, token-scoped same-origin BroadcastChannel relays for storage.onChanged and runtime.sendMessage, token-free embedded frame compat for overlay HTML pages, port event pinning, Symbol.dispose, and requestIdleCallback) adapted under MIT License from driceroland/Search (commit e1e383f3051dbe55fa7c9210570a8528f28d5e47)."

    struct Result {
        let appliedTransforms: [String]
        let summary: String
    }

    /// Minimal, strictly token-free compatibility prelude for secondary/embedded extension HTML pages
    /// (such as inline autofill overlays `overlay/menu*.html`). Never contains `CHANNEL_TOKEN`,
    /// `BroadcastChannel` relays, or worker WebSocket bridges.
    static let frameCompatPreludeJS = """
    /* Vertical Extension Frame Compatibility Prelude v4 (MIT patterns from driceroland/Search) */
    (function (root) {
      "use strict";
      if (!root || root.__verticalExtFrameCompatVersion === 4) return;
      try {
        var loc = root.location && root.location.protocol;
        if (loc !== "webkit-extension:" && loc !== "chrome-extension:" && loc !== "moz-extension:") return;
      } catch (_) { return; }
      Object.defineProperty(root, "__verticalExtFrameCompatVersion", { value: 4, configurable: false });

      if (typeof Symbol === "function") {
        if (!Symbol.dispose) {
          Object.defineProperty(Symbol, "dispose", { value: Symbol.for("Symbol.dispose"), configurable: true });
        }
        if (!Symbol.asyncDispose) {
          Object.defineProperty(Symbol, "asyncDispose", { value: Symbol.for("Symbol.asyncDispose"), configurable: true });
        }
      }

      if (typeof root.requestIdleCallback !== "function") {
        var idleMap = new Map();
        var nextIdleId = 0;
        root.requestIdleCallback = function (cb) {
          var id = ++nextIdleId;
          var timer = setTimeout(function () {
            if (!idleMap.delete(id)) return;
            var start = Date.now();
            cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
          }, 1);
          idleMap.set(id, timer);
          return id;
        };
        root.cancelIdleCallback = function (id) {
          var timer = idleMap.get(id);
          if (timer !== undefined) { idleMap.delete(id); clearTimeout(timer); }
        };
      }

      try {
        var nav = root.navigator;
        if (nav && typeof nav.userAgent === "string" && nav.userAgent.indexOf("Chrome/") === -1) {
          var baseUA = nav.userAgent;
          var chromeUA = baseUA.indexOf("Safari/") !== -1
            ? baseUA.replace(/Version\\/[^\\s]+\\s+Safari\\/[^\\s]+/, "Chrome/131.0.0.0 Safari/537.36")
            : baseUA + " Chrome/131.0.0.0 Safari/537.36";
          Object.defineProperty(nav, "userAgent", { get: function () { return chromeUA; }, configurable: true });
        }
      } catch (_) {}

      var ext = root.chrome || root.browser;
      if (!ext) return;
      var put = function (target, key, value) {
        try { Object.defineProperty(target, key, { value: value, configurable: true, writable: true }); }
        catch (_) { try { target[key] = value; } catch (__) {} }
      };

      // Pin port.onMessage and port.onDisconnect on runtime ports (no reconnect/replay).
      var runtime = ext.runtime;
      if (runtime && typeof runtime.connect === "function") {
        try {
          var pinned = new WeakSet();
          var pinPort = function (port) {
            if (!port || typeof port !== "object" || pinned.has(port)) return port;
            pinned.add(port);
            ["onMessage", "onDisconnect"].forEach(function (evName) {
              var ev = port[evName];
              if (!ev || typeof ev.addListener !== "function") return;
              var origAdd = ev.addListener.bind(ev);
              var origRemove = typeof ev.removeListener === "function" ? ev.removeListener.bind(ev) : function () {};
              var wrapped = new Map();
              var idx = evName === "onMessage" ? 1 : 0;
              put(port, evName, ev);
              put(ev, "addListener", function (fn) {
                if (typeof fn !== "function") return origAdd(fn);
                if (wrapped.has(fn)) return;
                var w = function () { var a = Array.prototype.slice.call(arguments); a[idx] = port; return fn.apply(this, a); };
                wrapped.set(fn, w);
                origAdd(w);
              });
              put(ev, "removeListener", function (fn) {
                var w = wrapped.get(fn);
                wrapped.delete(fn);
                try { origRemove(w || fn); } catch (_) {}
              });
              put(ev, "hasListener", function (fn) { return wrapped.has(fn); });
              put(ev, "hasListeners", function () { return wrapped.size > 0; });
            });
            return port;
          };
          var origConnect = runtime.connect.bind(runtime);
          put(runtime, "connect", function () { return pinPort(origConnect.apply(null, arguments)); });
        } catch (_) {}
      }
    })(typeof globalThis !== "undefined" ? globalThis : self);
    """

    private static func randomChannelToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func compatPreludeJS(channelToken: String, includeEndMarker: Bool = true) -> String {
        let core = """
        /* VERTICAL_EXT_COMPAT_START */
        /* Vertical Extension Compatibility Prelude v7 (MIT patterns from driceroland/Search) */
        (function (root) {
          "use strict";
          if (!root || root.__verticalExtCompatVersion === 7) return;
          try {
            var loc = root.location && root.location.protocol;
            if (loc !== "webkit-extension:" && loc !== "chrome-extension:" && loc !== "moz-extension:") return;
          } catch (_) { return; }
          Object.defineProperty(root, "__verticalExtCompatApplied", { value: true, configurable: true });
          Object.defineProperty(root, "__verticalExtCompatVersion", { value: 7, configurable: false });

          if (typeof Symbol === "function") {
            if (!Symbol.dispose) {
              Object.defineProperty(Symbol, "dispose", { value: Symbol.for("Symbol.dispose"), configurable: true });
            }
            if (!Symbol.asyncDispose) {
              Object.defineProperty(Symbol, "asyncDispose", { value: Symbol.for("Symbol.asyncDispose"), configurable: true });
            }
          }

          if (typeof root.requestIdleCallback !== "function") {
            var idleMap = new Map();
            var nextIdleId = 0;
            root.requestIdleCallback = function (cb) {
              var id = ++nextIdleId;
              var timer = setTimeout(function () {
                if (!idleMap.delete(id)) return;
                var start = Date.now();
                cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
              }, 1);
              idleMap.set(id, timer);
              return id;
            };
            root.cancelIdleCallback = function (id) {
              var timer = idleMap.get(id);
              if (timer !== undefined) { idleMap.delete(id); clearTimeout(timer); }
            };
          }

          try {
            var nav = root.navigator;
            if (nav && typeof nav.userAgent === "string" && nav.userAgent.indexOf("Chrome/") === -1) {
              var baseUA = nav.userAgent;
              var chromeUA = baseUA.indexOf("Safari/") !== -1
                ? baseUA.replace(/Version\\/[^\\s]+\\s+Safari\\/[^\\s]+/, "Chrome/131.0.0.0 Safari/537.36")
                : baseUA + " Chrome/131.0.0.0 Safari/537.36";
              Object.defineProperty(nav, "userAgent", { get: function () { return chromeUA; }, configurable: true });
            }
          } catch (_) {}

          var ext = root.chrome || root.browser;
          if (!ext) return;

          var put = function (target, key, value) {
            try {
              Object.defineProperty(target, key, { value: value, configurable: true, writable: true });
            } catch (_) {
              try { target[key] = value; } catch (__) {}
            }
          };

          var makeEvent = function () {
            var listeners = [];
            return {
              addListener: function (fn) { if (typeof fn === "function" && listeners.indexOf(fn) === -1) listeners.push(fn); },
              removeListener: function (fn) { var idx = listeners.indexOf(fn); if (idx !== -1) listeners.splice(idx, 1); },
              hasListener: function (fn) { return listeners.indexOf(fn) !== -1; },
              hasListeners: function () { return listeners.length > 0; }
            };
          };

          if (!ext.notifications) {
            ext.notifications = {
              onClicked: makeEvent(),
              onButtonClicked: makeEvent(),
              onClosed: makeEvent(),
              create: function () {
                return Promise.reject(new Error("Notifications are not supported."));
              },
              clear: function () {
                return Promise.resolve(false);
              },
              getAll: function (cb) {
                if (typeof cb === "function") cb({});
                return Promise.resolve({});
              }
            };
          }

          if (ext.permissions && typeof ext.permissions.contains === "function") {
            var origPermContains = ext.permissions.contains.bind(ext.permissions);
            put(ext.permissions, "contains", function (perms, cb) {
              try {
                var p = Promise.resolve(origPermContains(perms)).catch(function () { return false; });
                if (typeof cb === "function") { p.then(function (v) { cb(!!v); }); return; }
                return p;
              } catch (_) {
                if (typeof cb === "function") { cb(false); return; }
                return Promise.resolve(false);
              }
            });
          }

          if (ext.windows && typeof ext.windows.create === "function") {
            var origWinCreate = ext.windows.create.bind(ext.windows);
            ext.windows.create = function (opts, cb) {
              if (opts && typeof opts === "object") {
                var clean = Object.assign({}, opts);
                ["left", "top", "width", "height"].forEach(function (k) {
                  if (clean[k] !== undefined && (typeof clean[k] !== "number" || !isFinite(clean[k]))) {
                    delete clean[k];
                  }
                });
                opts = clean;
              }
              return typeof cb === "function" ? origWinCreate(opts, cb) : origWinCreate(opts);
            };
          }

          var runtime = ext.runtime;
          var manifest = {};
          try { if (runtime && typeof runtime.getManifest === "function") manifest = runtime.getManifest() || {}; } catch (_) {}
          var isWorker = typeof root.document === "undefined";
          var isBgPage = false;
          if (!isWorker && root.location) {
            try {
              var bgObj = manifest.background;
              if (bgObj && typeof bgObj.page === "string" && bgObj.page) {
                var bgPath = new URL(bgObj.page, root.location.origin + "/").pathname;
                if (root.location.pathname === bgPath) isBgPage = true;
              } else if (bgObj && Array.isArray(bgObj.scripts) && bgObj.scripts.length > 0) {
                if (root.location.pathname === "/_generated_background_page.html") isBgPage = true;
              }
            } catch (_) {}
          }
          var isBackgroundContext = isWorker || isBgPage;
          var isEmbedded = false;
          if (!isWorker) {
            try { isEmbedded = root.self !== root.top; } catch (_) { isEmbedded = true; }
          }

          // 0a. Fresh-install chrome.runtime.onInstalled delivery for WKWebExtension.
          // WebKit's WKWebExtensionController.load(context) does not synthesize onInstalled({reason:"install"}),
          // so extensions like Bitwarden never run their native first-install initialization (e.g. default inlineMenuVisibility).
          // Strictly one-shot: only fires on genuinely fresh storage with no prior user/account/setting keys,
          // never overrides explicit user choices, and yields if WebKit fires onInstalled natively.
          if (isBackgroundContext && runtime && runtime.onInstalled && typeof runtime.onInstalled.addListener === "function" && ext.storage && ext.storage.local) {
            try {
              var oiEv = runtime.onInstalled;
              var origOiAdd = oiEv.addListener.bind(oiEv);
              var oiListeners = [];
              var oiNativeFired = false;
              var oiScheduled = false;
              put(oiEv, "addListener", function (fn) {
                if (typeof fn !== "function") return origOiAdd(fn);
                if (oiListeners.indexOf(fn) === -1) oiListeners.push(fn);
                origOiAdd(function (details) {
                  oiNativeFired = true;
                  try { ext.storage.local.set({ __vertical_onInstalled_dispatched: true }); } catch (_) {}
                  return fn(details);
                });
                if (!oiScheduled) {
                  oiScheduled = true;
                  setTimeout(function () {
                    if (oiNativeFired) return;
                    try {
                      Promise.resolve(ext.storage.local.get(null)).then(function (all) {
                        var data = (all && typeof all === "object") ? all : {};
                        if (oiNativeFired || data.__vertical_onInstalled_dispatched) return;
                        var hasExistingUserState =
                          data.global_autofillSettingsLocal_inlineMenuVisibility !== undefined ||
                          data.global_browserInitialInstall_extensionInstalled !== undefined ||
                          data.global_account_accounts !== undefined;
                        try { ext.storage.local.set({ __vertical_onInstalled_dispatched: true }); } catch (_) {}
                        if (hasExistingUserState) return;
                        var list = oiListeners.slice();
                        for (var i = 0; i < list.length; i++) {
                          try { list[i]({ reason: "install" }); } catch (_) {}
                        }
                      }).catch(function () {});
                    } catch (_) {}
                  }, 20);
                }
              });
            } catch (_) {}
          }

          // 0. Service Worker WebSocket deadlock guard + browser-hosted WebSocket bridge.
          // WebKit runs WKWebExtension service workers on the WebContent main thread, where
          // WebCore::WorkerThreadableWebSocketChannel blocks on a BinarySemaphore waiting for
          // the main thread — permanently deadlocking the worker and every popup page.
          // Adapted under MIT License from driceroland/Search (ExtensionShims.swift).
          if (isWorker && typeof root.WebSocket === "function") {
            try {
              var hasConnectNative = !!(runtime && typeof runtime.connectNative === "function");
              var nativeConnect = hasConnectNative ? runtime.connectNative.bind(runtime) : null;
              var encodeB64 = function (bytes) {
                var s = "";
                for (var i = 0; i < bytes.length; i += 0x8000) {
                  s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
                }
                return btoa(s);
              };
              var decodeB64 = function (text) {
                var s = atob(text), bytes = new Uint8Array(s.length);
                for (var i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i);
                return bytes.buffer;
              };
              var wsStates = { CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3 };
              var VerticalWorkerWebSocket = function (url, protocols) {
                var parsed;
                try { parsed = new URL(url, root.location.href); } catch (_) {
                  throw new DOMException("The URL '" + url + "' is invalid.", "SyntaxError");
                }
                if (parsed.protocol === "http:") parsed.protocol = "ws:";
                if (parsed.protocol === "https:") parsed.protocol = "wss:";
                if (!/^wss?:$/.test(parsed.protocol) || parsed.hash) {
                  throw new DOMException("The URL '" + url + "' is invalid.", "SyntaxError");
                }
                var list = protocols === undefined ? [] : (Array.isArray(protocols) ? protocols : [protocols]).map(String);
                var selfWs = this;
                var target = new EventTarget();
                this.addEventListener = target.addEventListener.bind(target);
                this.removeEventListener = target.removeEventListener.bind(target);
                this.dispatchEvent = target.dispatchEvent.bind(target);
                Object.defineProperty(this, "url", { value: parsed.href, enumerable: true });
                this.protocol = "";
                this.extensions = "";
                this.binaryType = "blob";
                this.bufferedAmount = 0;
                this.onopen = null;
                this.onmessage = null;
                this.onerror = null;
                this.onclose = null;
                var state = 0;
                var port = null;
                var queue = Promise.resolve();
                var closingMsg = null;
                var origin = parsed.origin;
                var hello = { open: parsed.href, protocols: list, userAgent: (root.navigator && root.navigator.userAgent) || "" };

                Object.defineProperty(this, "readyState", { get: function () { return state; }, enumerable: true });

                var fire = function (type, init) {
                  var ev;
                  if (type === "message") ev = new MessageEvent("message", init);
                  else if (type === "close" && typeof CloseEvent === "function") ev = new CloseEvent("close", init);
                  else {
                    ev = new Event(type);
                    if (init) Object.keys(init).forEach(function (k) { Object.defineProperty(ev, k, { value: init[k] }); });
                  }
                  var handler = selfWs["on" + type];
                  if (typeof handler === "function") {
                    try { handler.call(selfWs, ev); } catch (e) { setTimeout(function () { throw e; }, 0); }
                  }
                  selfWs.dispatchEvent(ev);
                };

                var finishClosed = function (code, reason, wasClean) {
                  if (state === 3) return;
                  state = 3;
                  try { if (port) port.disconnect(); } catch (_) {}
                  fire("close", { code: code, reason: reason, wasClean: wasClean });
                };

                this.send = function (data) {
                  if (state === 0) throw new DOMException("WebSocket is still in CONNECTING state.", "InvalidStateError");
                  if (state !== 1 || !port) return;
                  var postMsg = function (m) { try { port.postMessage(m); } catch (_) {} };
                  if (typeof data === "string") {
                    queue = queue.then(function () { postMsg({ send: data }); });
                    return;
                  }
                  var bytesPromise = data instanceof ArrayBuffer ? Promise.resolve(new Uint8Array(data))
                    : ArrayBuffer.isView(data) ? Promise.resolve(new Uint8Array(data.buffer, data.byteOffset, data.byteLength))
                    : (typeof Blob === "function" && data instanceof Blob) ? data.arrayBuffer().then(function (b) { return new Uint8Array(b); })
                    : Promise.resolve(null);
                  queue = queue.then(function () { return bytesPromise; }).then(function (b) {
                    postMsg(b ? { sendBinary: encodeB64(b) } : { send: String(data) });
                  });
                };

                this.close = function (code, reason) {
                  if (code !== undefined && code !== 1000 && !(code >= 3000 && code <= 4999)) {
                    throw new DOMException("Invalid close code.", "InvalidAccessError");
                  }
                  if (state >= 2) return;
                  state = 2;
                  closingMsg = { close: code === undefined ? 1000 : code, reason: reason === undefined ? "" : String(reason) };
                  if (!port) {
                    setTimeout(function () { finishClosed(closingMsg.close, closingMsg.reason, false); }, 0);
                    return;
                  }
                  queue = queue.then(function () { try { port.postMessage(closingMsg); } catch (_) {} });
                };

                if (!nativeConnect) {
                  // Fail asynchronously instead of invoking WebKit's deadlocking native Worker WebSocket.
                  setTimeout(function () {
                    if (state === 3) return;
                    fire("error");
                    finishClosed(1006, "Worker WebSocket unavailable without native bridge", false);
                  }, 10);
                  return;
                }

                try {
                  port = nativeConnect("vertical.internal.websocket");
                } catch (_) {
                  setTimeout(function () {
                    if (state === 3) return;
                    fire("error");
                    finishClosed(1006, "", false);
                  }, 10);
                  return;
                }

                var ready = false;
                var tries = 0;
                var sendOpen = function () {
                  if (ready || state === 3) return;
                  if (tries++ >= 15) {
                    fire("error");
                    finishClosed(1006, "", false);
                    return;
                  }
                  try { port.postMessage(hello); } catch (_) {}
                  setTimeout(sendOpen, 100 * Math.min(tries, 4));
                };

                port.onMessage.addListener(function (m) {
                  if (!ready) ready = true;
                  if (!m || m.ready === true || state === 3) return;
                  if ("opened" in m && state === 2) {
                    try { if (closingMsg) port.postMessage(closingMsg); } catch (_) {}
                  } else if ("opened" in m) {
                    selfWs.protocol = m.opened || "";
                    state = 1;
                    fire("open");
                  } else if ("text" in m) {
                    fire("message", { data: m.text, origin: origin });
                  } else if ("binary" in m) {
                    var buf = decodeB64(m.binary);
                    fire("message", { data: selfWs.binaryType === "arraybuffer" ? buf : new Blob([buf]), origin: origin });
                  } else if ("failed" in m) {
                    fire("error");
                  } else if ("closed" in m) {
                    finishClosed(m.closed, m.reason || "", !!m.clean);
                  }
                });
                port.onDisconnect.addListener(function () {
                  if (state === 3) return;
                  fire("error");
                  finishClosed(1006, "", false);
                });
                sendOpen();
              };

              Object.keys(wsStates).forEach(function (k) {
                Object.defineProperty(VerticalWorkerWebSocket, k, { value: wsStates[k] });
                Object.defineProperty(VerticalWorkerWebSocket.prototype, k, { value: wsStates[k] });
              });
              put(root, "WebSocket", VerticalWorkerWebSocket);
            } catch (_) {}
          }

          // 1. Normalize Object.create(null) items in chrome.storage.*.set (WebKit rejects null-prototype objects).
          if (ext.storage) {
            ["local", "sync", "session"].forEach(function (area) {
              var store = ext.storage[area];
              if (!store || typeof store.set !== "function") return;
              var origSet = store.set.bind(store);
              put(store, "set", function (items) {
                var rest = Array.prototype.slice.call(arguments, 1);
                if (items && typeof items === "object" && Object.getPrototypeOf(items) !== Object.prototype) {
                  items = Object.assign({}, items);
                }
                return origSet.apply(null, [items].concat(rest));
              });
            });
          }

          var CHANNEL_TOKEN = "\(channelToken)";
          var ownBase = "";
          try { if (runtime && typeof runtime.getURL === "function") ownBase = runtime.getURL("").replace(/\\/$/, "") + "/"; } catch (_) {}

          // 2. Token-scoped same-origin BroadcastChannel relay for chrome.storage.onChanged -> custom popup WKWebView.
          // WebKit drops storage.onChanged for pages at default_popup when hosted outside its native action popover.
          if (!isEmbedded && typeof root.BroadcastChannel === "function" && ext.storage && ownBase) {
            try {
              var actionObj = manifest.action || manifest.browser_action || manifest.page_action || {};
              var popupPath = null;
              if (typeof actionObj.default_popup === "string" && actionObj.default_popup) {
                popupPath = new URL(actionObj.default_popup, root.location.origin + "/").pathname;
              }
              if (popupPath) {
                var storageRelay = new root.BroadcastChannel("vertical-ext-storage-" + CHANNEL_TOKEN);
                if (isBackgroundContext && ext.storage.onChanged && typeof ext.storage.onChanged.addListener === "function") {
                  ext.storage.onChanged.addListener(function (changes, area) {
                    try { storageRelay.postMessage({ t: CHANNEL_TOKEN, from: "w", changes: changes, area: area, at: Date.now() }); } catch (_) {}
                  });
                } else if (!isBackgroundContext && root.location && root.location.pathname === popupPath) {
                  var allStorageListeners = new Set();
                  var areaStorageListeners = { local: new Set(), sync: new Set(), session: new Set(), managed: new Set() };
                  var recentStorageEvents = new Map();
                  var storageEventKey = function (changes, area) {
                    try { return String(area) + ":" + JSON.stringify(changes); } catch (_) { return null; }
                  };
                  var shouldDeliverStorage = function (changes, area) {
                    var key = storageEventKey(changes, area);
                    if (!key) return true;
                    var now = Date.now();
                    recentStorageEvents.forEach(function (ts, k) { if (now - ts > 400) recentStorageEvents.delete(k); });
                    var prev = recentStorageEvents.get(key);
                    if (prev !== undefined && now - prev <= 400) return false;
                    recentStorageEvents.set(key, now);
                    return true;
                  };
                  var dispatchStorage = function (changes, area) {
                    if (!changes || typeof changes !== "object" || !shouldDeliverStorage(changes, area)) return;
                    Array.from(allStorageListeners).forEach(function (fn) { try { fn(changes, area); } catch (e) { console.error(e); } });
                    var areaSet = areaStorageListeners[area];
                    if (areaSet) {
                      Array.from(areaSet).forEach(function (fn) { try { fn(changes); } catch (e) { console.error(e); } });
                    }
                  };
                  var hookStorageEvent = function (ev, targetSet, nativeArea) {
                    if (!ev || typeof ev !== "object") return;
                    if (typeof ev.addListener === "function") {
                      try {
                        ev.addListener(function (changes, area) {
                          dispatchStorage(changes, nativeArea || area);
                        });
                      } catch (_) {}
                    }
                    put(ev, "addListener", function (fn) { if (typeof fn === "function") targetSet.add(fn); });
                    put(ev, "removeListener", function (fn) { targetSet.delete(fn); });
                    put(ev, "hasListener", function (fn) { return targetSet.has(fn); });
                    put(ev, "hasListeners", function () { return targetSet.size > 0; });
                  };
                  hookStorageEvent(ext.storage.onChanged, allStorageListeners, null);
                  ["local", "sync", "session", "managed"].forEach(function (area) {
                    var store = ext.storage[area];
                    if (store && store.onChanged) hookStorageEvent(store.onChanged, areaStorageListeners[area], area);
                  });
                  storageRelay.onmessage = function (ev) {
                    var data = ev && ev.data;
                    if (!data || data.t !== CHANNEL_TOKEN || data.from !== "w" || !data.changes || typeof data.area !== "string") return;
                    dispatchStorage(data.changes, data.area);
                  };
                }
              }
            } catch (_) {}
          }

          // 3. Token-scoped same-origin BroadcastChannel relay for chrome.runtime.sendMessage <-> onMessage
          // between the extension's own service worker and its own top-level pages (WebKit drops worker->page sendMessage).
          if (!isEmbedded && typeof root.BroadcastChannel === "function" && runtime && typeof runtime.sendMessage === "function" && runtime.onMessage && ownBase) {
            try {
              var msgChannel = new root.BroadcastChannel("vertical-ext-messages-" + CHANNEL_TOKEN);
              var peerId = (isBackgroundContext ? "w:" : "p:") + Math.random().toString(36).slice(2);
              var isOwnExtensionURL = function (u) {
                return typeof u === "string" && u.indexOf(ownBase) === 0;
              };
              var fromOwnPages = function (sender) {
                return !!(sender && sender.id === runtime.id && isOwnExtensionURL(sender.url));
              };
              var canonicalJSON = function (val) {
                try {
                  return JSON.stringify(val, function (_, v) {
                    if (v && typeof v === "object" && !Array.isArray(v)) {
                      var out = {};
                      Object.keys(v).sort().forEach(function (k) { out[k] = v[k]; });
                      return out;
                    }
                    return v;
                  });
                } catch (_) { return null; }
              };
              var heardNatively = new Map();
              var heardRelayed = new Map();
              var bumpCount = function (map, key, delta) {
                var now = Date.now();
                map.forEach(function (v, k) { if (now - v.at > 5000) map.delete(k); });
                var next = ((map.get(key) || {}).n || 0) + delta;
                if (next > 0) {
                  if (map.size > 200) map.clear();
                  map.set(key, { n: next, at: now });
                } else {
                  map.delete(key);
                }
              };
              var hasPending = function (map, key) {
                var entry = map.get(key);
                return !!(entry && Date.now() - entry.at <= 5000 && entry.n > 0);
              };

              var msgListeners = new Set();
              var nativeOnMessage = runtime.onMessage;
              var nativeAddMsg = nativeOnMessage.addListener.bind(nativeOnMessage);
              var nativeAttached = false;
              var relaying = false;

              var dispatchOnMessage = function (message, sender, sendResponse) {
                if (!relaying && !isBackgroundContext && fromOwnPages(sender)) {
                  var k = canonicalJSON(message);
                  if (k) {
                    if (hasPending(heardRelayed, k)) { bumpCount(heardRelayed, k, -1); return undefined; }
                    bumpCount(heardNatively, k, 1);
                  }
                }
                var settled = false;
                var asyncWait = false;
                var replyOnce = function (val) {
                  if (settled) return;
                  settled = true;
                  try { sendResponse(val); } catch (_) {}
                };
                Array.from(msgListeners).forEach(function (fn) {
                  try {
                    var r = fn(message, sender, replyOnce);
                    if (r === true) {
                      asyncWait = true;
                    } else if (r && typeof r.then === "function") {
                      asyncWait = true;
                      r.then(function (v) { if (v !== undefined) replyOnce(v); }, function () {});
                    }
                  } catch (e) {
                    console.error(e);
                  }
                });
                return asyncWait ? true : undefined;
              };

              put(nativeOnMessage, "addListener", function (fn) {
                if (typeof fn !== "function") return;
                msgListeners.add(fn);
                if (!nativeAttached) {
                  nativeAttached = true;
                  nativeAddMsg(function (message, sender, sendResponse) {
                    return dispatchOnMessage(message, sender, sendResponse);
                  });
                }
              });
              put(nativeOnMessage, "removeListener", function (fn) { msgListeners.delete(fn); });
              put(nativeOnMessage, "hasListener", function (fn) { return msgListeners.has(fn); });
              put(nativeOnMessage, "hasListeners", function () { return msgListeners.size > 0; });

              var relayPending = new Map();
              var nextRelayId = 0;

              msgChannel.onmessage = function (ev) {
                var data = ev && ev.data;
                if (!data || data.t !== CHANNEL_TOKEN || data.from === peerId) return;
                if (typeof data.from !== "string" || (data.from.indexOf("w:") !== 0 && data.from.indexOf("p:") !== 0)) return;
                if (data.replyTo && data.to === peerId) {
                  var pending = relayPending.get(data.replyTo);
                  if (pending) pending.reply(data.value);
                  return;
                }
                if (data.relay !== undefined && !isBackgroundContext && msgListeners.size > 0) {
                  // Reject any spoofed sender URL outside this extension's own baseURL.
                  if (!isOwnExtensionURL(data.url)) return;
                  var key = canonicalJSON(data.relay);
                  setTimeout(function () {
                    if (key && hasPending(heardNatively, key)) { bumpCount(heardNatively, key, -1); return; }
                    if (key) bumpCount(heardRelayed, key, 1);
                    var replied = false;
                    var respond = function (value) {
                      if (replied) return;
                      replied = true;
                      if (!data.replyTo) return;
                      var safeVal;
                      try { safeVal = value === undefined ? undefined : JSON.parse(JSON.stringify(value)); } catch (_) { safeVal = undefined; }
                      try { msgChannel.postMessage({ t: CHANNEL_TOKEN, replyTo: data.replyTo, to: data.from, from: peerId, value: safeVal }); } catch (_) {}
                    };
                    relaying = true;
                    try {
                      var kept = dispatchOnMessage(data.relay, { id: runtime.id, url: data.url, origin: root.location.origin }, respond);
                      if (!replied && kept !== true) respond(undefined);
                    } finally {
                      relaying = false;
                    }
                  }, 30);
                }
              };

              var protoSend = Object.getPrototypeOf(runtime) && Object.getPrototypeOf(runtime).sendMessage;
              var origSend = typeof protoSend === "function" ? protoSend : runtime.sendMessage;

              put(runtime, "sendMessage", function () {
                var args = Array.prototype.slice.call(arguments);
                var cb = typeof args[args.length - 1] === "function" ? args.pop() : null;
                var isExternalTarget = typeof args[0] === "string" && args.length > 1;
                var msgPayload = isExternalTarget ? args[1] : args[0];

                var nativePromise;
                try {
                  nativePromise = Promise.resolve(origSend.apply(ext.runtime, args));
                } catch (err) {
                  nativePromise = Promise.reject(err);
                }

                var finalPromise = nativePromise;
                if (!isExternalTarget && msgPayload !== undefined) {
                  var senderUrl = (root.location && isOwnExtensionURL(root.location.href)) ? root.location.href : ownBase;
                  if (isBackgroundContext) {
                    var rid = peerId + ":" + (++nextRelayId);
                    var relayPromise = new Promise(function (resolve) {
                      var done = false;
                      var finish = function (v) {
                        if (done) return;
                        done = true;
                        relayPending.delete(rid);
                        clearTimeout(timer);
                        resolve(v);
                      };
                      var timer = setTimeout(function () { finish(undefined); }, 400);
                      relayPending.set(rid, { reply: function (v) { if (v !== undefined) finish(v); } });
                      try {
                        var cloned = JSON.parse(JSON.stringify(msgPayload));
                        msgChannel.postMessage({ t: CHANNEL_TOKEN, relay: cloned, from: peerId, url: senderUrl, replyTo: rid });
                      } catch (_) {
                        finish(undefined);
                      }
                    });

                    finalPromise = new Promise(function (resolve, reject) {
                      var left = 2;
                      var failure = null;
                      var settled = false;
                      var win = function (v) { if (!settled) { settled = true; resolve(v); } };
                      var none = function () { if (--left === 0) { if (failure) reject(failure); else win(undefined); } };
                      nativePromise.then(function (v) { if (v !== undefined) win(v); else none(); }, function (e) { failure = e; none(); });
                      relayPromise.then(function (v) { if (v !== undefined) win(v); else none(); }, function () { none(); });
                    });
                  } else {
                    try {
                      var siblingCloned = JSON.parse(JSON.stringify(msgPayload));
                      msgChannel.postMessage({ t: CHANNEL_TOKEN, relay: siblingCloned, from: peerId, url: senderUrl });
                    } catch (_) {}
                  }
                }

                if (cb) {
                  finalPromise.then(function (res) { cb(res); }, function () { cb(undefined); });
                  return;
                }
                return finalPromise;
              });
            } catch (_) {}
          }

          // 4. Pin port.onMessage and port.onDisconnect on runtime ports so WebKit doesn't recreate
          // the event object or pass a mismatched port wrapper to listeners (no auto-reconnect/replay).
          if (runtime && typeof runtime.connect === "function" && runtime.onConnect) {
            try {
              var pinnedPorts = new WeakSet();
              var pinPort = function (port) {
                if (!port || typeof port !== "object" || pinnedPorts.has(port)) return port;
                pinnedPorts.add(port);
                ["onMessage", "onDisconnect"].forEach(function (evName) {
                  var ev = port[evName];
                  if (!ev || typeof ev.addListener !== "function") return;
                  var origAdd = ev.addListener.bind(ev);
                  var origRemove = typeof ev.removeListener === "function" ? ev.removeListener.bind(ev) : function () {};
                  var wrapped = new Map();
                  var portArgIndex = evName === "onMessage" ? 1 : 0;
                  put(port, evName, ev);
                  put(ev, "addListener", function (fn) {
                    if (typeof fn !== "function") return origAdd(fn);
                    if (wrapped.has(fn)) return;
                    var w = function () {
                      var a = Array.prototype.slice.call(arguments);
                      a[portArgIndex] = port;
                      return fn.apply(this, a);
                    };
                    wrapped.set(fn, w);
                    origAdd(w);
                  });
                  put(ev, "removeListener", function (fn) {
                    var w = wrapped.get(fn);
                    wrapped.delete(fn);
                    try { origRemove(w || fn); } catch (_) {}
                  });
                  put(ev, "hasListener", function (fn) { return wrapped.has(fn); });
                  put(ev, "hasListeners", function () { return wrapped.size > 0; });
                });
                return port;
              };

              var origConnect = runtime.connect.bind(runtime);
              put(runtime, "connect", function () {
                return pinPort(origConnect.apply(null, arguments));
              });

              var origOnConnectAdd = runtime.onConnect.addListener.bind(runtime.onConnect);
              var origOnConnectRemove = typeof runtime.onConnect.removeListener === "function"
                ? runtime.onConnect.removeListener.bind(runtime.onConnect) : function () {};
              var connectWrapped = new Map();
              put(runtime.onConnect, "addListener", function (fn) {
                if (typeof fn !== "function") return origOnConnectAdd(fn);
                if (connectWrapped.has(fn)) return;
                var w = function (port) { return fn(pinPort(port)); };
                connectWrapped.set(fn, w);
                origOnConnectAdd(w);
              });
              put(runtime.onConnect, "removeListener", function (fn) {
                var w = connectWrapped.get(fn);
                connectWrapped.delete(fn);
                try { origOnConnectRemove(w || fn); } catch (_) {}
              });
              put(runtime.onConnect, "hasListener", function (fn) { return connectWrapped.has(fn); });
            } catch (_) {}
          }
        })(typeof globalThis !== "undefined" ? globalThis : self);
        """
        return includeEndMarker ? (core + "\n" + endMarker) : core
    }

    static func extractChannelToken(in directory: URL) -> String? {
        let compatURL = directory.appendingPathComponent(compatScriptFilename)
        guard let text = try? String(contentsOf: compatURL, encoding: .utf8),
              let range = text.range(of: #"var CHANNEL_TOKEN = "([0-9a-f]{32})";"#, options: .regularExpression) else {
            return nil
        }
        let match = String(text[range])
        guard let q1 = match.firstIndex(of: "\""),
              let q2 = match.lastIndex(of: "\""),
              q1 < q2 else { return nil }
        return String(match[match.index(after: q1)..<q2])
    }

    static func adaptIfNeeded(directory: URL,
                              sourceCRXData: Data,
                              extensionId: String,
                              channelTokenOverride: String? = nil) throws -> Result? {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let mv = manifest["manifest_version"] as? Int,
              mv == 2 || mv == 3 else {
            return nil
        }

        let background = manifest["background"] as? [String: Any]
        let serviceWorker = background?["service_worker"] as? String
        let backgroundPage = background?["page"] as? String
        let backgroundScripts = (background?["scripts"] as? [String])?.filter { !$0.isEmpty } ?? []
        let firstBackgroundScript = (backgroundPage == nil || backgroundPage?.isEmpty == true) ? backgroundScripts.first : nil
        let action = (manifest["action"] ?? manifest["browser_action"] ?? manifest["page_action"]) as? [String: Any]
        let defaultPopup = action?["default_popup"] as? String
        let optionsUI = manifest["options_ui"] as? [String: Any]
        let optionsPage = (optionsUI?["page"] as? String) ?? (manifest["options_page"] as? String)

        guard serviceWorker != nil || backgroundPage != nil || firstBackgroundScript != nil || defaultPopup != nil || optionsPage != nil else {
            return nil
        }

        let token: String
        if let override = channelTokenOverride,
           override.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil {
            token = override
        } else {
            token = randomChannelToken()
        }
        let perms = Set((manifest["permissions"] as? [String] ?? []) + (manifest["optional_permissions"] as? [String] ?? []))
        let includeDNR = perms.contains("declarativeNetRequest") || perms.contains("declarativeNetRequestWithHostAccess")
        let includeMenusOrAlarms = perms.contains("alarms") || perms.contains("contextMenus") || perms.contains("menus")
        let includeOffscreen = perms.contains("offscreen")
        let includeIdle = perms.contains("idle")
        let prelude = compatPreludeJS(channelToken: token, includeEndMarker: false)
            + (includeDNR ? "\n" + dnrCompatJS : "")
            + (includeMenusOrAlarms ? "\n" + menusAndAlarmsCompatJS : "")
            + (includeOffscreen ? "\n" + offscreenCompatJS : "")
            + (includeIdle ? "\n" + idleCompatJS : "")
            + "\n" + endMarker

        let compatURL = directory.appendingPathComponent(compatScriptFilename)
        try Data(prelude.utf8).write(to: compatURL, options: .atomic)

        var transforms: [String] = []
        if let bgScriptPath = serviceWorker ?? firstBackgroundScript, !bgScriptPath.isEmpty {
            let scriptURL = safeChildURL(in: directory, relativePath: bgScriptPath)
            if let scriptURL, FileManager.default.fileExists(atPath: scriptURL.path) {
                let original = try String(contentsOf: scriptURL, encoding: .utf8)
                let cleaned = stripExistingPrelude(from: original)
                let patched = prelude + "\n" + cleaned
                if patched != original {
                    try Data(patched.utf8).write(to: scriptURL, options: .atomic)
                }
                transforms.append((serviceWorker != nil ? "worker:" : "bgscript:") + bgScriptPath)
            }
        }

        let primaryHTMLPaths = Set([defaultPopup, optionsPage, backgroundPage].compactMap { $0 }.filter { !$0.isEmpty })
        for htmlRelPath in primaryHTMLPaths.sorted() {
            guard let htmlURL = safeChildURL(in: directory, relativePath: htmlRelPath),
                  injectCompatScriptTag(in: htmlURL, scriptFilename: compatScriptFilename) else { continue }
            transforms.append("page:\(htmlRelPath)")
        }

        // Inject token-free frame compatibility prelude into web_accessible_resources HTML pages
        // (e.g., Bitwarden's overlay/menu.html, menu-button.html, menu-list.html) so embedded
        // inline-autofill iframes have Symbol.dispose, requestIdleCallback, Chrome UA, and port pinning
        // without ever receiving the private BroadcastChannel token.
        var warHTMLPaths: Set<String> = []
        if let warEntries = manifest["web_accessible_resources"] as? [[String: Any]] {
            for entry in warEntries {
                if let resources = entry["resources"] as? [String] {
                    for res in resources where res.lowercased().hasSuffix(".html") && !res.contains("*") {
                        if !primaryHTMLPaths.contains(res) {
                            warHTMLPaths.insert(res)
                        }
                    }
                }
            }
        } else if let warStrings = manifest["web_accessible_resources"] as? [String] {
            for res in warStrings where res.lowercased().hasSuffix(".html") && !res.contains("*") {
                if !primaryHTMLPaths.contains(res) {
                    warHTMLPaths.insert(res)
                }
            }
        }
        if !warHTMLPaths.isEmpty {
            let frameCompatURL = directory.appendingPathComponent(frameCompatScriptFilename)
            try Data(frameCompatPreludeJS.utf8).write(to: frameCompatURL, options: .atomic)
            for htmlRelPath in warHTMLPaths.sorted() {
                guard let htmlURL = safeChildURL(in: directory, relativePath: htmlRelPath),
                      injectCompatScriptTag(in: htmlURL, scriptFilename: frameCompatScriptFilename) else { continue }
                transforms.append("frame:\(htmlRelPath)")

                // Recognize WebKit's native `webkit-extension:` protocol alongside `safari-web-extension:`
                // inside same-extension overlay scripts (preserving strict origin equality checks).
                let siblingJSRel = String(htmlRelPath.dropLast(5)) + ".js"
                if let jsURL = safeChildURL(in: directory, relativePath: siblingJSRel),
                   FileManager.default.fileExists(atPath: jsURL.path),
                   let jsText = try? String(contentsOf: jsURL, encoding: .utf8),
                   jsText.contains("\"safari-web-extension:\""),
                   !jsText.contains("\"webkit-extension:\"") {
                    let patchedJS = jsText.replacingOccurrences(
                        of: "\"safari-web-extension:\"",
                        with: "\"safari-web-extension:\",\"webkit-extension:\""
                    )
                    if patchedJS != jsText {
                        try Data(patchedJS.utf8).write(to: jsURL, options: .atomic)
                        transforms.append("scheme:\(siblingJSRel)")
                    }
                }
            }
        }

        guard !transforms.isEmpty else {
            try? FileManager.default.removeItem(at: compatURL)
            return nil
        }

        let sourceHash = SHA256.hash(data: sourceCRXData).map { String(format: "%02x", $0) }.joined()
        let provenance: [String: Any] = [
            "extensionId": extensionId,
            "adaptationVersion": adaptationVersion,
            "sourceSHA256": sourceHash,
            "derivedUnsigned": true,
            "appliedTransforms": transforms,
            "attribution": attributionNotice
        ]
        let provData = try JSONSerialization.data(withJSONObject: provenance, options: [.prettyPrinted, .sortedKeys])
        try provData.write(to: directory.appendingPathComponent(manifestFilename), options: .atomic)

        let summary = tr("Adaptación local v%@ (compatibilidad MV3 WebKit: WebSocket de worker sin deadlock, storage.onChanged, runtime.sendMessage worker↔popup, port pinning y Symbol.dispose).", String(adaptationVersion))
        return Result(appliedTransforms: transforms, summary: summary)
    }

    /// Ensures an already-installed MV3 extension directory is upgraded in place to the latest
    /// `adaptationVersion` without altering its `runtimeID`, `baseURL`, permissions, or WebExtension storage.
    @discardableResult
    static func ensureCurrentAdaptation(in directory: URL, extensionId: String) -> Bool {
        let provURL = directory.appendingPathComponent(manifestFilename)
        if let data = try? Data(contentsOf: provURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (json["adaptationVersion"] as? Int) == adaptationVersion {
            return false
        }
        let sourceData = (try? Data(contentsOf: directory.appendingPathComponent("manifest.json"))) ?? Data()
        return (try? adaptIfNeeded(directory: directory, sourceCRXData: sourceData, extensionId: extensionId)) != nil
    }

    private static func injectCompatScriptTag(in htmlURL: URL, scriptFilename: String) -> Bool {
        guard FileManager.default.fileExists(atPath: htmlURL.path),
              let html = try? String(contentsOf: htmlURL, encoding: .utf8) else { return false }
        if !html.contains(scriptFilename) {
            let scriptTag = "<script src=\"/\(scriptFilename)\"></script>"
            let patchedHTML: String
            if let headRange = html.range(of: #"<head(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) {
                var copy = html
                copy.insert(contentsOf: scriptTag, at: headRange.upperBound)
                patchedHTML = copy
            } else {
                patchedHTML = scriptTag + "\n" + html
            }
            try? Data(patchedHTML.utf8).write(to: htmlURL, options: .atomic)
        }
        return true
    }

    private static func stripExistingPrelude(from source: String) -> String {
        let legacyFooter = #"})(typeof globalThis !== "undefined" ? globalThis : self);"#
        let legacyOptionalPrefixes = [
            "/* declarativeNetRequest WebKit compatibility shim",
            "/* contextMenus/menus & alarms WebKit compatibility shim",
            "/* chrome.offscreen WebKit compatibility shim",
            "/* chrome.idle WebKit compatibility shim"
        ]
        var remainder = source
        if let start = remainder.range(of: startMarker),
           let end = remainder.range(of: endMarker, range: start.upperBound..<remainder.endIndex) {
            remainder = String(remainder[end.upperBound...])
            if remainder.hasPrefix("\n") { remainder.removeFirst() }
            while let matchedPrefix = legacyOptionalPrefixes.first(where: { remainder.hasPrefix($0) }),
                  let footerRange = remainder.range(
                      of: legacyFooter,
                      range: remainder.index(remainder.startIndex, offsetBy: matchedPrefix.count)..<remainder.endIndex
                  ) {
                remainder = String(remainder[footerRange.upperBound...])
                if remainder.hasPrefix("\n") { remainder.removeFirst() }
            }
            return remainder
        }
        // Upgrade cleanly from v1 prelude (no explicit end marker).
        let v1Header = "/* Vertical Extension Compatibility Prelude v1"
        if remainder.hasPrefix(v1Header), let footerRange = remainder.range(of: legacyFooter) {
            remainder = String(remainder[footerRange.upperBound...])
            if remainder.hasPrefix("\n") { remainder.removeFirst() }
            return remainder
        }
        return source
    }

    private static let dnrCompatJS = #"""
    /* declarativeNetRequest WebKit compatibility shim (MIT License, driceroland/Search cc88ef4a) */
    (function (root) {
      "use strict";
      if (!root || root.__verticalDNRCompatInstalled) return;
      var api = root.chrome || root.browser;
      var dnr = api && api.declarativeNetRequest;
      var runtime = api && api.runtime;
      if (!dnr || (typeof dnr.updateDynamicRules !== "function" && typeof dnr.updateSessionRules !== "function")) return;
      Object.defineProperty(root, "__verticalDNRCompatInstalled", { value: true, configurable: false });

      var put = function (obj, key, fn) {
        try { Object.defineProperty(obj, key, { value: fn, writable: true, configurable: true }); }
        catch (_) { try { obj[key] = fn; } catch (_) {} }
      };
      var unknownTypes = { webtransport: 1, webbundle: 1, object: 1 };
      var extBase = "";
      try { extBase = runtime && typeof runtime.getURL === "function" ? runtime.getURL("") : ""; } catch (_) {}

      var widenRegex = function (re, numbered) {
        var out = "", i = 0, inClass = false, last = null, lastGroup = false, hyphen = false, opens = [];
        while (i < re.length) {
          var ch = re[i];
          if (ch === "\\" && i + 1 < re.length) {
            var n = re[i + 1];
            var sub = n === "d" ? (inClass ? "0-9" : "[0-9]") : n === "w" ? (inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]") : "\\" + n;
            if (!inClass) { last = out.length; lastGroup = false; }
            out += sub; i += 2;
            if (inClass && sub !== "\\" + n && re[i] === "-" && re[i + 1] !== "]") { hyphen = true; i++; }
            continue;
          }
          if (inClass) {
            if (ch === "]") { if (hyphen) out += "-"; hyphen = false; inClass = false; }
            out += ch; i++; continue;
          }
          if (ch === "[") {
            last = out.length; lastGroup = false; inClass = true; out += ch; i++;
            if (re[i] === "^") { out += "^"; i++; }
            if (re[i] === "]") { out += "]"; i++; }
            continue;
          }
          if (ch === "(") { opens.push(out.length); out += ch; i++; last = null; continue; }
          if (ch === ")") { var st = opens.pop(); out += ch; i++; last = st === undefined ? null : st; lastGroup = true; continue; }
          if (ch === "{") {
            var m = /^\{(\d+)(,(\d*))?\}/.exec(re.slice(i));
            var least = m ? Number(m[1]) : 0;
            var most = !m ? 0 : m[2] === undefined ? least : m[3] === "" ? Infinity : Number(m[3]);
            if (m && last !== null && !(lastGroup && numbered) && least <= 16 && most >= least && (most === Infinity || most - least <= 16)) {
              var atom = out.slice(last);
              out = out.slice(0, last) + (most === Infinity
                ? (least ? atom.repeat(least - 1) + atom + "+" : atom + "*")
                : atom.repeat(least) + (atom + "?").repeat(most - least));
              i += m[0].length; last = null; continue;
            }
            out += ch; i++; last = null; continue;
          }
          if ("|^$*+?".indexOf(ch) !== -1) last = null; else { last = out.length; lastGroup = false; }
          out += ch; i++;
        }
        return out;
      };

      var misreadByWebKit = function (r) {
        var c = r && r.condition, type = r && r.action && r.action.type;
        if (c && (c.responseHeaders !== undefined || c.excludedResponseHeaders !== undefined)) return true;
        return !!(c && typeof c.regexFilter === "string" && c.requestDomains !== undefined && (type === "redirect" || type === "modifyHeaders"));
      };

      var pinToSite = function (r) {
        var c = r.condition, redirect = r.action && r.action.redirect;
        if (!Array.isArray(c.requestDomains) || c.excludedRequestDomains || (redirect && redirect.regexSubstitution)) return null;
        var re = c.regexFilter;
        if (re.indexOf("|") !== -1) return null;
        for (var s = 0; s < c.requestDomains.length; s++) {
          var site = c.requestDomains[s];
          if (typeof site !== "string" || !site) continue;
          var name = site.toLowerCase().replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\/";
          var host = re.indexOf("\\." + name) === 0 ? "[^\\/?#]*\\."
            : re.indexOf("\\/" + name) === 0 ? ""
            : re.indexOf(name) === 0 ? "([^\\/?#]*\\.)?" : null;
          if (host === null) continue;
          var nextCond = Object.assign({}, c);
          delete nextCond.requestDomains;
          nextCond.regexFilter = "^[^:\\/?#]+:\\/\\/" + host + (re.indexOf(name) === 0 ? re : re.slice(2));
          return Object.assign({}, r, { condition: nextCond });
        }
        return null;
      };

      var mendRule = function (rule) {
        if (!rule || typeof rule !== "object") return rule;
        var r = Object.assign({}, rule, {
          action: rule.action ? Object.assign({}, rule.action) : rule.action,
          condition: rule.condition ? Object.assign({}, rule.condition) : rule.condition
        });
        var redirect = r.action && r.action.redirect;
        if (redirect && typeof redirect.url === "string" && extBase && redirect.url.indexOf(extBase) === 0) {
          r.action.redirect = { extensionPath: "/" + redirect.url.slice(extBase.length) };
        }
        var c = r.condition;
        if (c && Array.isArray(c.resourceTypes)) {
          c.resourceTypes = c.resourceTypes.filter(function (t) { return !unknownTypes[t]; });
          if (!c.resourceTypes.length) return null;
        }
        if (c && Array.isArray(c.excludedResourceTypes)) {
          c.excludedResourceTypes = c.excludedResourceTypes.filter(function (t) { return !unknownTypes[t]; });
        }
        if (c) {
          ["excludedRequestDomains", "excludedInitiatorDomains", "excludedDomains"].forEach(function (k) {
            if (Array.isArray(c[k]) && !c[k].length) delete c[k];
          });
        }
        if (c && typeof c.regexFilter === "string") {
          c.regexFilter = widenRegex(c.regexFilter, !!(redirect && redirect.regexSubstitution));
        }
        if (misreadByWebKit(r)) {
          var pinned = pinToSite(r);
          if (pinned && !misreadByWebKit(pinned)) return pinned;
        }
        if (misreadByWebKit(r)) return null;
        return r;
      };

      if (typeof dnr.isRegexSupported === "function") {
        var origIsRegexSupported = dnr.isRegexSupported.bind(dnr);
        put(dnr, "isRegexSupported", function (options, callback) {
          if (options && typeof options.regex === "string") {
            options = Object.assign({}, options, { regex: widenRegex(options.regex, false) });
          }
          var p = Promise.resolve(origIsRegexSupported(options)).then(
            function (res) { return res || { isSupported: false, reason: "syntaxError" }; },
            function () { return { isSupported: false, reason: "syntaxError" }; }
          );
          if (typeof callback !== "function") return p;
          p.then(function (res) { callback(res); });
        });
      }

      ["updateDynamicRules", "updateSessionRules"].forEach(function (fnName) {
        if (typeof dnr[fnName] !== "function") return;
        var origUpdate = dnr[fnName].bind(dnr);
        put(dnr, fnName, function (options, callback) {
          var opts = options;
          if (opts && Array.isArray(opts.addRules)) {
            opts = Object.assign({}, opts, { addRules: opts.addRules.map(mendRule).filter(Boolean) });
          }
          var attempt = function (curOpts, left) {
            return Promise.resolve(origUpdate(curOpts)).catch(function (err) {
              var msg = String(err && err.message || "");
              if (/Unable to load declarativeNetRequest rules/.test(msg) && Array.isArray(curOpts.addRules) && left > 0) {
                var excluding = function (r) { var c = r && r.condition; return !!(c && (c.excludedRequestDomains || c.excludedInitiatorDomains || c.excludedDomains)); };
                var narrowing = function (r) { var c = r && r.condition; return !!(c && (c.requestDomains || c.initiatorDomains || c.domains)); };
                if (curOpts.addRules.some(excluding) && curOpts.addRules.some(narrowing)) {
                  return attempt(Object.assign({}, curOpts, { addRules: curOpts.addRules.filter(function (r) { return !excluding(r); }) }), left - 1);
                }
              }
              var at = /rule at index (\d+)/.exec(msg);
              if (!at || !Array.isArray(curOpts.addRules) || left <= 0) throw err;
              var idx = Number(at[1]);
              var badRule = curOpts.addRules[idx];
              var unknownHdr = /The header `([^`]+)` is not recognized/.exec(msg);
              if (unknownHdr && badRule && badRule.action && badRule.action.type === "modifyHeaders") {
                var hName = unknownHdr[1].toLowerCase();
                var keepHdrs = function (list) {
                  return Array.isArray(list) ? list.filter(function (h) { return !h || String(h.header).toLowerCase() !== hName; }) : list;
                };
                var nextAction = Object.assign({}, badRule.action, {
                  requestHeaders: keepHdrs(badRule.action.requestHeaders),
                  responseHeaders: keepHdrs(badRule.action.responseHeaders)
                });
                if (!nextAction.requestHeaders || !nextAction.requestHeaders.length) delete nextAction.requestHeaders;
                if (!nextAction.responseHeaders || !nextAction.responseHeaders.length) delete nextAction.responseHeaders;
                var mendedRule = (nextAction.requestHeaders || nextAction.responseHeaders)
                  ? Object.assign({}, badRule, { action: nextAction }) : null;
                return attempt(Object.assign({}, curOpts, {
                  addRules: curOpts.addRules.reduce(function (acc, r, i) {
                    if (i !== idx) acc.push(r);
                    else if (mendedRule) acc.push(mendedRule);
                    return acc;
                  }, [])
                }), left - 1);
              }
              return attempt(Object.assign({}, curOpts, { addRules: curOpts.addRules.filter(function (_, i) { return i !== idx; }) }), left - 1);
            });
          };
          var p = attempt(opts, 100);
          if (typeof callback !== "function") return p;
          p.then(function () { callback(); }, function () { callback(); });
        });
      });

      // Session rules startup cache (MIT License, driceroland/Search cc88ef4a):
      // Keeps session rules as hidden dynamic rules across launches (ids >= 1000000)
      // so WebKit doesn't recompile 900+ strict-blocking rules on every startup.
      if (runtime && typeof runtime.sendNativeMessage === "function" &&
          typeof dnr.updateSessionRules === "function" && typeof dnr.getSessionRules === "function" &&
          typeof dnr.updateDynamicRules === "function" && typeof dnr.getDynamicRules === "function") {
        var keptBase = 1000000, keptSpan = 9600000, keptStride = 32, keptGrace = 30;
        var plainUpdateSession = dnr.updateSessionRules.bind(dnr);
        var plainGetSession = dnr.getSessionRules.bind(dnr);
        var plainUpdateDynamic = dnr.updateDynamicRules.bind(dnr);
        var plainGetDynamic = dnr.getDynamicRules.bind(dnr);
        var isKept = function (id) { return Number.isInteger(id) && id >= keptBase && id < keptBase + keptSpan; };
        var sessionIdOf = function (id) { return Math.floor((id - keptBase) / keptStride); };
        var keepable = function (r) { return !!r && Number.isInteger(r.id) && r.id >= 1 && r.id < keptSpan / keptStride; };
        var nativeSession = function (op, extra) {
          return new Promise(function (resolve) {
            try {
              runtime.sendNativeMessage("com.vertical.webkit.dnr.session", Object.assign({ op: op }, extra || {}), function (res) {
                resolve(res || {});
              });
            } catch (_) { resolve({}); }
          });
        };
        var keptNow = function () {
          return Promise.resolve(plainGetDynamic()).then(function (all) {
            var map = new Map();
            (all || []).forEach(function (r) { if (isKept(r.id)) map.set(r.id, r); });
            return map;
          });
        };
        var dnrQueue = Promise.resolve();
        var inTurn = function (fn) { var p = dnrQueue.then(fn); dnrQueue = p.catch(function () {}); return p; };
        var hasWorker = (typeof ServiceWorkerGlobalScope !== "undefined" && self instanceof ServiceWorkerGlobalScope);
        if (hasWorker) {
          put(dnr, "getDynamicRules", function (filter, callback) {
            if (typeof filter === "function") { callback = filter; filter = undefined; }
            var p = Promise.resolve(plainGetDynamic(filter)).then(function (all) {
              return (all || []).filter(function (r) { return !isKept(r.id); });
            });
            if (typeof callback !== "function") return p;
            p.then(function (r) { callback(r); }, function () { callback([]); });
          });
          put(dnr, "getSessionRules", function (filter, callback) {
            if (typeof filter === "function") { callback = filter; filter = undefined; }
            var p = inTurn(function () {
              return Promise.all([Promise.resolve(plainGetSession(filter)), nativeSession("state"), keptNow()]).then(function (res) {
                var plain = res[0] || [], st = res[1] || {}, have = res[2];
                if (!st.given) return plain;
                var keptList = [];
                have.forEach(function (r) {
                  if ((r.id - keptBase) % keptStride === 0) keptList.push(Object.assign({}, r, { id: sessionIdOf(r.id) }));
                });
                return keptList.concat(plain);
              });
            });
            if (typeof callback !== "function") return p;
            p.then(function (r) { callback(r); }, function () { callback([]); });
          });
          put(dnr, "updateSessionRules", function (options, callback) {
            var opts = options || {};
            var p = inTurn(function () {
              var adds = Array.isArray(opts.addRules) ? opts.addRules : [];
              var removes = Array.isArray(opts.removeRuleIds) ? opts.removeRuleIds : [];
              return Promise.all([nativeSession("state"), keptNow()]).then(function (res) {
                var st = res[0] || {}, have = res[1];
                if (st.spilled) return plainUpdateSession(opts);
                if (!st.given && !adds.length) return plainUpdateSession({ removeRuleIds: removes });
                var keeping = adds.filter(keepable), plainAdds = adds.filter(function (r) { return !keepable(r); });
                var want = new Map(st.given ? have : []);
                var gone = new Set(removes.concat(adds.map(function (r) { return r && r.id; })));
                want.forEach(function (_, id) { if (gone.has(sessionIdOf(id))) want.delete(id); });
                keeping.forEach(function (r) {
                  var mended = mendRule(r);
                  if (mended) want.set(keptBase + mended.id * keptStride, Object.assign({}, mended, { id: keptBase + mended.id * keptStride }));
                });
                var toRemove = [], toAdd = [];
                have.forEach(function (r, id) { if (!want.has(id) || JSON.stringify(r) !== JSON.stringify(want.get(id))) toRemove.push(id); });
                want.forEach(function (r, id) { if (!have.has(id) || JSON.stringify(r) !== JSON.stringify(have.get(id))) toAdd.push(r); });
                var syncDyn = (toRemove.length || toAdd.length)
                  ? plainUpdateDynamic({ removeRuleIds: toRemove, addRules: toAdd })
                  : Promise.resolve();
                return syncDyn.then(function () {
                  return nativeSession("given", { kept: want.size > 0 }).then(function () {
                    if (plainAdds.length) return plainUpdateSession({ addRules: plainAdds });
                  });
                }).catch(function () {
                  return plainUpdateSession(opts);
                });
              });
            });
            if (typeof callback !== "function") return p;
            p.then(function () { callback(); }, function () { callback(); });
          });
          nativeSession("state").then(function (s) {
            if (s && s.given) return;
            setTimeout(function () {
              inTurn(function () {
                return nativeSession("state").then(function (cur) {
                  if (cur && cur.given) return;
                  return keptNow().then(function (have) {
                    if (!have.size) return;
                    return plainUpdateDynamic({ removeRuleIds: Array.from(have.keys()) });
                  });
                });
              }).catch(function () {});
            }, Math.max(0, keptGrace - ((s && s.age) || 0)) * 1000);
          });
        }
      }
    })(typeof globalThis !== "undefined" ? globalThis : self);
    """#

    private static let menusAndAlarmsCompatJS = #"""
    /* contextMenus/menus & alarms WebKit compatibility shim (MIT License, driceroland/Search cc88ef4a) */
    (function (root) {
      "use strict";
      if (!root || root.__verticalMenusAlarmsCompatInstalled) return;
      var api = root.chrome || root.browser;
      if (!api) return;
      Object.defineProperty(root, "__verticalMenusAlarmsCompatInstalled", { value: true, configurable: false });

      var put = function (obj, key, fn) {
        try { Object.defineProperty(obj, key, { value: fn, writable: true, configurable: true }); }
        catch (_) { try { obj[key] = fn; } catch (_) {} }
      };

      ["contextMenus", "menus"].forEach(function (name) {
        var menus = api[name];
        if (!menus || typeof menus.create !== "function") return;
        var mend = function (props) {
          if (!props || !Array.isArray(props.contexts)) return props;
          var seen = {};
          var contexts = [];
          props.contexts.forEach(function (c) {
            var mapped = (c === "browser_action" || c === "page_action") ? "action" : c;
            if (mapped && mapped !== "launcher" && !seen[mapped]) {
              seen[mapped] = 1;
              contexts.push(mapped);
            }
          });
          return Object.assign({}, props, { contexts: contexts.length ? contexts : ["page"] });
        };
        var readable = function (made, props, callback) {
          for (;;) {
            try { return made(props, callback); } catch (e) {
              var text = String(e && e.message || e);
              var bad = /'([^']*)' is not a valid pattern/.exec(text);
              var key = /'(targetUrlPatterns|documentUrlPatterns)'/.exec(text);
              var list = bad && key && props && props[key[1]];
              if (!Array.isArray(list) || list.indexOf(bad[1]) === -1) throw e;
              var left = list.filter(function (u) { return u !== bad[1]; });
              if (!left.length) {
                if (typeof callback === "function") setTimeout(callback, 0);
                return props.id;
              }
              var patch = {};
              patch[key[1]] = left;
              props = Object.assign({}, props, patch);
            }
          }
        };
        var origCreate = menus.create.bind(menus);
        var origUpdate = typeof menus.update === "function" ? menus.update.bind(menus) : null;
        put(menus, "create", function (props, callback) { return readable(origCreate, mend(props), callback); });
        if (origUpdate) {
          put(menus, "update", function (id, props, callback) {
            return readable(function (p, cb) { return origUpdate(id, p, cb); }, mend(props), callback);
          });
        }
      });

      if (api.alarms && typeof api.alarms.create === "function") {
        var alarms = api.alarms;
        var origAlarmCreate = alarms.create.bind(alarms);
        put(alarms, "create", function () {
          var args = Array.prototype.slice.call(arguments);
          var callback = args.length && typeof args[args.length - 1] === "function" ? args.pop() : null;
          if (!callback) return origAlarmCreate.apply(null, args);
          var made;
          try { made = Promise.resolve(origAlarmCreate.apply(null, args)); }
          catch (e) { made = Promise.reject(e); }
          made.then(function () { callback(); }, function () { callback(); });
        });
      }
    })(typeof globalThis !== "undefined" ? globalThis : self);
    """#

    private static let offscreenCompatJS = #"""
    /* chrome.offscreen WebKit compatibility shim (MIT License, driceroland/Search cc88ef4a) */
    (function (root) {
      "use strict";
      if (!root || root.__verticalOffscreenCompatInstalled) return;
      var api = root.chrome || root.browser;
      var runtime = api && api.runtime;
      if (!api || !runtime || typeof runtime.sendNativeMessage !== "function") return;
      Object.defineProperty(root, "__verticalOffscreenCompatInstalled", { value: true, configurable: false });

      var sendOp = function (payload) {
        return new Promise(function (resolve, reject) {
          try {
            runtime.sendNativeMessage("com.vertical.webkit.offscreen", payload, function (res) {
              var err = runtime.lastError;
              if (err) reject(new Error(err.message || String(err)));
              else resolve(res || {});
            });
          } catch (e) { reject(e); }
        });
      };

      if (!api.offscreen) api.offscreen = {};
      api.offscreen.Reason = api.offscreen.Reason || {
        TESTING: "TESTING", AUDIO_PLAYBACK: "AUDIO_PLAYBACK", IFRAME_SCRIPTING: "IFRAME_SCRIPTING",
        DOM_SCRAPING: "DOM_SCRAPING", BLOBS: "BLOBS", DOM_PARSER: "DOM_PARSER",
        USER_MEDIA: "USER_MEDIA", DISPLAY_MEDIA: "DISPLAY_MEDIA", WEB_RTC: "WEB_RTC",
        CLIPBOARD: "CLIPBOARD", LOCAL_STORAGE: "LOCAL_STORAGE", WORKERS: "WORKERS",
        BATTERY_STATUS: "BATTERY_STATUS", MATCH_MEDIA: "MATCH_MEDIA", GEOLOCATION: "GEOLOCATION"
      };
      api.offscreen.createDocument = function (params, callback) {
        var p = sendOp({ op: "create", url: params && params.url, reasons: (params && params.reasons) || [] }).then(function () {});
        if (typeof callback !== "function") return p;
        p.then(function () { callback(); }, function () { callback(); });
      };
      api.offscreen.closeDocument = function (callback) {
        var p = sendOp({ op: "close" }).then(function () {});
        if (typeof callback !== "function") return p;
        p.then(function () { callback(); }, function () { callback(); });
      };
      api.offscreen.hasDocument = function (callback) {
        var p = sendOp({ op: "has" }).then(function (r) { return !!(r && r.has); });
        if (typeof callback !== "function") return p;
        p.then(function (v) { callback(v); }, function () { callback(false); });
      };
      if (typeof runtime.getContexts !== "function") {
        runtime.getContexts = function (filter, callback) {
          if (typeof filter === "function") { callback = filter; filter = {}; }
          var p = sendOp({ op: "contexts", filter: filter || {} }).then(function (r) { return (r && r.contexts) || []; });
          if (typeof callback !== "function") return p;
          p.then(function (v) { callback(v); }, function () { callback([]); });
        };
      }
    })(typeof globalThis !== "undefined" ? globalThis : self);
    """#

    private static let idleCompatJS = #"""
    /* chrome.idle WebKit compatibility shim (MIT License, driceroland/Search cc88ef4a) */
    (function (root) {
      "use strict";
      if (!root || root.__verticalIdleCompatInstalled) return;
      var api = root.chrome || root.browser;
      var runtime = api && api.runtime;
      if (!api || !runtime || typeof runtime.sendNativeMessage !== "function") return;
      Object.defineProperty(root, "__verticalIdleCompatInstalled", { value: true, configurable: false });

      var threshold = 60;
      var listeners = [];
      var port = null;
      var ensurePort = function () {
        if (port || typeof runtime.connectNative !== "function") return;
        try {
          port = runtime.connectNative("com.vertical.webkit.idle");
          port.onMessage.addListener(function (msg) {
            if (msg && typeof msg.state === "string") {
              listeners.slice().forEach(function (fn) { try { fn(msg.state); } catch (_) {} });
            }
          });
          port.onDisconnect.addListener(function () { port = null; });
          port.postMessage({ hello: true, threshold: threshold });
        } catch (_) { port = null; }
      };

      if (!api.idle) api.idle = {};
      api.idle.setDetectionInterval = function (intervalInSeconds) {
        threshold = Math.max(15, Number(intervalInSeconds) || 60);
        if (port) { try { port.postMessage({ threshold: threshold }); } catch (_) {} }
      };
      api.idle.queryState = function (detectionIntervalInSeconds, callback) {
        var secs = Math.max(15, Number(detectionIntervalInSeconds) || threshold);
        var p = new Promise(function (resolve) {
          try {
            runtime.sendNativeMessage("com.vertical.webkit.idle", { op: "query", threshold: secs }, function (res) {
              resolve((res && res.state) || "active");
            });
          } catch (_) { resolve("active"); }
        });
        if (typeof callback !== "function") return p;
        p.then(function (s) { callback(s); });
      };
      api.idle.onStateChanged = {
        addListener: function (fn) { if (typeof fn === "function" && listeners.indexOf(fn) === -1) { listeners.push(fn); ensurePort(); } },
        removeListener: function (fn) { var i = listeners.indexOf(fn); if (i !== -1) listeners.splice(i, 1); },
        hasListener: function (fn) { return listeners.indexOf(fn) !== -1; },
        hasListeners: function () { return listeners.length > 0; }
      };
    })(typeof globalThis !== "undefined" ? globalThis : self);
    """#

    private static func safeChildURL(in root: URL, relativePath: String) -> URL? {
        let cleaned = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty, !cleaned.contains("..") else { return nil }
        let rootPath = root.standardizedFileURL.path
        let candidate = root.appendingPathComponent(cleaned).standardizedFileURL
        guard candidate.path.hasPrefix(rootPath + "/") else { return nil }
        return candidate
    }
}
