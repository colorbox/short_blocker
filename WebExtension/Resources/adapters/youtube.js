// YouTube 用 Adapter（仕様書 8）。URL の判定は共通処理が行い、ここにはサイト固有の事柄だけを置く。
// セレクターは YouTube 側の変更で効かなくなり得るため、実機検証と更新の対象。
// 効かなくなった場合も通常の画面を壊さないよう、Shorts に関係する要素だけを局所的に指定する。
(function () {
  "use strict";

  const ROOT = "html.shortblock-hide-ui";
  const SHORTS_LINK = 'a[href^="/shorts/"], a[href="/shorts"]';

  const selectors = [
    // デスクトップ: サイドバーの Shorts
    `ytd-guide-entry-renderer:has(a[title="Shorts"])`,
    `ytd-mini-guide-entry-renderer:has(a[title="Shorts"])`,
    `ytd-mini-guide-entry-renderer[aria-label="Shorts"]`,
    // デスクトップ: ホーム・検索結果の Shorts 棚
    `ytd-rich-section-renderer:has(ytd-rich-shelf-renderer[is-shorts])`,
    `ytd-rich-shelf-renderer[is-shorts]`,
    `ytd-reel-shelf-renderer`,
    // 棚の中身がすべてショートのときだけ隠す（通常の動画が混ざる棚は残す）。
    `grid-shelf-view-model:has(${SHORTS_LINK}):not(:has(a[href^="/watch"]))`,
    // デスクトップ: 検索結果・関連動画に混ざる Shorts
    `ytd-video-renderer:has(${SHORTS_LINK})`,
    `ytd-grid-video-renderer:has(${SHORTS_LINK})`,
    `ytd-compact-video-renderer:has(${SHORTS_LINK})`,
    // モバイル: 下部タブの Shorts
    `ytm-pivot-bar-item-renderer:has(.pivot-shorts)`,
    // モバイル: Shorts 棚とカード
    `ytm-reel-shelf-renderer`,
    `ytm-rich-section-renderer:has(ytm-shorts-lockup-view-model)`,
    `ytm-rich-section-renderer:has(ytm-reel-shelf-renderer)`,
    `ytm-shorts-lockup-view-model`,
    `ytm-video-with-context-renderer:has(${SHORTS_LINK})`,
    `ytm-compact-video-renderer:has(${SHORTS_LINK})`,
  ];

  const adapter = {
    id: "youtube",

    matchesHost(hostname) {
      return hostname === "youtube.com" || hostname.endsWith(".youtube.com");
    },

    // 禁止 URL から復帰するときの安全なトップページ。
    safeURL() {
      return location.origin + "/";
    },

    // YouTube が画面遷移時に document へ発行するイベント。URL の再評価の契機にする。
    navigationEvents: ["yt-navigate-start", "yt-navigate-finish", "state-navigateend"],

    // 共通処理が html 要素にクラスを付けている間だけ効く。クラスを外せばすべて解除される。
    css: selectors.map((selector) => `${ROOT} ${selector}`).join(",\n") + " { display: none !important; }",
  };

  (globalThis.ShortBlockAdapters ??= []).push(adapter);
})();
