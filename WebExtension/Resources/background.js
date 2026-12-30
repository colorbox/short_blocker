// Background Script: Native Handler から設定を取得してローカルにキャッシュし、
// Content Script とポップアップからの要求を中継する（仕様書 7.4）。
// Content Script は Native Handler と直接通信しない。
"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const Matcher = globalThis.ShortBlockMatcher;
const { t } = globalThis.ShortBlockI18n;

// Safari はこの値を無視して、拡張機能を含むアプリの Native Handler に届ける。
const NATIVE_APP_ID = "application.id";
const STORAGE_KEY = "shortblock";
// 同じサイトからの同期は、この間隔より短くは Native Handler に問い合わせない。
const SYNC_INTERVAL_MS = 30000;

let inflightSync = null;
// サイト（ホスト名）ごとの、最後に Native Handler へ問い合わせた時刻。
const lastSyncByHost = new Map();

async function readCache() {
  const stored = await api.storage.local.get(STORAGE_KEY);
  return stored[STORAGE_KEY] ?? null;
}

function summary(cache, extra) {
  return {
    hasCache: Boolean(cache?.configuration),
    revision: cache?.configuration?.revision ?? null,
    isEnabled: cache?.configuration?.isEnabled ?? null,
    ...extra,
  };
}

async function syncFromNative(host) {
  const request = { type: "getConfiguration" };
  if (typeof host === "string" && host.length > 0 && host.length <= 253) request.host = host;

  let response;
  try {
    response = await api.runtime.sendNativeMessage(NATIVE_APP_ID, request);
  } catch (error) {
    response = { ok: false, error: "native-unreachable" };
  }

  const configuration = response?.ok ? Matcher.sanitizeConfiguration(response.configuration) : null;
  const cache = await readCache();

  if (!configuration) {
    // 取得に失敗しても、最後に同期できた設定は使い続ける。失敗したことだけを記録する。
    const syncError = typeof response?.error === "string" ? response.error : "invalid-response";
    if (cache?.syncError !== syncError) {
      await api.storage.local.set({ [STORAGE_KEY]: { ...(cache ?? {}), syncError } });
    }
    return summary(cache, {
      ok: false,
      error: syncError,
      message: typeof response?.message === "string" ? response.message : null,
    });
  }

  const changed =
    !cache ||
    cache.syncError ||
    JSON.stringify(cache.configuration) !== JSON.stringify(configuration);
  const next = { configuration, syncError: null };
  if (changed) {
    // Content Script は storage.onChanged でこの更新を受け取る。
    await api.storage.local.set({ [STORAGE_KEY]: next });
  }
  return summary(next, {
    ok: true,
    ruleCount: Number.isInteger(response.ruleCount) ? response.ruleCount : configuration.rules.length,
  });
}

// force がなければ、同じサイトからの短い間隔の要求にはキャッシュの内容だけを返す。
async function sync({ host = "", force = false } = {}) {
  const now = Date.now();
  if (!force && now - (lastSyncByHost.get(host) ?? 0) < SYNC_INTERVAL_MS) {
    return summary(await readCache(), { ok: true, throttled: true });
  }
  lastSyncByHost.set(host, now);
  if (lastSyncByHost.size > 50) lastSyncByHost.clear();

  if (!inflightSync) {
    inflightSync = syncFromNative(host).finally(() => {
      inflightSync = null;
    });
  }
  return inflightSync;
}

async function addRule(message) {
  const rule = {
    type: "addRule",
    host: String(message.host ?? "").slice(0, 2048),
    path: String(message.path ?? "").slice(0, 2048),
    match: message.match === "exact" ? "exact" : "subtree",
    includeSubdomains: message.includeSubdomains !== false,
  };
  let response;
  try {
    response = await api.runtime.sendNativeMessage(NATIVE_APP_ID, rule);
  } catch (error) {
    return { ok: false, message: t("native_unreachable") };
  }
  // 追加前に始まっていた同期は古い内容を返し得るので、終わるのを待ってから取り直す。
  await inflightSync?.catch(() => {});
  await sync({ force: true });
  if (response?.ok) return { ok: true, applied: response.applied === true };
  return { ok: false, message: typeof response?.message === "string" ? response.message : t("add_failed") };
}

async function handleMessage(message, sender) {
  // 自分自身の拡張機能からのメッセージだけを受け付ける。
  if (sender?.id !== api.runtime.id) return { ok: false, error: "forbidden" };
  if (!message || typeof message !== "object" || typeof message.type !== "string") {
    return { ok: false, error: "invalid-message" };
  }

  switch (message.type) {
    case "sync":
      // ホスト名は、タブ内の Content Script から届いたものだけを使う。
      return sync({
        host: sender.tab && typeof message.host === "string" ? message.host : "",
        force: !sender.tab && message.force === true,
      });
    case "addRule":
      // ルールの追加はポップアップ（タブに属さない拡張ページ）からのみ。
      if (sender.tab) return { ok: false, error: "forbidden" };
      return addRule(message);
    default:
      return { ok: false, error: "unknown-type" };
  }
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  handleMessage(message, sender).then(sendResponse, () => sendResponse({ ok: false, error: "internal" }));
  return true;
});

api.runtime.onInstalled.addListener(() => void sync({ force: true }));
api.runtime.onStartup.addListener(() => void sync({ force: true }));
void sync({ force: true });

// テスト用（Tests/background.test.js）。Safari では module は定義されない。
if (typeof module === "object" && module.exports) {
  module.exports = { handleMessage, sync, syncFromNative };
}
