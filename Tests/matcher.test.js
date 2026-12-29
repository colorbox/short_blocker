// matcher.js のテスト。Swift 側と同じフィクスチャを使う（仕様書 T19）。
// 実行: node --test Tests/*.test.js
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const Matcher = require("../WebExtension/Resources/matcher.js");
const fixtures = JSON.parse(
  fs.readFileSync(path.join(__dirname, "fixtures", "url-matching.json"), "utf8")
);

for (const group of fixtures.groups) {
  test(group.name, () => {
    for (const { url, expected } of group.cases) {
      const actual = Matcher.isBlocked(url, [group.rule]) ? "BLOCK" : "ALLOW";
      assert.equal(actual, expected, url);
    }
  });
}

test("複数ルールは OR で判定する", () => {
  const rules = [
    { host: "youtube.com", includeSubdomains: true, path: "/shorts", match: "subtree" },
    { host: "x.com", includeSubdomains: true, path: "/explore", match: "subtree" },
  ];
  assert.equal(Matcher.isBlocked("https://x.com/explore/tabs/for-you", rules), true);
  assert.equal(Matcher.isBlocked("https://x.com/home", rules), false);
  assert.equal(Matcher.matchingRules("https://m.youtube.com/shorts/a", rules).length, 1);
  assert.equal(Matcher.isBlocked("https://x.com/explore", []), false);
});

test("sanitizeConfiguration は必要な項目だけを取り出す", () => {
  const sanitized = Matcher.sanitizeConfiguration({
    revision: 3,
    isEnabled: true,
    rules: [
      { id: "x", host: "youtube.com", includeSubdomains: true, path: "/shorts", match: "subtree", extra: 1 },
    ],
    enabledAdapters: ["youtube", 42, ""],
    unknown: "ignored",
  });
  assert.deepEqual(sanitized, {
    revision: 3,
    isEnabled: true,
    rules: [{ host: "youtube.com", includeSubdomains: true, path: "/shorts", match: "subtree", caseInsensitivePath: false }],
    enabledAdapters: ["youtube"],
  });
});

test("sanitizeConfiguration は不正な形を拒否する", () => {
  const valid = { host: "a.com", includeSubdomains: false, path: "/a", match: "exact" };
  const reject = [
    null,
    "text",
    {},
    { revision: "1", rules: [] },
    { revision: 1, rules: "none" },
    { revision: 1, rules: [null] },
    { revision: 1, rules: [{ ...valid, match: "regex" }] },
    { revision: 1, rules: [{ ...valid, path: "a" }] },
    { revision: 1, rules: [{ ...valid, host: 1 }] },
    { revision: 1, rules: [{ ...valid, host: "a".repeat(3000) }] },
    { revision: 1, rules: new Array(2001).fill(valid) },
  ];
  for (const value of reject) {
    assert.equal(Matcher.sanitizeConfiguration(value), null, JSON.stringify(value)?.slice(0, 80));
  }
});
