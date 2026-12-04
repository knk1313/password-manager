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
