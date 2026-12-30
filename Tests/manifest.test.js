// 複数の場所に書かれている設定値が食い違っていないことを確認する。
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "..");
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
const manifest = JSON.parse(read("WebExtension/Resources/manifest.json"));

// "*://*.youtube.com/*" → "youtube.com"
const hostsOf = (patterns) =>
  [...new Set(patterns.map((pattern) => /^\*:\/\/(?:\*\.)?([^/]+)\/\*$/.exec(pattern)?.[1]))].sort();

test("Content Script の対象サイトと、サイトの権限が一致している", () => {
  const matches = manifest.content_scripts.flatMap((script) => script.matches);
  assert.ok(matches.every((pattern) => /^\*:\/\/(\*\.)?[a-z0-9.-]+\/\*$/.test(pattern)), "想定外の書式");
  assert.deepEqual([...matches].sort(), [...manifest.host_permissions].sort());
});

test("アプリが表示する対応サイト（SupportedSites）が manifest と一致している", () => {
  const source = read("Shared/Models/BlockingRule.swift");
  const list = /enum SupportedSites \{[\s\S]*?static let hosts = \[([^\]]+)\]/.exec(source)?.[1];
  assert.ok(list, "SupportedSites.hosts が見つからない");
  const hosts = [...list.matchAll(/"([^"]+)"/g)].map((match) => match[1]).sort();
  assert.deepEqual(hosts, hostsOf(manifest.host_permissions));
});

test("プリセットのサイトは Web Extension の対象に含まれる（サイト全体を止める TikTok を除く）", () => {
  const supported = hostsOf(manifest.host_permissions);
  const hosts = [...read("Shared/Presets.swift").matchAll(/host: "([^"]+)"/g)].map((match) => match[1]);
  assert.ok(hosts.length >= 7);
  for (const host of new Set(hosts)) {
    if (host === "tiktok.com") continue;
    assert.ok(supported.includes(host), `${host} が manifest にない`);
  }
});

test("読み込むスクリプトとアイコンが実在する", () => {
  const files = [
    ...manifest.background.scripts,
    ...manifest.content_scripts.flatMap((script) => script.js),
    manifest.action.default_popup,
    ...Object.values(manifest.icons),
  ];
  for (const file of files) {
    assert.ok(fs.existsSync(path.join(root, "WebExtension/Resources", file)), `${file} がない`);
  }
  for (const script of read("WebExtension/Resources/popup.html").matchAll(/<script src="([^"]+)"/g)) {
    assert.ok(fs.existsSync(path.join(root, "WebExtension/Resources", script[1])), `${script[1]} がない`);
  }
});

test("アプリと Web Extension のバージョンが一致している", () => {
  const version = /MARKETING_VERSION: "([^"]+)"/.exec(read("project.yml"))?.[1];
  assert.equal(manifest.version, version);
});

test("Bundle ID の既定値が Xcode の設定と fastlane で一致している", () => {
  const prefix = /^SB_BUNDLE_PREFIX = (\S+)$/m.exec(read("Config/Shared.xcconfig"))?.[1];
  assert.ok(prefix);
  for (const file of ["fastlane/Appfile", "fastlane/Fastfile"]) {
    const defaults = [...read(file).matchAll(/ENV\.fetch\("SB_BUNDLE_PREFIX", "([^"]+)"\)/g)].map((match) => match[1]);
    assert.ok(defaults.length > 0, `${file} に既定値がない`);
    assert.ok(defaults.every((value) => value === prefix), `${file}: ${defaults}`);
  }
});

test("manifest の名前と説明は、どの言語でも Safari の上限（45 文字 / 112 文字）に収まる", () => {
  const locales = path.join(root, "WebExtension/Resources/_locales");
  assert.equal(manifest.name, "__MSG_extension_name__");
  assert.equal(manifest.description, "__MSG_extension_description__");
  for (const locale of fs.readdirSync(locales)) {
    const messages = JSON.parse(fs.readFileSync(path.join(locales, locale, "messages.json"), "utf8"));
    assert.ok([...messages.extension_description.message].length <= 112, `${locale}: 説明が長い`);
    assert.ok([...messages.extension_name.message].length <= 45, `${locale}: 名前が長い`);
  }
});
