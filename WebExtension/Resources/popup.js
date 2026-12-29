// ポップアップ: 現在のページの URL からルールを追加する（仕様書 9.5）。
// URL はユーザーがポップアップを開いた操作に基づく権限（activeTab）で取得する。
"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const Matcher = globalThis.ShortBlockMatcher;

const $ = (id) => document.getElementById(id);

// /a/b/c → ["/a/b/c", "/a/b", "/a"]。ルート（サイト全体）は誤操作を避けるため候補にしない。
function pathCandidates(pathname) {
  const segments = pathname.split("/").filter(Boolean);
  const candidates = [];
  for (let length = segments.length; length >= 1; length--) {
    candidates.push("/" + segments.slice(0, length).join("/"));
  }
  return candidates;
}

// サブドメインを含める場合は、よくある接頭辞を外したホストを登録する。
function baseHost(hostname) {
  return hostname.replace(/^(www|m|mobile)\./, "");
}

async function showSyncStatus() {
  const status = $("sync-status");
  let result;
  try {
    result = await api.runtime.sendMessage({ type: "sync" });
  } catch (_) {
    result = null;
  }
  status.textContent = result?.ok
    ? `設定を同期しました（リビジョン ${result.revision}）`
    : "アプリの設定を取得できませんでした。前回同期した設定で動作します。";
}

async function currentTabURL() {
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true });
    return tab?.url ?? null;
  } catch (_) {
    return null;
  }
}

async function setUpAddSection() {
  const parsed = Matcher.parse((await currentTabURL()) ?? "");
  const candidates = parsed && !parsed.hasNonDefaultPort ? pathCandidates(parsed.path) : [];
  if (candidates.length === 0) {
    $("unsupported").hidden = false;
    return;
  }

  const includeSubdomains = $("include-subdomains");
  const hostLabel = $("host");
  const selectedHost = () => (includeSubdomains.checked ? baseHost(parsed.host) : parsed.host);
  const renderHost = () => {
    hostLabel.textContent = selectedHost();
  };
  includeSubdomains.addEventListener("change", renderHost);
  renderHost();

  const options = $("path-options");
  candidates.forEach((path, index) => {
    const label = document.createElement("label");
    const input = document.createElement("input");
    input.type = "radio";
    input.name = "path";
    input.value = path;
    input.checked = index === 0;
    const text = document.createElement("span");
    text.textContent = path;
    label.append(input, text);
    options.append(label);
  });

  const button = $("add");
  const result = $("result");
  button.addEventListener("click", async () => {
    const path = document.querySelector('input[name="path"]:checked')?.value;
    if (!path) return;
    button.disabled = true;
    result.className = "result";
    result.textContent = "追加しています…";

    let response;
    try {
      response = await api.runtime.sendMessage({
        type: "addRule",
        host: selectedHost(),
        path,
        match: "subtree",
        includeSubdomains: includeSubdomains.checked,
      });
    } catch (_) {
      response = null;
    }

    if (response?.ok) {
      result.textContent = response.applied
        ? "追加しました。"
        : "追加しました。Safari への反映は、アプリを開くと再試行されます。";
    } else {
      result.className = "result error";
      result.textContent = response?.message ?? "追加できませんでした。";
      button.disabled = false;
    }
  });

  $("add-section").hidden = false;
}

showSyncStatus();
setUpAddSection();
