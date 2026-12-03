import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import { fillForm, fillNewPassword, fillPage, generatePassword, readLogin } from "./fill.js";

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

function typed(input, value) {
  input.value = value;
  return input;
}

test("保存するときは、入力済みのパスワードと直前のユーザー名を読む", () => {
  page([
    typed(new FakeInput({ name: "q" }), "dummy-search"),
    typed(new FakeInput({ type: "email", name: "email" }), " dummy-user@example.com "),
    typed(new FakeInput({ type: "password" }), "dummy-pass-typed"),
  ]);
  assert.deepEqual(readLogin("https://login.example.com"), {
    username: "dummy-user@example.com",
    password: "dummy-pass-typed",
    reason: null,
  });
});

test("パスワードが空なら保存するものがない", () => {
  page([typed(new FakeInput({ name: "user" }), "dummy-user"), new FakeInput({ type: "password" })]);
  assert.equal(readLogin("https://login.example.com").reason, "no-password");
});

test("隠れたパスワード欄や別の origin からは読まない", () => {
  page([typed(new FakeInput({ type: "password", hidden: true }), "dummy-hidden")]);
  assert.equal(readLogin("https://login.example.com").reason, "no-password");
  page([typed(new FakeInput({ type: "password" }), "dummy-pass")], "https://evil.example.net");
  assert.deepEqual(readLogin("https://login.example.com"), { username: "", password: "", reason: "origin" });
});

test("新しいパスワードは new-password の欄すべてに入れ、今のパスワード欄は残す", () => {
  const [user, current, next, again] = page([
    typed(new FakeInput({ name: "user" }), "dummy-user"),
    typed(new FakeInput({ type: "password", autocomplete: "current-password" }), "dummy-old"),
    new FakeInput({ type: "password", autocomplete: "new-password" }),
    new FakeInput({ type: "password", autocomplete: "new-password" }),
  ]);
  const result = fillNewPassword("https://login.example.com", "dummy-new-pass", false);
  assert.deepEqual(result, { filled: 2, username: "dummy-user", reason: null });
  assert.equal(user.value, "dummy-user");
  assert.equal(current.value, "dummy-old");
  assert.equal(next.value, "dummy-new-pass");
  assert.equal(again.value, "dummy-new-pass");
});

test("印のない登録画面ではパスワード欄すべてに入れ、試すだけなら何も入れない", () => {
  const [, password, confirm] = page([
    typed(new FakeInput({ type: "email" }), "dummy-user@example.com"),
    new FakeInput({ type: "password" }),
    new FakeInput({ type: "password" }),
  ]);
  assert.deepEqual(fillNewPassword("https://login.example.com", "dummy-new-pass", true), {
    filled: 0,
    username: "dummy-user@example.com",
    reason: null,
    rules: "",
    minLength: -1,
    maxLength: -1,
  });
  assert.equal(password.value, "");
  assert.equal(fillNewPassword("https://login.example.com", "dummy-new-pass", false).filled, 2);
  assert.equal(confirm.value, "dummy-new-pass");
});

test("試すときは、パスワード欄の passwordrules と長さの上限を返す", () => {
  const field = new FakeInput({ type: "password", autocomplete: "new-password" });
  field.maxLength = 16;
  field.minLength = 8;
  field.getAttribute = (name) => (name === "passwordrules" ? "required: digit; maxlength: 12" : null);
  page([field]);
  const check = fillNewPassword("https://login.example.com", "", true);
  assert.equal(check.rules, "required: digit; maxlength: 12");
  assert.equal(check.maxLength, 16);
  assert.equal(check.minLength, 8);
});

test("新しいパスワードを入れる欄がない・origin が違うときは入れない", () => {
  page([new FakeInput({ name: "user" })]);
  assert.equal(fillNewPassword("https://login.example.com", "dummy-new-pass", false).reason, "no-fields");
  const [password] = page([new FakeInput({ type: "password" })], "https://evil.example.net");
  assert.equal(fillNewPassword("https://login.example.com", "dummy-new-pass", false).reason, "origin");
  assert.equal(password.value, "");
});

test("作るパスワードは長さどおりで、4種類の文字を必ず含み、毎回違う", () => {
  const seen = new Set();
  for (let i = 0; i < 200; i += 1) {
    const password = generatePassword(24);
    assert.equal(password.length, 24);
    assert.match(password, /[a-z]/);
    assert.match(password, /[A-Z]/);
    assert.match(password, /[0-9]/);
    assert.match(password, /[-_.!@#%+=?]/);
    seen.add(password);
  }
  assert.equal(seen.size, 200);
});

class FakeSelect {
  constructor({ name = "", id = "", autocomplete = "", options = [] }) {
    Object.assign(this, { tagName: "SELECT", name, id, autocomplete, disabled: false, readOnly: false });
    this.options = options.map(([value, text]) => ({ value, text: text ?? value }));
    this.value = "";
    this.events = [];
  }
  getBoundingClientRect() {
    return { width: 100, height: 20 };
  }
  focus() {}
  dispatchEvent(event) {
    this.events.push(event.type);
  }
}

const cardFields = {
  "cc-name": "DUMMY HOLDER",
  "cc-number": "4242424242424242",
  "cc-exp": "08/29",
  "cc-exp-month": "08",
  "cc-exp-year": "2029",
  "cc-csc": "123",
};

test("カードは autocomplete を見て入れ、月と年の選択肢も選ぶ", () => {
  const [name, number, month, year, code, password] = page(
    [
      new FakeInput({ name: "holder", autocomplete: "cc-name" }),
      new FakeInput({ name: "n", autocomplete: "billing cc-number" }),
      new FakeSelect({ name: "m", autocomplete: "cc-exp-month", options: [["", "月"], ["7"], ["8"], ["9"]] }),
      new FakeSelect({ name: "y", autocomplete: "cc-exp-year", options: [["28"], ["29"], ["30"]] }),
      new FakeInput({ name: "cvc" }),
      new FakeInput({ type: "password", name: "pin" }),
    ],
    "https://shop.example.com"
  );
  const result = fillForm("https://shop.example.com", cardFields);
  assert.deepEqual(result.filled, ["cc-name", "cc-number", "cc-exp-month", "cc-exp-year", "cc-csc"]);
  assert.equal(name.value, "DUMMY HOLDER");
  assert.equal(number.value, "4242424242424242");
  assert.equal(month.value, "8");
  assert.equal(year.value, "29");
  assert.equal(code.value, "123");
  assert.equal(password.value, "");
  assert.deepEqual(month.events, ["input", "change"]);
});

test("autocomplete がない住所欄は name や id から見当をつける", () => {
  const [email, zip, prefecture, city, line1, line2, other] = page([
    new FakeInput({ type: "email", name: "email_address" }),
    new FakeInput({ name: "zipcode" }),
    new FakeSelect({ id: "prefecture", options: [["13", "東京都"], ["14", "神奈川県"]] }),
    new FakeInput({ name: "city" }),
    new FakeInput({ name: "address1" }),
    new FakeInput({ name: "address2" }),
    new FakeInput({ name: "coupon" }),
  ]);
  const result = fillForm("https://login.example.com", {
    email: "dummy@example.com",
    "postal-code": "100-0001",
    "address-level1": "東京都",
    "address-level2": "dummy-city",
    "address-line1": "dummy-street 1-2-3",
  });
  assert.deepEqual(result.filled, ["email", "postal-code", "address-level1", "address-level2", "address-line1"]);
  assert.equal(email.value, "dummy@example.com");
  assert.equal(zip.value, "100-0001");
  assert.equal(prefecture.value, "13");
  assert.equal(city.value, "dummy-city");
  assert.equal(line1.value, "dummy-street 1-2-3");
  assert.equal(line2.value, "");
  assert.equal(other.value, "");
});

test("ページの origin が変わっていたらフォームに入れない", () => {
  const [number] = page([new FakeInput({ autocomplete: "cc-number" })], "https://evil.example.net");
  const result = fillForm("https://shop.example.com", cardFields);
  assert.deepEqual(result, { filled: [], reason: "origin" });
  assert.equal(number.value, "");
});

test("合う欄がなければ no-fields を返す", () => {
  page([new FakeInput({ name: "q" })]);
  assert.deepEqual(fillForm("https://login.example.com", cardFields), { filled: [], reason: "no-fields" });
});
