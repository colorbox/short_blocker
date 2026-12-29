// Background Script: Native Handler から設定を取得してローカルにキャッシュし、
// Content Script とポップアップからの要求を中継する（仕様書 7.4）。
// Content Script は Native Handler と直接通信しない。
"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const Matcher = globalThis.ShortBlockMatcher;

// Safari はこの値を無視して、拡張機能を含むアプリの Native Handler に届ける。
const NATIVE_APP_ID = "application.id";
const STORAGE_KEY = "shortblock";

let inflightSync = null;

async function readCache() {
  const stored = await api.storage.local.get(STORAGE_KEY);
  return stored[STORAGE_KEY] ?? null;
}

async function syncFromNative() {
  let response;
  try {
    response = await api.runtime.sendNativeMessage(NATIVE_APP_ID, { type: "getConfiguration" });
  } catch (error) {
    response = { ok: false, error: "native-unreachable", message: String(error?.message ?? error) };
  }

  const configuration = response?.ok ? Matcher.sanitizeConfiguration(response.configuration) : null;
  const cache = await readCache();

  if (!configuration) {
    // 取得に失敗しても、最後に同期できた設定は使い続ける。失敗したことだけを記録する。
    const syncError = typeof response?.error === "string" ? response.error : "invalid-response";
    if (cache?.syncError !== syncError) {
      await api.storage.local.set({ [STORAGE_KEY]: { ...(cache ?? {}), syncError } });
    }
    return { ok: false, error: syncError };
  }

  const changed =
    !cache ||
    cache.syncError ||
    JSON.stringify(cache.configuration) !== JSON.stringify(configuration);
  if (changed) {
    // Content Script は storage.onChanged でこの更新を受け取る。
    await api.storage.local.set({
      [STORAGE_KEY]: { configuration, syncedAt: Date.now(), syncError: null },
    });
  }
  return { ok: true, revision: configuration.revision };
}

function sync() {
  if (!inflightSync) {
    inflightSync = syncFromNative().finally(() => {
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
    return { ok: false, message: "アプリと通信できませんでした。" };
  }
  await sync();
  if (response?.ok) return { ok: true, applied: response.applied === true };
  return { ok: false, message: typeof response?.message === "string" ? response.message : "追加できませんでした。" };
}

async function handleMessage(message, sender) {
  // 自分自身の拡張機能からのメッセージだけを受け付ける。
  if (sender?.id !== api.runtime.id) return { ok: false, error: "forbidden" };
  if (!message || typeof message !== "object" || typeof message.type !== "string") {
    return { ok: false, error: "invalid-message" };
  }

  switch (message.type) {
    case "sync":
      return sync();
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

api.runtime.onInstalled.addListener(() => void sync());
api.runtime.onStartup.addListener(() => void sync());
void sync();
