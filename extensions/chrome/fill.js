export function fillPage(expectedOrigin, credentials) {
  if (location.origin !== expectedOrigin) {
    return { filled: [], reason: "origin" };
  }
  const isVisible = (input) => {
    if (input.disabled || input.readOnly) return false;
    const box = input.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) return false;
    const style = getComputedStyle(input);
    return style.visibility !== "hidden" && style.display !== "none";
  };
  const inputs = Array.from(document.querySelectorAll("input")).filter(isVisible);
  const isCodeField = (input) =>
    input.autocomplete === "one-time-code" || /otp|totp|one.?time|2fa|mfa|verification/i.test(`${input.name} ${input.id}`);
  const textTypes = ["text", "email", "tel", ""];
  const textInputs = inputs.filter((input) => textTypes.includes(input.type) && !isCodeField(input));
  const passwordInput = inputs.find((input) => input.type === "password");
  const codeInput = inputs.find((input) => input.type !== "password" && isCodeField(input));

  let usernameInput = null;
  if (passwordInput) {
    const before = textInputs.filter((input) => inputs.indexOf(input) < inputs.indexOf(passwordInput));
    usernameInput = before.length > 0 ? before[before.length - 1] : null;
  } else if (!codeInput) {
    usernameInput =
      textInputs.find((input) => /user|mail|login|account|id/i.test(`${input.name} ${input.id} ${input.autocomplete}`)) ??
      textInputs[0] ??
      null;
  }

  const setValue = (input, value) => {
    if (!input || !value) return false;
    input.focus();
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
    setter.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  };

  const filled = [];
  if (setValue(usernameInput, credentials.username)) filled.push("username");
  if (setValue(passwordInput, credentials.password)) filled.push("password");
  if (setValue(codeInput, credentials.oneTimeCode)) filled.push("oneTimeCode");
  return { filled, reason: filled.length > 0 ? null : "no-fields" };
}

export function readLogin(expectedOrigin) {
  if (location.origin !== expectedOrigin) {
    return { username: "", password: "", reason: "origin" };
  }
  const isVisible = (input) => {
    if (input.disabled) return false;
    const box = input.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) return false;
    const style = getComputedStyle(input);
    return style.visibility !== "hidden" && style.display !== "none";
  };
  const inputs = Array.from(document.querySelectorAll("input")).filter(isVisible);
  const passwordInput = inputs.find((input) => input.type === "password" && input.value);
  if (!passwordInput) {
    return { username: "", password: "", reason: "no-password" };
  }
  const textTypes = ["text", "email", "tel", ""];
  const before = inputs.filter(
    (input) => textTypes.includes(input.type) && input.value && inputs.indexOf(input) < inputs.indexOf(passwordInput)
  );
  const username = before.length > 0 ? before[before.length - 1].value : "";
  return { username: username.trim(), password: passwordInput.value, reason: null };
}

export function fillNewPassword(expectedOrigin, password, dryRun) {
  if (location.origin !== expectedOrigin) {
    return { filled: 0, username: "", reason: "origin" };
  }
  const isVisible = (input) => {
    if (input.disabled || input.readOnly) return false;
    const box = input.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) return false;
    const style = getComputedStyle(input);
    return style.visibility !== "hidden" && style.display !== "none";
  };
  const inputs = Array.from(document.querySelectorAll("input")).filter(isVisible);
  const passwords = inputs.filter((input) => input.type === "password");
  const marked = passwords.filter((input) => input.autocomplete === "new-password");
  const targets = marked.length > 0 ? marked : passwords;
  if (targets.length === 0) {
    return { filled: 0, username: "", reason: "no-fields" };
  }
  const textTypes = ["text", "email", "tel", ""];
  const before = inputs.filter(
    (input) => textTypes.includes(input.type) && input.value && inputs.indexOf(input) < inputs.indexOf(targets[0])
  );
  const username = before.length > 0 ? before[before.length - 1].value.trim() : "";
  if (dryRun) {
    const field = targets[0];
    const rules = field.getAttribute?.("passwordrules") ?? "";
    return { filled: 0, username, reason: null, rules, minLength: field.minLength ?? -1, maxLength: field.maxLength ?? -1 };
  }
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
  for (const input of targets) {
    input.focus();
    setter.call(input, password);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  }
  return { filled: targets.length, username, reason: null };
}

export function generatePassword(length = 24) {
  const groups = ["abcdefghijkmnopqrstuvwxyz", "ABCDEFGHJKLMNPQRSTUVWXYZ", "23456789", "-_.!@#%+=?"];
  const all = groups.join("");
  const pick = (alphabet) => {
    const limit = 256 - (256 % alphabet.length);
    const byte = new Uint8Array(1);
    for (;;) {
      crypto.getRandomValues(byte);
      if (byte[0] < limit) return alphabet[byte[0] % alphabet.length];
    }
  };
  for (;;) {
    const chars = Array.from({ length }, () => pick(all));
    if (groups.every((group) => chars.some((char) => group.includes(char)))) {
      return chars.join("");
    }
  }
}

export function fillForm(expectedOrigin, fields) {
  if (location.origin !== expectedOrigin) {
    return { filled: [], reason: "origin" };
  }
  const skipped = ["hidden", "password", "checkbox", "radio", "submit", "button", "file", "image", "reset"];
  const isVisible = (element) => {
    if (element.disabled || element.readOnly) return false;
    if (element.tagName !== "SELECT" && skipped.includes(element.type)) return false;
    const box = element.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) return false;
    const style = getComputedStyle(element);
    return style.visibility !== "hidden" && style.display !== "none";
  };
  const guesses = [
    ["cc-number", /card.?num|cc.?num|cardnumber|acct.?num|カード番号/i],
    ["cc-name", /card.?holder|cc.?name|name.?on.?card|holder.?name|名義/i],
    ["cc-exp-month", /(exp|cc).*(month|mm)|有効期限.*月/i],
    ["cc-exp-year", /(exp|cc).*(year|yy)|有効期限.*年/i],
    ["cc-exp", /expir|cc.?exp|card.?exp|有効期限/i],
    ["cc-csc", /cvc|cvv|csc|security.?code|card.?code|セキュリティ/i],
    ["email", /e.?mail|メール/i],
    ["tel", /phone|^tel|mobile|電話/i],
    ["postal-code", /zip|postal|post.?code|郵便/i],
    ["address-level1", /state|province|prefecture|都道府県/i],
    ["address-level2", /city|town|市区町村/i],
    ["address-line2", /address.?(line)?.?2|addr.?2|building|apartment|建物/i],
    ["address-line1", /address.?(line)?.?1|addr.?1|street|番地|address/i],
    ["family-name", /last.?name|family.?name|surname|lname|姓/i],
    ["given-name", /first.?name|given.?name|fname/i],
    ["name", /^(full.?)?name$|氏名/i],
  ];
  const tokenFor = (element) => {
    const declared = (element.autocomplete || "").trim().toLowerCase().split(/\s+/).pop();
    if (declared && declared !== "on" && declared !== "off") return declared;
    const texts = [element.name, element.id].filter(Boolean);
    const guess = guesses.find(([, pattern]) => texts.some((text) => pattern.test(text)));
    if (guess) return guess[0];
    if (element.type === "email") return "email";
    if (element.type === "tel") return "tel";
    return null;
  };
  const valueFor = (token) => {
    if (fields[token]) return fields[token];
    if (token === "street-address" || token === "address") {
      return [fields["address-line1"], fields["address-line2"]].filter(Boolean).join(" ");
    }
    if (token === "cc-given-name" || token === "cc-family-name") return fields["cc-name"];
    return "";
  };
  const setInput = (input, value) => {
    input.focus();
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
    setter.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  };
  const setSelect = (select, value) => {
    const wanted = String(value).trim();
    const same = (text) => {
      const candidate = String(text ?? "").trim();
      if (!candidate) return false;
      if (candidate === wanted) return true;
      if (/^\d+$/.test(candidate) && /^\d+$/.test(wanted)) {
        return Number(candidate) === Number(wanted) || (wanted.length === 4 && candidate === wanted.slice(2));
      }
      return false;
    };
    const option = Array.from(select.options).find((item) => same(item.value) || same(item.text));
    if (!option) return false;
    select.value = option.value;
    select.dispatchEvent(new Event("input", { bubbles: true }));
    select.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  };
  const elements = Array.from(document.querySelectorAll("input, select")).filter(isVisible);
  const filled = [];
  for (const element of elements) {
    const token = tokenFor(element);
    const value = token ? valueFor(token) : "";
    if (!value) continue;
    const done = element.tagName === "SELECT" ? setSelect(element, value) : setInput(element, value);
    if (done) filled.push(token);
  }
  return { filled, reason: filled.length > 0 ? null : "no-fields" };
}
