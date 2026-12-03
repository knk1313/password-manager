import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import { fillPage } from "./fill.js";

class FakeInput {
  constructor({ type = "text", name = "", id = "", autocomplete = "", hidden = false, disabled = false }) {
    Object.assign(this, { type, name, id, autocomplete, hidden, disabled, readOnly: false });
    this.stored = "";
    this.events = [];
  }
  get value() {
    return this.stored;
  }
  set value(next) {
    this.stored = next;
  }
  getBoundingClientRect() {
    return this.hidden ? { width: 0, height: 0 } : { width: 100, height: 20 };
  }
  focus() {}
  dispatchEvent(event) {
    this.events.push(event.type);
  }
}

function page(inputs, origin = "https://login.example.com") {
  globalThis.location = { origin };
  globalThis.document = { querySelectorAll: () => inputs };
  return inputs;
}

const credentials = { username: "dummy-user", password: "dummy-pass-1", oneTimeCode: "123456" };

beforeEach(() => {
  globalThis.HTMLInputElement = FakeInput;
  globalThis.getComputedStyle = () => ({ visibility: "visible", display: "inline" });
  globalThis.Event = class {
    constructor(type) {
      this.type = type;
    }
  };
});

test("ユーザー名はパスワード欄の直前の見える文字欄に入れ、input と change を送る", () => {
  const [search, user, password] = page([
    new FakeInput({ name: "q" }),
    new FakeInput({ type: "email", name: "email" }),
    new FakeInput({ type: "password", name: "password" }),
  ]);
  const result = fillPage("https://login.example.com", credentials);
  assert.deepEqual(result.filled, ["username", "password"]);
  assert.equal(search.value, "");
  assert.equal(user.value, "dummy-user");
  assert.equal(password.value, "dummy-pass-1");
  assert.deepEqual(password.events, ["input", "change"]);
});

test("隠れた欄と無効な欄には入れない", () => {
  const [hiddenUser, user, hiddenPassword, password] = page([
    new FakeInput({ name: "user", hidden: true }),
    new FakeInput({ name: "login" }),
    new FakeInput({ type: "password", disabled: true }),
    new FakeInput({ type: "password" }),
  ]);
  fillPage("https://login.example.com", credentials);
  assert.equal(hiddenUser.value, "");
  assert.equal(user.value, "dummy-user");
  assert.equal(hiddenPassword.value, "");
  assert.equal(password.value, "dummy-pass-1");
});

test("ページの origin が依頼したときと違えば何も入れない", () => {
  const [user, password] = page([new FakeInput({ name: "user" }), new FakeInput({ type: "password" })], "https://evil.example.net");
  const result = fillPage("https://login.example.com", credentials);
  assert.deepEqual(result, { filled: [], reason: "origin" });
  assert.equal(user.value, "");
  assert.equal(password.value, "");
});

test("ワンタイムパスワードの欄だけの画面ではコードだけを入れる", () => {
  const [code] = page([new FakeInput({ name: "otp", autocomplete: "one-time-code" })]);
  const result = fillPage("https://login.example.com", credentials);
  assert.deepEqual(result.filled, ["oneTimeCode"]);
  assert.equal(code.value, "123456");
});

test("パスワード欄がない最初の画面では、ユーザー名らしい欄に入れる", () => {
  const [search, user] = page([new FakeInput({ name: "search" }), new FakeInput({ id: "account-email" })]);
  const result = fillPage("https://login.example.com", credentials);
  assert.deepEqual(result.filled, ["username"]);
  assert.equal(search.value, "");
  assert.equal(user.value, "dummy-user");
});

test("入れる欄がなければ no-fields を返す", () => {
  page([]);
  assert.deepEqual(fillPage("https://login.example.com", credentials), { filled: [], reason: "no-fields" });
});
