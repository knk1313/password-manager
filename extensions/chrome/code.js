export function needsCodeCopy(credentials, outcome) {
  return Boolean(credentials?.oneTimeCode) && Array.isArray(outcome?.filled) && outcome.filled.length > 0 && !outcome.filled.includes("oneTimeCode");
}

export async function copyCodeAfterFill(send, url, itemID, credentials, outcome) {
  if (!needsCodeCopy(credentials, outcome)) return null;
  const response = await send({ kind: "copyCode", url, itemID }).catch(() => null);
  return response?.status === "ok" ? response.message : null;
}
