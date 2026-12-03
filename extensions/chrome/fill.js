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
    return { filled: 0, username, reason: null };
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
