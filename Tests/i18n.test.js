// Web Extension の文言（WebExtension/Resources/_locales と i18n.js）のテスト。
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const resources = path.join(__dirname, "..", "WebExtension", "Resources");
const read = (file) => fs.readFileSync(path.join(resources, file), "utf8");
const I18n = require("../WebExtension/Resources/i18n.js");

const EXPECTED_LOCALES = ["de", "en", "es", "fr", "it", "ja", "ko", "pt_BR", "zh_CN", "zh_TW"];
const locales = fs.readdirSync(path.join(resources, "_locales")).sort();
const messages = Object.fromEntries(
  locales.map((locale) => [locale, JSON.parse(read(`_locales/${locale}/messages.json`))])
);
const manifest = JSON.parse(read("manifest.json"));
const placeholdersIn = (text) => [...text.matchAll(/\$([A-Za-z0-9_@]+)\$/g)].map((match) => match[1].toLowerCase()).sort();

test("対応する言語がそろっていて、既定の言語は英語", () => {
  assert.deepEqual(locales, EXPECTED_LOCALES);
  assert.equal(manifest.default_locale, "en");
});

test("すべての言語が同じキーを持ち、空の文言がない", () => {
  const keys = Object.keys(messages.en).sort();
  for (const locale of locales) {
    assert.deepEqual(Object.keys(messages[locale]).sort(), keys, `${locale}: キーが英語と違う`);
    for (const [key, entry] of Object.entries(messages[locale])) {
      assert.ok(typeof entry.message === "string" && entry.message.trim().length > 0, `${locale}/${key}: 文言が空`);
    }
  }
});

test("プレースホルダーが定義と文言で一致し、どの言語でも同じ", () => {
  for (const [key, entry] of Object.entries(messages.en)) {
    const defined = Object.keys(entry.placeholders ?? {}).map((name) => name.toLowerCase()).sort();
    for (const locale of locales) {
      const localized = messages[locale][key];
      assert.deepEqual(
        Object.keys(localized.placeholders ?? {}).map((name) => name.toLowerCase()).sort(),
        defined,
        `${locale}/${key}: placeholders の定義が英語と違う`
      );
      assert.deepEqual(placeholdersIn(localized.message), defined, `${locale}/${key}: 文言中のプレースホルダーが定義と違う`);
      for (const placeholder of Object.values(localized.placeholders ?? {})) {
        assert.match(placeholder.content, /^\$[1-9]$/, `${locale}/${key}: content は $1〜$9`);
      }
    }
  }
});

test("コードと HTML と manifest で使っているキーがすべて定義されていて、使われていないキーがない", () => {
  const used = new Set();
  for (const file of ["popup.js", "content.js", "background.js", "adapters/youtube.js", "logic.js", "matcher.js"]) {
    for (const match of read(file).matchAll(/\bt\(\s*"([a-z0-9_]+)"/g)) used.add(match[1]);
  }
  for (const match of read("popup.html").matchAll(/data-i18n="([^"]+)"/g)) used.add(match[1]);
  for (const match of JSON.stringify(manifest).matchAll(/__MSG_([A-Za-z0-9_@]+)__/g)) used.add(match[1]);

  assert.ok(used.size >= 25, "キーの抽出に失敗している");
  for (const key of used) assert.ok(key in messages.en, `${key} が messages.json にない`);
  assert.deepEqual(Object.keys(messages.en).filter((key) => !used.has(key)), [], "使われていないキーがある");
});

test("利用者向けの文言をコードに直接書いていない", () => {
  const japanese = /["`>][^"`<\n]*[\u3040-\u30ff\u4e00-\u9fff]/;
  for (const file of ["popup.js", "content.js", "background.js", "adapters/youtube.js", "logic.js", "matcher.js", "popup.html"]) {
    const lines = read(file).split("\n").filter((line) => !/^\s*(\/\/|\*|\/\*)/.test(line));
    const offending = lines.filter((line) => japanese.test(line.replace(/\/\/.*$/, "")));
    assert.deepEqual(offending, [], `${file} に日本語の文言が残っている`);
  }
});

test("i18n.js の英語の既定文言は _locales/en と同じ", () => {
  assert.deepEqual(
    I18n.DEFAULTS,
    Object.fromEntries(Object.entries(messages.en).map(([key, entry]) => [key, entry.message]))
  );
});

test("t は browser.i18n を使い、引けないときは英語に当てはめる", () => {
  const saved = globalThis.browser;
  try {
    globalThis.browser = undefined;
    assert.equal(I18n.t("overlay_title"), "This page is blocked");
    assert.equal(I18n.t("popup_path_all_under", "/shorts"), "All pages that start with /shorts");
    assert.equal(I18n.t("no_such_key"), "");
    assert.equal(I18n.language(), "en");

    const calls = [];
    globalThis.browser = {
      i18n: {
        getMessage: (key, substitutions) => {
          calls.push([key, substitutions]);
          return key === "overlay_title" ? "このページはブロックされています" : "";
        },
        getUILanguage: () => "ja",
      },
    };
    assert.equal(I18n.t("overlay_title"), "このページはブロックされています");
    assert.equal(I18n.t("popup_path_and_below", "/a"), "/a and the pages under it", "空文字が返れば英語にする");
    assert.deepEqual(calls[1], ["popup_path_and_below", ["/a"]]);
    assert.equal(I18n.language(), "ja");

    globalThis.browser = { i18n: { getMessage: () => { throw new Error("context invalidated"); } } };
    assert.equal(I18n.t("toast_link_blocked"), "Short Blocker: This link is blocked");
  } finally {
    globalThis.browser = saved;
  }
});

test("読み込み順: i18n.js は、それを使うスクリプトより前に読み込まれる", () => {
  const before = (list, first, second) => list.indexOf(first) !== -1 && list.indexOf(first) < list.indexOf(second);
  assert.ok(before(manifest.background.scripts, "i18n.js", "background.js"));
  for (const script of manifest.content_scripts) assert.ok(before(script.js, "i18n.js", "content.js"));
  const popupScripts = [...read("popup.html").matchAll(/<script src="([^"]+)"/g)].map((match) => match[1]);
  assert.ok(before(popupScripts, "i18n.js", "popup.js"));
});
