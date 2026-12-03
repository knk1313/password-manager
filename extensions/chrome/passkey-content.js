(() => {
  const TAG = "__passwordManagerPasskey";
  let current = null;

  const send = async (message) => {
    try {
      return await chrome.runtime.sendMessage(message);
    } catch {
      return { status: "error", message: "Password Manager の拡張とつながらない" };
    }
  };

  const close = () => {
    current?.host.remove();
    current = null;
  };

  const choose = (title, detail, buttons) =>
    new Promise((resolve) => {
      current?.finish("cancel");
      const host = document.createElement("div");
      const root = host.attachShadow({ mode: "closed" });
      const style = document.createElement("style");
      style.textContent = `
        .box { position: fixed; top: 16px; right: 16px; z-index: 2147483647; width: 320px; padding: 14px;
          border-radius: 12px; background: Canvas; color: CanvasText; box-shadow: 0 8px 30px rgba(0,0,0,.25);
          font: 13px -apple-system, BlinkMacSystemFont, sans-serif; color-scheme: light dark; }
        .title { font-weight: 600; margin-bottom: 4px; }
        .detail { opacity: .75; margin-bottom: 10px; overflow-wrap: anywhere; }
        button { display: block; width: 100%; margin-top: 6px; padding: 7px 10px; border-radius: 8px;
          border: 1px solid color-mix(in srgb, CanvasText 20%, transparent); background: transparent;
          color: inherit; font: inherit; text-align: left; cursor: pointer; }
        button.primary { background: #0a66d8; border-color: #0a66d8; color: white; }
      `;
      const box = document.createElement("div");
      box.className = "box";
      box.setAttribute("role", "dialog");
      const heading = document.createElement("div");
      heading.className = "title";
      heading.textContent = title;
      const text = document.createElement("div");
      text.className = "detail";
      text.textContent = detail;
      box.append(heading, text);
      const finish = (value) => {
        if (current?.host === host) close();
        resolve(value);
      };
      for (const [value, label, primary] of buttons) {
        const button = document.createElement("button");
        button.type = "button";
        button.textContent = label;
        if (primary) button.className = "primary";
        button.addEventListener("click", (event) => {
          if (event.isTrusted) finish(value);
        });
        box.append(button);
      }
      root.append(style, box);
      current = { host, finish };
      (document.body ?? document.documentElement).append(host);
    });

  const failed = async (answer) => {
    const next = await choose("パスキーを使えなかった", answer?.message ?? "Password Manager アプリを開いて、ロックを解除する", [
      ["fallback", "Chrome やほかの方法で続ける"],
      ["cancel", "閉じる"],
    ]);
    return next === "fallback" ? { fallback: true } : { error: answer?.errorName ?? "NotAllowedError", message: answer?.message };
  };

  const getPasskey = async (request) => {
    const list = await send({ kind: "passkeyList", passkey: request });
    if (list?.status !== "ok" || !list.passkeys?.length) return { fallback: true };
    const choice = await choose(
      `${location.hostname} にパスキーでサインイン`,
      "Password Manager に保存したパスキーを使う",
      [
        ...list.passkeys.map((item, index) => [item.itemID, `${item.title}（${item.userName}）`, index === 0]),
        ["fallback", "Chrome やほかの方法で続ける"],
        ["cancel", "やめる"],
      ],
    );
    if (choice === "fallback") return { fallback: true };
    if (choice === "cancel") return { error: "NotAllowedError" };
    const answer = await send({ kind: "passkeyGet", itemID: choice, passkey: request });
    if (answer?.status === "ok" && answer.passkeyCredential) return { credential: answer.passkeyCredential };
    return failed(answer);
  };

  const createPasskey = async (request) => {
    const who = request.userName || request.userDisplayName || "このアカウント";
    const choice = await choose(
      `${location.hostname} のパスキーを作る`,
      `${who} のパスキーを Password Manager の保管庫に保存する`,
      [
        ["save", "Password Manager に保存する", true],
        ["fallback", "Chrome やほかの方法で作る"],
        ["cancel", "やめる"],
      ],
    );
    if (choice === "fallback") return { fallback: true };
    if (choice === "cancel") return { error: "NotAllowedError" };
    const answer = await send({ kind: "passkeyCreate", passkey: request });
    if (answer?.status === "ok" && answer.passkeyCredential) return { credential: answer.passkeyCredential };
    if (answer?.errorName === "InvalidStateError") return { error: "InvalidStateError", message: answer.message };
    return failed(answer);
  };

  window.addEventListener("message", async (event) => {
    if (event.source !== window || event.origin !== location.origin) return;
    const data = event.data;
    if (data?.[TAG] !== "request" || typeof data.id !== "string") return;
    if (data.kind === "cancel") {
      current?.finish("cancel");
      return;
    }
    if (typeof data.request !== "object" || data.request === null) return;
    let answer;
    if (data.kind === "get") answer = await getPasskey(data.request);
    else if (data.kind === "create") answer = await createPasskey(data.request);
    else return;
    window.postMessage({ [TAG]: "response", id: data.id, ...answer }, location.origin);
  });
})();
