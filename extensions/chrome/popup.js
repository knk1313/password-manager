import { fillForm, fillNewPassword, fillPage, readLogin } from "./fill.js";
import { generateWithRules, parsePasswordRules } from "./rules.js";
import { copyCodeAfterFill } from "./code.js";

const HOST = "com.knk1313.password_manager";
const site = document.getElementById("site");
const statusLine = document.getElementById("status");
const list = document.getElementById("items");
const formsHeading = document.getElementById("forms-heading");
const formList = document.getElementById("forms");
const actions = document.getElementById("actions");
const saveButton = document.getElementById("save");
const generateButton = document.getElementById("generate");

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
  const copied = await copyCodeAfterFill(ask, tab.url, item.id, response.credentials, outcome);
  if (copied) {
    show(copied);
    setTimeout(() => window.close(), 1500);
    return;
  }
  window.close();
}

async function fillFormItem(tab, item) {
  show(`${item.title} を入れています…`);
  const response = await ask({ kind: "fillForm", url: tab.url, itemID: item.id });
  if (response.status !== "ok" || !response.fields) {
    show(explain(response));
    return;
  }
  const outcome = await run(tab, fillForm, [new URL(tab.url).origin, response.fields]);
  if (!outcome || outcome.filled.length === 0) {
    show(outcome?.reason === "origin" ? "ページが変わったので入れませんでした" : "入力欄が見つかりませんでした。カード欄が別の枠にあるページでは入れられません");
    return;
  }
  window.close();
}

async function run(tab, func, args) {
  const [result] = await chrome.scripting.executeScript({ target: { tabId: tab.id, frameIds: [0] }, func, args });
  return result?.result;
}

async function save(tab, username, password) {
  return ask({ kind: "save", url: tab.url, username, password });
}

async function saveTyped(tab) {
  const typed = await run(tab, readLogin, [new URL(tab.url).origin]);
  if (!typed || typed.reason) {
    show(typed?.reason === "origin" ? "ページが変わったので読めませんでした" : "パスワード欄が空です。入力してから押してください");
    return;
  }
  show("保存しています…");
  const response = await save(tab, typed.username, typed.password);
  show(response.status === "ok" ? response.message : explain(response));
}

async function generate(tab) {
  const origin = new URL(tab.url).origin;
  const check = await run(tab, fillNewPassword, [origin, "", true]);
  if (!check || check.reason) {
    show(check?.reason === "origin" ? "ページが変わったので入れませんでした" : "パスワード欄が見つかりませんでした");
    return;
  }
  let password;
  try {
    password = generateWithRules(parsePasswordRules(check.rules), check);
  } catch (error) {
    show(`${error.message}。pm gen --rules で決まりを変えて作ってください`);
    return;
  }
  show("新しいパスワードを保存しています…");
  const response = await save(tab, check.username, password);
  if (response.status !== "ok") {
    show(explain(response));
    return;
  }
  const filled = await run(tab, fillNewPassword, [origin, password, false]);
  if (!filled || filled.filled === 0) {
    show(`${response.message}。ページには入れられなかったので、一覧から入れてください`);
    return;
  }
  show(`${response.message}。ページの ${filled.filled} 個の欄に入れました。送信して登録を終えてください`);
}

function guard(task) {
  return () => {
    saveButton.disabled = true;
    generateButton.disabled = true;
    task()
      .catch((error) => show(String(error.message ?? error)))
      .finally(() => {
        saveButton.disabled = false;
        generateButton.disabled = false;
      });
  };
}

function signInHint(item) {
  return `${item.title} は ${item.signInWith} でサインインします。ページのサインインのボタンから選んでください`;
}

function render(tab, items, target, onPick) {
  for (const item of items) {
    const row = document.createElement("li");
    const button = document.createElement("button");
    const title = document.createElement("span");
    title.className = "title";
    title.textContent = item.title;
    button.append(title);
    const detail = item.signInWith ?? item.username;
    if (detail) {
      const username = document.createElement("span");
      username.className = "username";
      username.textContent = detail;
      button.append(username);
    }
    const pick = item.signInWith ? async () => show(signInHint(item)) : onPick;
    button.addEventListener("click", () => pick(tab, item).catch((error) => show(String(error.message ?? error))));
    row.append(button);
    target.append(row);
  }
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
  saveButton.addEventListener("click", guard(() => saveTyped(tab)));
  generateButton.addEventListener("click", guard(() => generate(tab)));
  actions.hidden = false;
  const forms = await ask({ kind: "listForms", url: tab.url }).catch(() => null);
  if (forms?.status === "ok" && forms.items?.length) {
    render(tab, forms.items, formList, fillFormItem);
    formsHeading.hidden = false;
  }
  if (!response.items?.length) {
    show("このサイトのログインはありません。項目の URL にこのサイトを入れると出てきます");
  } else {
    render(tab, response.items, list, fill);
  }
  document.querySelector("li button")?.focus();
}

main();
