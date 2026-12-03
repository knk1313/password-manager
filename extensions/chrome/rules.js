const CLASSES = {
  upper: "ABCDEFGHJKLMNPQRSTUVWXYZ",
  lower: "abcdefghijkmnopqrstuvwxyz",
  digit: "23456789",
  special: "-~!@#$%^&*_+=`|(){}[]:;\"'<>,.?/",
};
CLASSES["ascii-printable"] = CLASSES.upper + CLASSES.lower + CLASSES.digit + CLASSES.special;
CLASSES.unicode = CLASSES["ascii-printable"];

const DEFAULT_SETS = [CLASSES.lower, CLASSES.upper, CLASSES.digit, "-_.!@#%+=?"];
const DEFAULT_LENGTH = 24;

function parseSets(value) {
  const sets = [];
  let rest = value.trim();
  while (rest.length > 0) {
    if (rest.startsWith("[")) {
      let end = -1;
      for (let i = 1; i < rest.length; i += 1) {
        if (rest[i] === "]" && /^\s*(,|$)/.test(rest.slice(i + 1))) {
          end = i;
          break;
        }
      }
      if (end < 0) throw new Error("rules");
      const chars = Array.from(new Set(rest.slice(1, end))).filter((char) => char >= " " && char <= "~" && char !== " ");
      if (chars.length > 0) sets.push(chars.join(""));
      rest = rest.slice(end + 1);
    } else {
      const match = rest.match(/^([a-z-]+)\s*/i);
      if (!match) throw new Error("rules");
      const name = match[1].toLowerCase();
      if (!(name in CLASSES)) throw new Error("rules");
      sets.push(CLASSES[name]);
      rest = rest.slice(match[0].length);
    }
    rest = rest.trim();
    if (rest.startsWith(",")) rest = rest.slice(1).trim();
  }
  return sets;
}

export function parsePasswordRules(text) {
  const rules = { required: [], allowed: [], minLength: null, maxLength: null, maxConsecutive: null };
  if (typeof text !== "string" || text.trim() === "") return rules;
  try {
    for (const part of splitRules(text)) {
      const colon = part.indexOf(":");
      if (colon < 0) continue;
      const name = part.slice(0, colon).trim().toLowerCase();
      const value = part.slice(colon + 1);
      if (name === "required") {
        const sets = parseSets(value);
        if (sets.length > 0) rules.required.push(Array.from(new Set(sets.join(""))).join(""));
      } else if (name === "allowed") {
        rules.allowed.push(...parseSets(value));
      } else if (name === "minlength" || name === "maxlength" || name === "max-consecutive") {
        const number = Number.parseInt(value.trim(), 10);
        if (!Number.isInteger(number) || number <= 0) continue;
        if (name === "minlength") rules.minLength = Math.max(rules.minLength ?? 0, number);
        if (name === "maxlength") rules.maxLength = Math.min(rules.maxLength ?? Infinity, number);
        if (name === "max-consecutive") rules.maxConsecutive = Math.min(rules.maxConsecutive ?? Infinity, number);
      }
    }
  } catch {
    return { required: [], allowed: [], minLength: null, maxLength: null, maxConsecutive: null, invalid: true };
  }
  return rules;
}

function splitRules(text) {
  const parts = [];
  let current = "";
  let inBracket = false;
  for (let i = 0; i < text.length; i += 1) {
    const char = text[i];
    if (char === "[" && !inBracket) inBracket = true;
    else if (char === "]" && inBracket && /^\s*(,|;|$)/.test(text.slice(i + 1))) inBracket = false;
    if (char === ";" && !inBracket) {
      parts.push(current);
      current = "";
    } else {
      current += char;
    }
  }
  parts.push(current);
  return parts;
}

function randomIndex(count) {
  const limit = Math.floor(0x100000000 / count) * count;
  const word = new Uint32Array(1);
  for (;;) {
    crypto.getRandomValues(word);
    if (word[0] < limit) return word[0] % count;
  }
}

export function passwordLength(rules, field = {}) {
  let min = rules.minLength ?? 0;
  let max = rules.maxLength ?? Infinity;
  if (field.minLength > 0) min = Math.max(min, field.minLength);
  if (field.maxLength > 0) max = Math.min(max, field.maxLength);
  let length = Math.min(Math.max(DEFAULT_LENGTH, min), max);
  if (!Number.isFinite(length)) length = DEFAULT_LENGTH;
  return { length, possible: min <= max };
}

export function generateWithRules(rules, field = {}) {
  const { length, possible } = passwordLength(rules, field);
  const useDefault = rules.required.length === 0 && rules.allowed.length === 0;
  const required = useDefault ? DEFAULT_SETS : rules.required;
  const alphabet = Array.from(new Set([...required, ...rules.allowed].join(""))).join("");
  if (!possible || alphabet.length === 0 || required.length > length) {
    throw new Error("このサイトの決まりに合うパスワードを作れません");
  }
  const maxRun = rules.maxConsecutive ?? Infinity;
  for (let attempt = 0; attempt < 1000; attempt += 1) {
    const chars = required.map((set) => set[randomIndex(set.length)]);
    while (chars.length < length) chars.push(alphabet[randomIndex(alphabet.length)]);
    for (let i = chars.length - 1; i > 0; i -= 1) {
      const j = randomIndex(i + 1);
      [chars[i], chars[j]] = [chars[j], chars[i]];
    }
    let run = 1;
    let ok = true;
    for (let i = 1; i < chars.length; i += 1) {
      run = chars[i] === chars[i - 1] ? run + 1 : 1;
      if (run > maxRun) {
        ok = false;
        break;
      }
    }
    if (ok) return chars.join("");
  }
  throw new Error("このサイトの決まりに合うパスワードを作れません");
}
