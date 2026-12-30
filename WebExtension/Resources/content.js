// Content Script: ページを読み込み直さない画面遷移（SPA）への対応（仕様書 7.3）。
// 通常の URL 遷移は Content Blocker が遮断する。ここではベストエフォートで
// 「禁止リンクのクリック阻止」と「禁止 URL に入ってしまった後の検知・復帰」を行う。
(function () {
  "use strict";

  const Matcher = globalThis.ShortBlockMatcher;
  const Logic = globalThis.ShortBlockLogic;
  const I18n = globalThis.ShortBlockI18n;
  const api = globalThis.browser ?? globalThis.chrome;
  if (!Matcher || !Logic || !I18n || !api || window.top !== window) return;
  const t = I18n.t;

  const STORAGE_KEY = "shortblock";
  const RECOVERY_KEY = "shortblock:recovery";
  const NOTICE_KEY = "shortblock:notice";
  const MUTATION_DEBOUNCE_MS = 250;
  const POLL_INTERVAL_MS = 1000;
  const SYNC_INTERVAL_MS = 30000;
  const RECOVERY = { windowMs: 10000, limit: 3 };
  const UI_CLASS = "shortblock-hide-ui";

  const adapter = (globalThis.ShortBlockAdapters ?? []).find((a) => a.matchesHost(location.hostname)) ?? null;

  let configuration = null;
  // このページのホストに関係するルールだけを保持する。
  let rules = [];
  let lastHref = null;
  // 直前に表示していたブロック対象外の URL。閲覧した URL を保存しないよう、メモリにだけ持つ。
  let lastAllowed = null;
  // 復帰のための移動を始めた URL。移動が完了するまで、同じ URL で復帰をやり直さない。
  let recoveringFrom = null;
  let monitoring = false;
  let observer = null;
  let mutationTimer = null;
  let pollTimer = null;
  let overlay = null;
  let adapterStyle = null;
  let toastTimer = null;
  let lastSyncRequest = 0;

  // ---- タブ内の状態（復帰のための再読み込みをまたいで引き継ぐ。URL は入れない） ----

  function sessionGet(key) {
    try {
      return sessionStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  function sessionSet(key, value) {
    try {
      if (value === null) sessionStorage.removeItem(key);
      else sessionStorage.setItem(key, value);
    } catch (_) {
      // ストレージが使えないページでは引き継ぎを諦める。
    }
  }

  function isBlocked(url) {
    return rules.length > 0 && Matcher.isBlocked(url, rules);
  }

  // ---- 禁止 URL の検知と復帰 ----

  function check() {
    if (!configuration) return;
    const href = location.href;
    lastHref = href;

    if (!isBlocked(href)) {
      lastAllowed = href;
      recoveringFrom = null;
      hideOverlay();
      return;
    }

    stopMedia();
    showOverlay();
    recover(href);
  }

  function stopMedia() {
    for (const media of document.querySelectorAll("video, audio")) {
      silence(media);
    }
  }

  function silence(media) {
    try {
      media.pause();
      media.muted = true;
    } catch (_) {
      // 停止できないメディアは無視する。
    }
  }

  // オーバーレイの表示中にサイトが再生を始めたら、その場で止める。
  function onPlay(event) {
    if (overlay && event.target instanceof HTMLMediaElement) silence(event.target);
  }

  function recover(currentHref) {
    // 同じ URL については、1 つのページにつき 1 回だけ復帰を試みる。
    // 画面遷移のイベントが続けて届いても、回数の上限を使い切らないようにする。
    if (recoveringFrom === currentHref) return;
    recoveringFrom = currentHref;

    let stored = null;
    try {
      stored = JSON.parse(sessionGet(RECOVERY_KEY) ?? "null");
    } catch (_) {
      stored = null;
    }
    const { record, allowed, attempt } = Logic.nextRecovery(stored, Date.now(), RECOVERY);
    sessionSet(RECOVERY_KEY, JSON.stringify(record));
    // ループしている場合は移動をやめ、オーバーレイを表示したままにする。
    if (!allowed) return;

    const destination = Logic.pickDestination({
      lastAllowed,
      fallbacks: [adapter?.safeURL?.(), location.origin + "/"],
      currentHref,
      origin: location.origin,
      isBlocked,
      attempt,
    });
    if (!destination) return;
    // 移動先のページで「ブロックして戻した」ことを知らせる。
    sessionSet(NOTICE_KEY, "1");
    location.replace(destination);
  }

  function showPendingNotice() {
    if (sessionGet(NOTICE_KEY) !== "1") return;
    sessionSet(NOTICE_KEY, null);
    if (!isBlocked(location.href)) {
      showToast(t("toast_returned"));
    }
  }

  // ---- 遮断オーバーレイ ----

  function showOverlay() {
    if (overlay?.isConnected) return;
    overlay?.remove();
    const root = document.documentElement;
    if (!root) return;

    const host = document.createElement("div");
    host.setAttribute("data-shortblock", "overlay");
    host.style.cssText =
      "all: initial; position: fixed; inset: 0; z-index: 2147483647; display: block;";
    const shadow = host.attachShadow({ mode: "closed" });

    const style = document.createElement("style");
    style.textContent = `
      .panel {
        position: fixed; inset: 0; display: flex; flex-direction: column;
        align-items: center; justify-content: center; gap: 16px; padding: 24px;
        background: #f5f5f7; color: #1d1d1f; text-align: center;
        font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif; line-height: 1.5;
        outline: none;
      }
      h1 { margin: 0; font-size: 1.3em; font-weight: 600; }
      p { margin: 0; max-width: 28em; color: #515154; }
      .actions { display: flex; flex-wrap: wrap; gap: 12px; justify-content: center; }
      button {
        font: inherit; min-height: 44px; padding: 10px 18px; border-radius: 10px; border: none;
        background: #0071e3; color: #fff;
      }
      button.secondary { background: #e3e3e8; color: #1d1d1f; }
      @media (prefers-color-scheme: dark) {
        .panel { background: #1c1c1e; color: #f5f5f7; }
        p { color: #aeaeb2; }
        button.secondary { background: #3a3a3c; color: #f5f5f7; }
      }
    `;

    const panel = document.createElement("div");
    panel.className = "panel";
    panel.setAttribute("role", "alertdialog");
    panel.setAttribute("aria-modal", "true");
    panel.setAttribute("aria-label", t("overlay_label"));
    panel.lang = I18n.language();
    panel.tabIndex = -1;

    const title = document.createElement("h1");
    title.textContent = t("overlay_title");
    const body = document.createElement("p");
    body.textContent = t("overlay_body");

    const actions = document.createElement("div");
    actions.className = "actions";

    // このタブに戻れる履歴がなければ「戻る」は何も起こさないので、出さない。
    if (history.length > 1) {
      const back = document.createElement("button");
      back.className = "secondary";
      back.textContent = t("overlay_back");
      back.addEventListener("click", () => history.back());
      actions.append(back);
    }

    const home = location.origin + "/";
    if (!isBlocked(home)) {
      const top = document.createElement("button");
      top.textContent = t("overlay_home");
      top.addEventListener("click", () => location.replace(home));
      actions.append(top);
    }

    panel.append(title, body);
    if (actions.childElementCount > 0) {
      panel.append(actions);
    } else {
      const hint = document.createElement("p");
      hint.textContent = t("overlay_close_tab");
      panel.append(hint);
    }
    shadow.append(style, panel);
    root.append(host);
    overlay = host;
    document.addEventListener("play", onPlay, true);
    document.addEventListener("playing", onPlay, true);
    panel.focus({ preventScroll: true });
  }

  function hideOverlay() {
    if (!overlay) return;
    overlay.remove();
    overlay = null;
    document.removeEventListener("play", onPlay, true);
    document.removeEventListener("playing", onPlay, true);
  }

  // ---- 禁止リンクのクリック阻止 ----

  function linkFromEvent(event) {
    const path = typeof event.composedPath === "function" ? event.composedPath() : [];
    for (const node of path) {
      if (node?.nodeType === Node.ELEMENT_NODE && node.matches?.("a[href], area[href]")) return node;
    }
    return event.target?.closest?.("a[href], area[href]") ?? null;
  }

  function onClick(event) {
    if (rules.length === 0) return;
    const link = linkFromEvent(event);
    if (!link) return;
    let destination;
    try {
      destination = new URL(link.getAttribute("href"), document.baseURI).href;
    } catch (_) {
      return;
    }
    if (!isBlocked(destination)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    showToast(t("toast_link_blocked"));
  }

  function showToast(text) {
    const root = document.documentElement;
    if (!root) return;
    document.querySelector("[data-shortblock='toast']")?.remove();
    clearTimeout(toastTimer);
    const toast = document.createElement("div");
    toast.setAttribute("data-shortblock", "toast");
    toast.setAttribute("role", "status");
    toast.lang = I18n.language();
    toast.textContent = text;
    toast.style.cssText =
      "all: initial; position: fixed; left: 50%; bottom: 88px; transform: translateX(-50%);" +
      "z-index: 2147483647; padding: 12px 18px; border-radius: 18px; max-width: 90vw; text-align: center;" +
      "background: rgba(28, 28, 30, 0.94); color: #fff;" +
      "font: -apple-system-footnote; font-family: -apple-system, system-ui, sans-serif; line-height: 1.4;";
    root.append(toast);
    toastTimer = setTimeout(() => toast.remove(), 4000);
  }

  // ---- URL 変化の監視（対象ルールか UI 非表示があるページでのみ動かす） ----

  function tick() {
    if (location.href !== lastHref) {
      check();
    } else if (isBlocked(location.href)) {
      // 禁止 URL に留まっている間は、後から追加されたメディアを止め、
      // ページ側にオーバーレイを取り除かれていれば付け直す。
      stopMedia();
      if (!overlay?.isConnected) showOverlay();
    }
    ensureAdapterUI();
  }

  function onMutation() {
    if (mutationTimer) return;
    mutationTimer = setTimeout(() => {
      mutationTimer = null;
      tick();
    }, MUTATION_DEBOUNCE_MS);
  }

  // DOM 変化を伴わない遷移に備えた低頻度の URL 比較。画面が見えている間だけ動かす。
  function updatePolling() {
    const shouldPoll = monitoring && document.visibilityState === "visible";
    if (shouldPoll && !pollTimer) {
      pollTimer = setInterval(tick, POLL_INTERVAL_MS);
    } else if (!shouldPoll && pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
  }

  function startMonitoring() {
    if (monitoring) return;
    monitoring = true;
    observer = new MutationObserver(onMutation);
    const attach = () => {
      if (monitoring && document.documentElement) {
        observer.observe(document.documentElement, {
          childList: true,
          subtree: true,
          attributes: true,
          attributeFilter: ["class"],
        });
      }
    };
    if (document.documentElement) attach();
    else document.addEventListener("DOMContentLoaded", attach, { once: true });
    updatePolling();
  }

  function stopMonitoring() {
    if (!monitoring) return;
    monitoring = false;
    observer?.disconnect();
    observer = null;
    clearTimeout(mutationTimer);
    mutationTimer = null;
    updatePolling();
  }

  // ---- サイト別の UI 非表示（Adapter） ----

  function adapterEnabled() {
    return Boolean(adapter?.css) && configuration?.enabledAdapters.includes(adapter.id) === true;
  }

  // サイト側が html 要素のクラスを書き換えたり、スタイル要素を消したりしても付け直す。
  // スタイル要素は id ではなく参照で持つ（同じ id の要素をページに置かれても影響されない）。
  function ensureAdapterUI() {
    const root = document.documentElement;
    if (!root) return;

    if (!adapterEnabled()) {
      root.classList.remove(UI_CLASS);
      adapterStyle?.remove();
      adapterStyle = null;
      return;
    }
    if (!root.classList.contains(UI_CLASS)) root.classList.add(UI_CLASS);
    if (!adapterStyle?.isConnected) {
      adapterStyle = document.createElement("style");
      adapterStyle.textContent = adapter.css;
      root.append(adapterStyle);
    }
  }

  // ---- 設定の受け取り ----

  function applyConfiguration(value) {
    const sanitized = Matcher.sanitizeConfiguration(value);
    if (!sanitized) return;
    configuration = sanitized;
    rules = sanitized.rules.filter((rule) => Matcher.hostMatches(rule, location.hostname));

    if (rules.length > 0 || adapterEnabled()) startMonitoring();
    else stopMonitoring();
    ensureAdapterUI();
    check();
    showPendingNotice();
  }

  // Background Script 経由でアプリの最新のルールを取りに行く。
  // ページのホスト名を添えることで、アプリが「このサイトで機能拡張が動いている」と確認できる。
  function requestSync() {
    const now = Date.now();
    if (now - lastSyncRequest < SYNC_INTERVAL_MS) return;
    lastSyncRequest = now;
    try {
      api.runtime.sendMessage({ type: "sync", host: location.hostname }).catch(() => {});
    } catch (_) {
      // 拡張機能が更新・無効化された直後は通信できない。キャッシュ済みの設定で動作を続ける。
    }
  }

  // ページのスクリプトが発行した偽のイベントでは動かない。
  const trusted = (handler) => (event) => {
    if (event.isTrusted) handler(event);
  };

  api.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes[STORAGE_KEY]) {
      applyConfiguration(changes[STORAGE_KEY].newValue?.configuration);
    }
  });

  // ポップアップからの問い合わせ。このページで Content Script が動いていることを伝える。
  api.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (sender?.id !== api.runtime.id || message?.type !== "ping") return undefined;
    sendResponse({ ok: true, hasConfiguration: configuration !== null });
    return undefined;
  });

  window.addEventListener("click", trusted(onClick), true);
  window.addEventListener("auxclick", trusted(onClick), true);
  window.addEventListener("popstate", trusted(check));
  window.addEventListener("hashchange", trusted(check));
  window.addEventListener(
    "pageshow",
    trusted((event) => {
      // 戻る・進むで復元されたページも再検査する。復元の場合だけ設定も取り直す。
      check();
      if (event.persisted) requestSync();
    })
  );
  document.addEventListener(
    "visibilitychange",
    trusted(() => {
      updatePolling();
      if (document.visibilityState === "visible") {
        check();
        requestSync();
      }
    })
  );
  document.addEventListener("DOMContentLoaded", ensureAdapterUI, { once: true });
  // サイト独自の画面遷移イベント。ページ側から発行されるものなので、URL の再評価だけに使う。
  for (const name of adapter?.navigationEvents ?? []) {
    document.addEventListener(name, check, true);
  }

  // まずキャッシュ済みの設定ですぐに判定し、並行して最新の設定を取りに行く。
  api.storage.local
    .get(STORAGE_KEY)
    .then((stored) => applyConfiguration(stored[STORAGE_KEY]?.configuration))
    .catch(() => {});
  requestSync();
})();
