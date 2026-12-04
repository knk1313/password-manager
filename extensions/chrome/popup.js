import { fillPage } from "./fill.js";

const HOST = "com.knk1313.password_manager";
const site = document.getElementById("site");
const statusLine = document.getElementById("status");
const list = document.getElementById("items");

function show(message) {
  statusLine.textContent = message;
  statusLine.hidden = false;
}

function explain(response) {
  if (response.message) return response.message;
  if (response.status === "locked") return "Password Manager アプリでロックを解除してください";
  if (response.status === "denied") return "Password Manager で許可されませんでした";
  return "うまくいきませんでした";
}

async function ask(message) {
  return chrome.runtime.sendNativeMessage(HOST, message);
}

async function fill(tab, item) {
  show(`${item.title} を入れています…`);
  const response = await ask({ kind: "fill", url: tab.url, itemID: item.id });
  if (response.status !== "ok" || !response.credentials) {
    show(explain(response));
    return;
  }
  const [result] = await chrome.scripting.executeScript({
    target: { tabId: tab.id, frameIds: [0] },
    func: fillPage,
    args: [new URL(tab.url).origin, response.credentials],
  });
  const outcome = result?.result;
  if (!outcome || outcome.filled.length === 0) {
    show(outcome?.reason === "origin" ? "ページが変わったので入れませんでした" : "入力欄が見つかりませんでした");
    return;
  }
  window.close();
}

function render(tab, items) {
  for (const item of items) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    const title = document.createElement("span");
    title.className = "title";
    title.textContent = item.title;
    button.append(title);
    if (item.username) {
      const username = document.createElement("span");
      username.className = "username";
      username.textContent = item.username;
      button.append(username);
    }
    button.addEventListener("click", () => fill(tab, item).catch((error) => show(String(error.message ?? error))));
    row.append(button);
    list.append(row);
  }
  list.querySelector("button")?.focus();
}

async function main() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || !/^https?:\/\//.test(tab.url)) {
    show("このページには入力できません");
    return;
  }
  site.textContent = new URL(tab.url).hostname;
  let response;
  try {
    response = await ask({ kind: "list", url: tab.url });
  } catch {
    show("pm とつながっていません。README の「Chrome 拡張」の手順で pm を登録してください");
    return;
  }
  if (response.status !== "ok") {
    show(explain(response));
    return;
  }
  if (!response.items?.length) {
    show("このサイトの項目はありません。項目の URL にこのサイトを入れると出てきます");
    return;
  }
  render(tab, response.items);
}

main();
