import assert from "node:assert/strict";
import { test } from "node:test";
import { generateWithRules, parsePasswordRules, passwordLength } from "./rules.js";

test("Apple の書き方の決まりを読む", () => {
  const rules = parsePasswordRules("minlength: 8; maxlength: 16; required: lower; required: upper; required: digit; allowed: [-_.]; max-consecutive: 2;");
  assert.equal(rules.minLength, 8);
  assert.equal(rules.maxLength, 16);
  assert.equal(rules.maxConsecutive, 2);
  assert.equal(rules.required.length, 3);
  assert.deepEqual(rules.allowed, ["-_."]);
});

test("required の中のクラスは、どれか1文字あればよい", () => {
  const rules = parsePasswordRules("required: upper, [!#]");
  assert.equal(rules.required.length, 1);
  assert.ok(rules.required[0].includes("A"));
  assert.ok(rules.required[0].includes("!"));
});

test("角かっこの中の ] と ; を読む", () => {
  const rules = parsePasswordRules("allowed: [-;]]; required: digit");
  assert.deepEqual(rules.allowed, ["-;]"]);
  assert.equal(rules.required.length, 1);
});

test("読めない決まりは無効にして、ふだんの作り方に戻す", () => {
  const rules = parsePasswordRules("required: emoji; minlength: 10");
  assert.equal(rules.invalid, true);
  const password = generateWithRules(rules);
  assert.equal(password.length, 24);
});

test("決まりどおりの長さと文字で作る", () => {
  const rules = parsePasswordRules("minlength: 8; maxlength: 12; required: lower; required: digit; allowed: [_]; max-consecutive: 1");
  for (let i = 0; i < 300; i += 1) {
    const password = generateWithRules(rules);
    assert.equal(password.length, 12);
    assert.match(password, /^[a-z0-9_]+$/);
    assert.match(password, /[a-z]/);
    assert.match(password, /[0-9]/);
    assert.doesNotMatch(password, /(.)\1/);
  }
});

test("数字だけの決まりなら数字だけで作る", () => {
  const password = generateWithRules(parsePasswordRules("required: digit; maxlength: 6"));
  assert.match(password, /^[0-9]{6}$/);
});

test("欄の maxlength と minlength も守る", () => {
  assert.equal(passwordLength(parsePasswordRules(""), { maxLength: 16, minLength: -1 }).length, 16);
  assert.equal(passwordLength(parsePasswordRules("minlength: 30"), { maxLength: -1 }).length, 30);
  assert.equal(generateWithRules(parsePasswordRules(""), { maxLength: 10 }).length, 10);
});

test("合うパスワードが作れない決まりは断る", () => {
  assert.throws(() => generateWithRules(parsePasswordRules("minlength: 20; maxlength: 10")));
  assert.throws(() => generateWithRules(parsePasswordRules("required: lower; required: upper; required: digit; maxlength: 2")));
});
