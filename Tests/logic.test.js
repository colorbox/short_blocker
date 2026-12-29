// Content Script とポップアップの共通処理（WebExtension/Resources/logic.js）のテスト。
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const Logic = require("../WebExtension/Resources/logic.js");

test("pathCandidates は広い範囲から順に並べ、サイト全体は候補にしない", () => {
  assert.deepEqual(Logic.pathCandidates("/shorts/abc123"), ["/shorts", "/shorts/abc123"]);
  assert.deepEqual(Logic.pathCandidates("/a/b/c/"), ["/a", "/a/b", "/a/b/c"]);
  assert.deepEqual(Logic.pathCandidates("/"), []);
  assert.deepEqual(Logic.pathCandidates(""), []);
});

test("baseHost はよくある接頭辞だけを外し、ドットのない名前にはしない", () => {
  assert.equal(Logic.baseHost("www.youtube.com"), "youtube.com");
  assert.equal(Logic.baseHost("m.youtube.com"), "youtube.com");
  assert.equal(Logic.baseHost("mobile.twitter.com"), "twitter.com");
  assert.equal(Logic.baseHost("music.youtube.com"), "music.youtube.com");
  assert.equal(Logic.baseHost("m.me"), "m.me");
  assert.equal(Logic.baseHost("www.com"), "www.com");
});

test("nextRecovery は短時間の繰り返しを上限で止める", () => {
  const limits = { windowMs: 10000, limit: 3 };
  let record = null;
  const attempts = [];
  for (let i = 0; i < 4; i++) {
    const next = Logic.nextRecovery(record, 1000 + i * 100, limits);
    record = next.record;
    attempts.push([next.attempt, next.allowed]);
  }
  assert.deepEqual(attempts, [[1, true], [2, true], [3, true], [4, false]]);

  // 時間が経てば数え直す。
  const later = Logic.nextRecovery(record, 1000 + 20000, limits);
  assert.deepEqual([later.attempt, later.allowed], [1, true]);
});

test("nextRecovery はページ側に書き換えられた不正な記録を信用しない", () => {
  const limits = { windowMs: 10000, limit: 3 };
  const forged = [
    { since: 5000, count: -100 }, // 回数を巻き戻して無限に復帰させる
    { since: 9e15, count: 0 }, // 未来の時刻で期間を延ばす
    { since: "1000", count: 1 },
    { since: 1000, count: 1.5 },
    { since: NaN, count: 1 },
    "text",
    [],
  ];
  for (const record of forged) {
    const next = Logic.nextRecovery(record, 6000, limits);
    assert.deepEqual(next.record, { since: 6000, count: 1 }, JSON.stringify(record));
  }
});

test("pickDestination は同じオリジンのブロック対象外だけを選ぶ", () => {
  const base = {
    currentHref: "https://www.youtube.com/shorts/abc",
    origin: "https://www.youtube.com",
    isBlocked: (url) => new URL(url).pathname.startsWith("/shorts"),
    fallbacks: [undefined, "https://www.youtube.com/"],
  };
  const pick = (extra) => Logic.pickDestination({ ...base, attempt: 1, ...extra });

  assert.equal(pick({ lastAllowed: "https://www.youtube.com/watch?v=1" }), "https://www.youtube.com/watch?v=1");
  // 2 回目以降は、直前のページがブロック対象へ送り返している可能性があるので使わない。
  assert.equal(pick({ lastAllowed: "https://www.youtube.com/watch?v=1", attempt: 2 }), "https://www.youtube.com/");
  assert.equal(pick({ lastAllowed: "https://evil.example/" }), "https://www.youtube.com/");
  assert.equal(pick({ lastAllowed: "https://www.youtube.com/shorts/other" }), "https://www.youtube.com/");
  assert.equal(pick({ lastAllowed: "javascript:alert(1)" }), "https://www.youtube.com/");
  assert.equal(pick({ lastAllowed: "not a url" }), "https://www.youtube.com/");
  assert.equal(pick({ lastAllowed: null }), "https://www.youtube.com/");
  // サイト全体がブロック対象なら、移動先はない。
  assert.equal(pick({ lastAllowed: null, isBlocked: () => true }), null);
  // 現在の URL と同じ場所へは移動しない。
  assert.equal(
    pick({ lastAllowed: null, currentHref: "https://www.youtube.com/", isBlocked: () => false }),
    null
  );
});
