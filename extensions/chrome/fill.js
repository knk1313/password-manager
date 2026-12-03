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
