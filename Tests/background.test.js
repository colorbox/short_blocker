// Background Script（WebExtension/Resources/background.js）のテスト。拡張機能 API は代役に差し替える。
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const EXTENSION_ID = "shortblock-test";

function loadBackground(native) {
  const storage = {};
  const nativeCalls = [];
  const noop = { addListener() {} };
  globalThis.ShortBlockMatcher = require("../WebExtension/Resources/matcher.js");
  globalThis.ShortBlockI18n = require("../WebExtension/Resources/i18n.js");
  globalThis.browser = {
    runtime: {
      id: EXTENSION_ID,
      onMessage: noop,
      onInstalled: noop,
      onStartup: noop,
      sendNativeMessage: async (_app, message) => {
        nativeCalls.push(message);
        return native(message);
      },
    },
    storage: {
      local: {
        get: async (key) => (key in storage ? { [key]: structuredClone(storage[key]) } : {}),
        set: async (values) => Object.assign(storage, structuredClone(values)),
      },
    },
  };
  const path = require.resolve("../WebExtension/Resources/background.js");
  delete require.cache[path];
  return { background: require(path), storage, nativeCalls };
}

const configuration = (revision, rules = []) => ({ revision, isEnabled: true, rules, enabledAdapters: [] });
const shorts = { host: "youtube.com", includeSubdomains: true, path: "/shorts", match: "subtree" };
const fromTab = { id: EXTENSION_ID, tab: { id: 1 } };
const fromPopup = { id: EXTENSION_ID };
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

test("同期した設定をキャッシュし、失敗しても前回の設定を残す", async () => {
  let reply = { ok: true, configuration: configuration(3, [shorts]) };
  const { background, storage } = loadBackground(() => reply);
  await settle();
  assert.equal(storage.shortblock.configuration.revision, 3);
  assert.equal(storage.shortblock.configuration.rules.length, 1);

  reply = { ok: false, error: "corrupted", message: "読み込めません" };
  const failed = await background.handleMessage({ type: "sync", force: true }, fromPopup);
  assert.equal(failed.ok, false);
  assert.equal(failed.error, "corrupted");
  assert.equal(failed.message, "読み込めません");
  assert.equal(failed.hasCache, true);
  assert.equal(storage.shortblock.configuration.revision, 3, "前回の設定を使い続ける");
  assert.equal(storage.shortblock.syncError, "corrupted");

  // 形の不正な応答も失敗として扱う。
  reply = { ok: true, configuration: { revision: "x" } };
  const invalid = await background.handleMessage({ type: "sync", force: true }, fromPopup);
  assert.equal(invalid.ok, false);
  assert.equal(storage.shortblock.configuration.revision, 3);
});

test("初回の同期に失敗したときは、キャッシュがないことを伝える", async () => {
  const { background } = loadBackground(() => {
    throw new Error("native unreachable");
  });
  await settle();
  const result = await background.handleMessage({ type: "sync", force: true }, fromPopup);
  assert.deepEqual(
    { ok: result.ok, hasCache: result.hasCache, error: result.error },
    { ok: false, hasCache: false, error: "native-unreachable" }
  );
});

test("ページからの同期は間引き、ホスト名はタブからのものだけを渡す", async () => {
  const { background, nativeCalls } = loadBackground(() => ({ ok: true, configuration: configuration(1) }));
  await settle();
  nativeCalls.length = 0;

  await background.handleMessage({ type: "sync", host: "www.youtube.com" }, fromTab);
  const throttled = await background.handleMessage({ type: "sync", host: "www.youtube.com" }, fromTab);
  assert.equal(throttled.throttled, true);
  assert.deepEqual(nativeCalls, [{ type: "getConfiguration", host: "www.youtube.com" }]);

  // ページの Content Script は force を指定できない。
  await background.handleMessage({ type: "sync", host: "www.youtube.com", force: true }, fromTab);
  assert.equal(nativeCalls.length, 1);

  // ポップアップが名乗ったホスト名は使わない（サイトでの動作確認にならないため）。
  await background.handleMessage({ type: "sync", host: "www.youtube.com", force: true }, fromPopup);
  assert.deepEqual(nativeCalls[1], { type: "getConfiguration" });
});

test("ほかの拡張機能やページからのメッセージを拒否する", async () => {
  const { background, nativeCalls } = loadBackground(() => ({ ok: true, configuration: configuration(1) }));
  await settle();
  nativeCalls.length = 0;

  const rule = { type: "addRule", host: "example.com", path: "/a" };
  assert.equal((await background.handleMessage(rule, { id: "someone-else" })).error, "forbidden");
  assert.equal((await background.handleMessage(rule, fromTab)).error, "forbidden", "ページからはルールを追加できない");
  assert.equal((await background.handleMessage(null, fromPopup)).error, "invalid-message");
  assert.equal((await background.handleMessage({ type: 1 }, fromPopup)).error, "invalid-message");
  assert.equal((await background.handleMessage({ type: "wipe" }, fromPopup)).error, "unknown-type");
  assert.equal(nativeCalls.length, 0);
});

test("ルールを追加したあとは、追加後の設定を取り直す", async () => {
  let revision = 1;
  const { background, storage, nativeCalls } = loadBackground((message) => {
    if (message.type === "addRule") {
      revision = 2;
      return { ok: true, applied: false };
    }
    return { ok: true, configuration: configuration(revision, revision === 2 ? [shorts] : []) };
  });
  await settle();

  const result = await background.handleMessage({ type: "addRule", host: "youtube.com", path: "/shorts" }, fromPopup);
  assert.deepEqual(result, { ok: true, applied: false });
  assert.equal(storage.shortblock.configuration.revision, 2);
  assert.deepEqual(nativeCalls.at(-2), {
    type: "addRule",
    host: "youtube.com",
    path: "/shorts",
    match: "subtree",
    includeSubdomains: true,
  });
});

test("アプリと通信できないときは、文言を添えて失敗を返す（i18n が使えなければ英語）", async () => {
  const { background } = loadBackground((message) => {
    if (message.type === "addRule") throw new Error("native unreachable");
    return { ok: true, configuration: configuration(1) };
  });
  await settle();
  const result = await background.handleMessage({ type: "addRule", host: "youtube.com", path: "/shorts" }, fromPopup);
  assert.deepEqual(result, { ok: false, message: "Couldn’t communicate with the Short Blocker app." });
});
