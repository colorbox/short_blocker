// Content Script とポップアップで使う、DOM や拡張機能 API に依存しない処理。
// Tests/logic.test.js で検証する。
(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) {
    module.exports = api;
  } else {
    root.ShortBlockLogic = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  // /a/b/c → ["/a", "/a/b", "/a/b/c"]。広い範囲を先に並べる。
  // ルート（サイト全体）は誤操作を避けるため候補にしない。
  function pathCandidates(pathname) {
    const segments = String(pathname).split("/").filter(Boolean);
    const candidates = [];
    for (let length = 1; length <= segments.length; length++) {
      candidates.push("/" + segments.slice(0, length).join("/"));
    }
    return candidates;
  }

  // サブドメインも対象にする場合は、よくある接頭辞を外したホストを登録する。
  // 外した結果がドットのない名前（m.me → me など）になる場合は外さない。
  function baseHost(hostname) {
    const stripped = String(hostname).replace(/^(www|m|mobile)\./, "");
    return stripped.includes(".") ? stripped : String(hostname);
  }

  // 復帰（安全なページへの移動）の回数を数え、短時間に繰り返していれば止める。
  // record はページ側からも書き換えられる場所（sessionStorage）に置くため、形が不正なら作り直す。
  function nextRecovery(record, now, { windowMs, limit }) {
    const valid =
      record &&
      typeof record === "object" &&
      Number.isFinite(record.since) &&
      Number.isInteger(record.count) &&
      record.count >= 0 &&
      record.since <= now &&
      now - record.since <= windowMs;
    const next = valid ? { since: record.since, count: record.count + 1 } : { since: now, count: 1 };
    return { record: next, allowed: next.count <= limit, attempt: next.count };
  }

  // 復帰先を選ぶ。同じオリジンで、現在の URL と異なり、ブロック対象でないものに限る。
  // 2 回目以降は「直前に見ていたページ」を使わない（そのページがブロック対象へ送り返している場合のため）。
  function pickDestination({ lastAllowed, fallbacks, currentHref, origin, isBlocked, attempt }) {
    const candidates = (attempt <= 1 ? [lastAllowed] : []).concat(fallbacks ?? []);
    for (const candidate of candidates) {
      if (!candidate || candidate === currentHref) continue;
      let url;
      try {
        url = new URL(candidate);
      } catch (_) {
        continue;
      }
      if (url.origin === origin && !isBlocked(url.href)) return url.href;
    }
    return null;
  }

  return { pathCandidates, baseHost, nextRecovery, pickDestination };
});
