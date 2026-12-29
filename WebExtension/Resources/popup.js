// ポップアップ: 現在のページの URL からルールを追加する（仕様書 9.5）。
// URL はユーザーがポップアップを開いた操作に基づく権限（activeTab）で取得する。
"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const Matcher = globalThis.ShortBlockMatcher;
const Logic = globalThis.ShortBlockLogic;

const $ = (id) => document.getElementById(id);

async function showSyncStatus() {
  const status = $("sync-status");
  let result;
  try {
    result = await api.runtime.sendMessage({ type: "sync", force: true });
  } catch (_) {
    result = null;
  }

  if (result?.ok) {
    status.textContent =
      result.isEnabled === false
        ? "Short Blocker アプリでブロックを停止中です。ルールを追加しても、再開するまでブロックされません。"
        : "アプリの最新のルールを読み込みました。";
    return;
  }
  status.classList.add("warning");
  if (result?.message) {
    status.textContent = result.message;
  } else if (result?.hasCache) {
    status.textContent =
      "アプリのルールを読み込めませんでした。前回のルールで動作しています。Short Blocker アプリを一度開いてください。";
  } else {
    status.textContent =
      "まだアプリのルールを読み込めていません。Short Blocker アプリを一度開いてから、もう一度お試しください。";
  }
}

async function currentTab() {
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true });
    return tab ?? null;
  } catch (_) {
    return null;
  }
}

// このタブで Content Script が動いているか。対象外のサイトや、サイトの許可が未設定なら応答がない。
async function contentScriptIsRunning(tab) {
  if (tab?.id === undefined) return false;
  try {
    const reply = await api.tabs.sendMessage(tab.id, { type: "ping" });
    return reply?.ok === true;
  } catch (_) {
    return false;
  }
}

async function setUpAddSection() {
  const tab = await currentTab();
  const parsed = Matcher.parse(tab?.url ?? "");
  const candidates = parsed && !parsed.hasNonDefaultPort ? Logic.pathCandidates(parsed.path) : [];
  if (candidates.length === 0) {
    $("unsupported").hidden = false;
    return;
  }

  if (!(await contentScriptIsRunning(tab))) {
    $("guard-warning").hidden = false;
  }

  const includeSubdomains = $("include-subdomains");
  const hostLabel = $("host");
  const selectedHost = () => (includeSubdomains.checked ? Logic.baseHost(parsed.host) : parsed.host);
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
    // 最も広い範囲（/shorts など）を既定にする。個別ページだけを選ぶと、ほかのページは止まらない。
    input.checked = index === 0;
    const text = document.createElement("span");
    text.textContent = index === 0 && candidates.length > 1 ? `${path} で始まるすべてのページ` : `${path} とその先のページ`;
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
        : "追加しました。Safari への反映は、Short Blocker アプリを開くと行われます。";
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
