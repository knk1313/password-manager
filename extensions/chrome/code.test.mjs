import assert from "node:assert/strict";
import { test } from "node:test";
import { copyCodeAfterFill, needsCodeCopy } from "./code.js";
import { onFillCommand } from "./background.js";

test("コードの欄がなく、項目にコードがあるときだけコピーを頼む", () => {
  const credentials = { username: "dummy-user", password: "dummy-pass", oneTimeCode: "123456" };
  assert.equal(needsCodeCopy(credentials, { filled: ["username", "password"] }), true);
  assert.equal(needsCodeCopy(credentials, { filled: ["password", "oneTimeCode"] }), false);
  assert.equal(needsCodeCopy({ ...credentials, oneTimeCode: null }, { filled: ["password"] }), false);
  assert.equal(needsCodeCopy(credentials, { filled: [] }), false);
});

test("コピーはアプリに頼み、コード自体は送らない", async () => {
  const sent = [];
  const send = async (message) => {
    sent.push(message);
    return { status: "ok", message: "ワンタイムパスワードをコピーした（90秒で消える）" };
  };
  const credentials = { username: "dummy-user", password: "dummy-pass", oneTimeCode: "123456" };
  const message = await copyCodeAfterFill(send, "https://dummy.example.com/login", "dummy-id", credentials, { filled: ["password"] });
  assert.equal(message, "ワンタイムパスワードをコピーした（90秒で消える）");
  assert.deepEqual(sent, [{ kind: "copyCode", url: "https://dummy.example.com/login", itemID: "dummy-id" }]);
  assert.equal(await copyCodeAfterFill(async () => ({ status: "error" }), "https://dummy.example.com", "dummy-id", credentials, { filled: ["password"] }), null);
  assert.equal(await copyCodeAfterFill(async () => { throw new Error("dummy"); }, "https://dummy.example.com", "dummy-id", credentials, { filled: ["password"] }), null);
});

test("ショートカットで入れたあとも、コードをコピーに回す", async () => {
  const sent = [];
  const api = {
    tabs: { query: async () => [{ id: 7, url: "https://dummy.example.com/login" }] },
    runtime: {
      sendNativeMessage: async (host, message) => {
        sent.push(message.kind);
        if (message.kind === "list") return { status: "ok", items: [{ id: "dummy-id", title: "Dummy" }] };
        if (message.kind === "fill") return { status: "ok", credentials: { username: "dummy-user", password: "dummy-pass", oneTimeCode: "123456" } };
        return { status: "ok", message: "copied" };
      },
    },
    scripting: { executeScript: async () => [{ result: { filled: ["username", "password"] } }] },
    action: { openPopup: async () => {} },
  };
  assert.equal(await onFillCommand(api), "filled");
  assert.deepEqual(sent, ["list", "fill", "copyCode"]);
});
