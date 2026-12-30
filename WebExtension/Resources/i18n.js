// 文言の取得。browser.i18n（_locales/<言語>/messages.json）から引き、引けないときは英語にする。
// Content Script では拡張機能が更新・無効化された直後に browser.i18n が使えないことがあるため、
// 英語の文言をここにも持つ（_locales/en/messages.json と同じ内容。Tests/i18n.test.js で照合する）。
(function (root, factory) {
  const api = factory(root);
  if (typeof module === "object" && module.exports) {
    module.exports = api;
  } else {
    root.ShortBlockI18n = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function (root) {
  "use strict";

  const DEFAULTS = {
    "extension_name": "Short Blocker Site Guard",
    "extension_description": "Also blocks pages opened from links inside a site. Set each site you want blocked to “Allow” below, not “Deny”.",
    "action_title": "Short Blocker",
    "popup_sync_paused": "Blocking is paused in the Short Blocker app. Rules you add won’t block anything until you turn it back on.",
    "popup_sync_loaded": "Loaded the latest rules from the app.",
    "popup_sync_failed_cached": "Couldn’t load the rules from the app. The previous rules are still in use. Open the Short Blocker app once.",
    "popup_sync_failed_no_cache": "The rules haven’t been loaded from the app yet. Open the Short Blocker app once, then try again.",
    "popup_add_heading": "Block this page",
    "popup_scope_legend": "How much do you want to block?",
    "popup_include_subdomains": "Also include addresses that start with www. or m.",
    "popup_add_button": "Add Rule",
    "popup_guard_warning": "“Short Blocker Site Guard” isn’t running on this page (the site isn’t supported, or it isn’t set to “Allow” in Safari’s settings). Pages opened directly by address are still blocked, but pages opened from links inside the site may not be.",
    "popup_unsupported": "This page’s URL isn’t available, or it can’t be used for a rule.",
    "popup_note": "In Safari’s settings, “Allow” for a site lets this extension run on that site. It doesn’t mean the site is allowed to be viewed. If a site is left on “Ask” or “Deny”, pages opened from links inside it can’t be blocked.",
    "popup_open_app": "Manage rules in the app",
    "popup_path_all_under": "All pages that start with $PATH$",
    "popup_path_and_below": "$PATH$ and the pages under it",
    "popup_adding": "Adding…",
    "popup_added": "Added.",
    "popup_added_pending": "Added. It takes effect in Safari the next time you open the Short Blocker app.",
    "add_failed": "Couldn’t add the rule.",
    "native_unreachable": "Couldn’t communicate with the Short Blocker app.",
    "toast_returned": "Short Blocker: That page is blocked, so you were taken back",
    "toast_link_blocked": "Short Blocker: This link is blocked",
    "overlay_label": "Blocked by Short Blocker",
    "overlay_title": "This page is blocked",
    "overlay_body": "Short Blocker is blocking this page. To unblock it, turn off the rule in the Short Blocker app.",
    "overlay_back": "Go Back",
    "overlay_home": "Go to Home Page",
    "overlay_close_tab": "Close this tab."
  };

  // 英語の文言に $NAME$ 形式のプレースホルダーを順に当てはめる。
  function fallback(key, substitutions) {
    let index = 0;
    return (DEFAULTS[key] ?? "").replace(/\$[A-Z_]+\$/g, () => String(substitutions[index++] ?? ""));
  }

  // t("popup_path_all_under", "/shorts")
  function t(key, ...substitutions) {
    let message = "";
    try {
      const i18n = (root.browser ?? root.chrome)?.i18n;
      message = i18n?.getMessage(key, substitutions.map(String)) ?? "";
    } catch (_) {
      message = "";
    }
    return message || fallback(key, substitutions);
  }

  // 表示に使われている言語（"ja"、"pt-BR" など）。取得できなければ英語とする。
  function language() {
    try {
      return (root.browser ?? root.chrome)?.i18n?.getUILanguage?.() || "en";
    } catch (_) {
      return "en";
    }
  }

  // data-i18n="キー" の付いた要素の文言を差し替える（ポップアップ用）。
  function localizeDocument(document) {
    document.documentElement.lang = language();
    for (const element of document.querySelectorAll("[data-i18n]")) {
      element.textContent = t(element.getAttribute("data-i18n"));
    }
  }

  return { t, language, localizeDocument, DEFAULTS };
});
