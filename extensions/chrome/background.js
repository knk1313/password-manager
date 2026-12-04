import { fillPage } from "./fill.js";
import { copyCodeAfterFill } from "./code.js";

const HOST = "com.knk1313.password_manager";
const KINDS = new Set(["passkeyList", "passkeyGet", "passkeyCreate"]);

export function nativeMessageFor(message, sender, extensionID) {
  if (sender.id !== extensionID || !sender.tab || sender.frameId !== 0) return null;
  if (typeof sender.origin !== "string" || !sender.origin.startsWith("http")) return null;
  if (!KINDS.has(message?.kind) || typeof message.passkey !== "object" || message.passkey === null) return null;
  const out = { kind: message.kind, url: sender.origin, passkey: message.passkey };
  if (message.kind === "passkeyGet") {
    if (typeof message.itemID !== "string") return null;
    out.itemID = message.itemID;
  }
  return out;
}

if (globalThis.chrome?.runtime?.onMessage) {
  chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    const native = nativeMessageFor(message, sender, chrome.runtime.id);
    if (!native) return false;
    chrome.runtime
      .sendNativeMessage(HOST, native)
      .then(sendResponse)
      .catch(() =>
        sendResponse({ status: "locked", message: "Password Manager アプリを開いて、設定で Chrome 拡張を使えるようにする" }),
      );
    return true;
  });
}

export function pickLogin(items) {
  const usable = (items ?? []).filter((item) => !item.signInWith);
  return usable.length === 1 && (items ?? []).length === 1 ? usable[0] : null;
}

export async function fillActiveTab(api) {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || !/^https?:\/\//.test(tab.url)) return "page";
  const list = await api.runtime.sendNativeMessage(HOST, { kind: "list", url: tab.url });
  if (list?.status !== "ok") return list?.status ?? "error";
  const item = pickLogin(list.items);
  if (!item) return list.items?.length ? "choose" : "none";
  const response = await api.runtime.sendNativeMessage(HOST, { kind: "fill", url: tab.url, itemID: item.id });
  if (response?.status !== "ok" || !response.credentials) return response?.status ?? "error";
  const [result] = await api.scripting.executeScript({
    target: { tabId: tab.id, frameIds: [0] },
    func: fillPage,
    args: [new URL(tab.url).origin, response.credentials],
  });
  const outcome = result?.result;
  if (!outcome?.filled?.length) return "nofield";
  await copyCodeAfterFill((message) => api.runtime.sendNativeMessage(HOST, message), tab.url, item.id, response.credentials, outcome);
  return "filled";
}

export async function onFillCommand(api) {
  const outcome = await fillActiveTab(api).catch(() => "error");
  if (outcome !== "filled") await api.action.openPopup?.().catch(() => {});
  return outcome;
}

if (globalThis.chrome?.commands?.onCommand) {
  chrome.commands.onCommand.addListener((command) => {
    if (command === "fill-login") onFillCommand(chrome);
  });
}
