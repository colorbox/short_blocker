// URL とルールの論理判定。Swift 側の RuleMatcher と同じ結果になるようにし、
// Tests/fixtures/url-matching.json を共通のフィクスチャとして検証する。
(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) {
    module.exports = api;
  } else {
    root.ShortBlockMatcher = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  // アプリ側の上限（RuleValidator.maxRules = 500）以上であること。
  const MAX_RULES = 2000;
  const MAX_STRING = 2048;

  // 判定に必要な部分だけを取り出す。HTTP/HTTPS 以外や解釈できない URL は null。
  function parse(input) {
    let url;
    try {
      url = new URL(String(input).trim());
    } catch (_) {
      return null;
    }
    if (url.protocol !== "http:" && url.protocol !== "https:") return null;
    if (!url.hostname) return null;
    return {
      host: url.hostname,
      path: url.pathname,
      // URL はデフォルトポートを空文字に正規化する。
      hasNonDefaultPort: url.port !== "",
    };
  }

  function hostMatches(rule, hostname) {
    if (hostname === rule.host) return true;
    return rule.includeSubdomains === true && hostname.endsWith("." + rule.host);
  }

  function pathMatches(rule, rawPathname) {
    const insensitive = rule.caseInsensitivePath === true;
    const path = insensitive ? rule.path.toLowerCase() : rule.path;
    const pathname = insensitive ? rawPathname.toLowerCase() : rawPathname;
    if (rule.match === "exact") return pathname === path;
    if (path === "/") return true;
    return pathname === path || pathname.startsWith(path + "/");
  }

  // 非標準ポートの URL はルールの対象外（一致しない）。
  function ruleMatches(rule, parsed) {
    return (
      !parsed.hasNonDefaultPort &&
      hostMatches(rule, parsed.host) &&
      pathMatches(rule, parsed.path)
    );
  }

  // 一致したルールの配列を返す。空なら ALLOW。
  function matchingRules(urlString, rules) {
    const parsed = parse(urlString);
    if (!parsed || !Array.isArray(rules)) return [];
    return rules.filter((rule) => ruleMatches(rule, parsed));
  }

  function isBlocked(urlString, rules) {
    return matchingRules(urlString, rules).length > 0;
  }

  function isShortString(value) {
    return typeof value === "string" && value.length > 0 && value.length <= MAX_STRING;
  }

  // Native Handler やストレージから受け取った設定の型と大きさを検証し、必要な項目だけを取り出す。
  function sanitizeConfiguration(value) {
    if (!value || typeof value !== "object") return null;
    if (!Number.isInteger(value.revision) || !Array.isArray(value.rules)) return null;
    if (value.rules.length > MAX_RULES) return null;

    const rules = [];
    for (const rule of value.rules) {
      if (!rule || typeof rule !== "object") return null;
      if (!isShortString(rule.host) || !isShortString(rule.path)) return null;
      if (!rule.path.startsWith("/")) return null;
      if (rule.match !== "exact" && rule.match !== "subtree") return null;
      rules.push({
        host: rule.host,
        includeSubdomains: rule.includeSubdomains === true,
        path: rule.path,
        match: rule.match,
        caseInsensitivePath: rule.caseInsensitivePath === true,
      });
    }

    const adapters = Array.isArray(value.enabledAdapters)
      ? value.enabledAdapters.filter(isShortString).slice(0, 50)
      : [];

    return {
      revision: value.revision,
      isEnabled: value.isEnabled === true,
      rules,
      enabledAdapters: adapters,
    };
  }

  return { parse, hostMatches, pathMatches, ruleMatches, matchingRules, isBlocked, sanitizeConfiguration };
});
