// Content Script: ページを読み込み直さない画面遷移（SPA）への対応（仕様書 7.3）。
// 通常の URL 遷移は Content Blocker が遮断する。ここではベストエフォートで
// 「禁止リンクのクリック阻止」と「禁止 URL に入ってしまった後の検知・復帰」を行う。
(function () {
  "use strict";

  const Matcher = globalThis.ShortBlockMatcher;
  const api = globalThis.browser ?? globalThis.chrome;
  if (!Matcher || !api || window.top !== window) return;

  const STORAGE_KEY = "shortblock";
  const LAST_ALLOWED_KEY = "shortblock:lastAllowed";
  const RECOVERY_KEY = "shortblock:recovery";
  const MUTATION_DEBOUNCE_MS = 250;
  const POLL_INTERVAL_MS = 1000;
  const LOOP_WINDOW_MS = 10000;
  const LOOP_LIMIT = 3;
  const UI_CLASS = "shortblock-hide-ui";
  const STYLE_ID = "shortblock-adapter-style";

  const adapter = (globalThis.ShortBlockAdapters ?? []).find((a) => a.matchesHost(location.hostname)) ?? null;

  let configuration = null;
  // このページのホストに関係するルールだけを保持する。
  let rules = [];
  let lastHref = null;
  let monitoring = false;
  let observer = null;
  let mutationTimer = null;
  let pollTimer = null;
  let overlay = null;
  let toastTimer = null;

  // ---- セッション内の状態（タブを再読み込みしても引き継ぐ） ----

  function sessionGet(key) {
    try {
      return sessionStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  function sessionSet(key, value) {
    try {
      sessionStorage.setItem(key, value);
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
      sessionSet(LAST_ALLOWED_KEY, href);
      hideOverlay();
      return;
    }

    stopMedia();
    showOverlay();
    recover(href);
  }

  function stopMedia() {
    for (const media of document.querySelectorAll("video, audio")) {
      try {
        media.pause();
      } catch (_) {
        // 停止できないメディアは無視する。
      }
    }
  }

  // 復帰を短時間に繰り返している場合は、リダイレクトループとみなして移動をやめる。
  function recoveryAllowed() {
    const now = Date.now();
    let record = null;
    try {
      record = JSON.parse(sessionGet(RECOVERY_KEY) ?? "null");
    } catch (_) {
      record = null;
    }
    if (!record || typeof record.since !== "number" || now - record.since > LOOP_WINDOW_MS) {
      record = { since: now, count: 0 };
    }
    record.count += 1;
    sessionSet(RECOVERY_KEY, JSON.stringify(record));
    return record.count <= LOOP_LIMIT;
  }

  function safeDestination(currentHref) {
    const candidates = [sessionGet(LAST_ALLOWED_KEY), adapter?.safeURL?.(), location.origin + "/"];
    for (const candidate of candidates) {
      if (!candidate || candidate === currentHref) continue;
      let url;
      try {
        url = new URL(candidate);
      } catch (_) {
        continue;
      }
      // 復帰先は同じオリジンに限り、禁止 URL でないことを再評価する。
      if (url.origin === location.origin && !isBlocked(url.href)) return url.href;
    }
    return null;
  }

  function recover(currentHref) {
    const destination = safeDestination(currentHref);
    // 安全な復帰先がない、またはループしている場合は、オーバーレイを表示したままにする。
    if (!destination || !recoveryAllowed()) return;
    location.replace(destination);
  }

  // ---- 遮断オーバーレイ ----

  function showOverlay() {
    if (overlay?.isConnected) return;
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
        font: 17px/1.5 -apple-system, system-ui, sans-serif;
      }
      h1 { margin: 0; font-size: 22px; font-weight: 600; }
      p { margin: 0; max-width: 28em; color: #515154; }
      .actions { display: flex; flex-wrap: wrap; gap: 12px; justify-content: center; }
      button {
        font: inherit; padding: 10px 18px; border-radius: 10px; border: none;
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
    panel.setAttribute("aria-label", "ShortBlock によりブロックされています");

    const title = document.createElement("h1");
    title.textContent = "このページはブロックされています";
    const body = document.createElement("p");
    body.textContent = "ShortBlock のルールに一致する URL です。";

    const actions = document.createElement("div");
    actions.className = "actions";
    const back = document.createElement("button");
    back.className = "secondary";
    back.textContent = "前のページに戻る";
    back.addEventListener("click", () => history.back());
    actions.append(back);

    const home = location.origin + "/";
    if (!isBlocked(home)) {
      const top = document.createElement("button");
      top.textContent = "トップページへ";
      top.addEventListener("click", () => location.replace(home));
      actions.append(top);
    }

    panel.append(title, body, actions);
    shadow.append(style, panel);
    (document.documentElement ?? document).append(host);
    overlay = host;
  }

  function hideOverlay() {
    overlay?.remove();
    overlay = null;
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
    showToast("ShortBlock: このリンクはブロックされています");
  }

  function showToast(text) {
    document.querySelector("[data-shortblock='toast']")?.remove();
    clearTimeout(toastTimer);
    const toast = document.createElement("div");
    toast.setAttribute("data-shortblock", "toast");
    toast.setAttribute("role", "status");
    toast.textContent = text;
    toast.style.cssText =
      "all: initial; position: fixed; left: 50%; bottom: 88px; transform: translateX(-50%);" +
      "z-index: 2147483647; padding: 10px 16px; border-radius: 999px; max-width: 90vw;" +
      "background: rgba(28, 28, 30, 0.92); color: #fff; font: 14px/1.4 -apple-system, system-ui, sans-serif;";
    document.documentElement.append(toast);
    toastTimer = setTimeout(() => toast.remove(), 2200);
  }

  // ---- URL 変化の監視（対象ルールがあるページでのみ動かす） ----

  function checkIfURLChanged() {
    if (location.href !== lastHref) check();
    // 禁止 URL に留まっている間は、後から追加されたメディアも止める。
    else if (overlay) stopMedia();
  }

  function onMutation() {
    if (mutationTimer) return;
    mutationTimer = setTimeout(() => {
      mutationTimer = null;
      checkIfURLChanged();
    }, MUTATION_DEBOUNCE_MS);
  }

  // DOM 変化を伴わない遷移に備えた低頻度の URL 比較。画面が見えている間だけ動かす。
  function updatePolling() {
    const shouldPoll = monitoring && document.visibilityState === "visible";
    if (shouldPoll && !pollTimer) {
      pollTimer = setInterval(checkIfURLChanged, POLL_INTERVAL_MS);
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
        observer.observe(document.documentElement, { childList: true, subtree: true });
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

  function updateAdapterUI() {
    if (!adapter?.css) return;
    const enabled = configuration?.enabledAdapters.includes(adapter.id) === true;
    const root = document.documentElement;
    const existing = document.getElementById(STYLE_ID);

    if (!enabled) {
      // 無効化されたら、付けたクラスとスタイルをすべて取り除く。
      root?.classList.remove(UI_CLASS);
      existing?.remove();
      return;
    }
    if (!root) return;
    root.classList.add(UI_CLASS);
    if (!existing) {
      const style = document.createElement("style");
      style.id = STYLE_ID;
      style.textContent = adapter.css;
      root.append(style);
    }
  }

  // ---- 設定の受け取り ----

  function applyConfiguration(value) {
    const sanitized = Matcher.sanitizeConfiguration(value);
    if (!sanitized) return;
    configuration = sanitized;
    rules = sanitized.rules.filter((rule) => Matcher.hostMatches(rule, location.hostname));

    if (rules.length > 0) startMonitoring();
    else stopMonitoring();
    updateAdapterUI();
    check();
  }

  function requestSync() {
    try {
      api.runtime.sendMessage({ type: "sync" }).catch(() => {});
    } catch (_) {
      // 拡張機能が更新・無効化された直後は通信できない。キャッシュ済みの設定で動作を続ける。
    }
  }

  api.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes[STORAGE_KEY]) {
      applyConfiguration(changes[STORAGE_KEY].newValue?.configuration);
    }
  });

  window.addEventListener("click", onClick, true);
  window.addEventListener("auxclick", onClick, true);
  window.addEventListener("popstate", check);
  window.addEventListener("hashchange", check);
  window.addEventListener("pageshow", () => {
    // 戻る・進む・タブ復元で表示されたページも再検査し、設定も取り直す。
    check();
    requestSync();
  });
  document.addEventListener("visibilitychange", () => {
    updatePolling();
    if (document.visibilityState === "visible") {
      check();
      requestSync();
    }
  });
  document.addEventListener("DOMContentLoaded", updateAdapterUI, { once: true });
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
