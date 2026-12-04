import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { nativeMessageFor } from "./background.js";

const TAG = "__passwordManagerPasskey";
const source = readFileSync(new URL("./passkey-page.js", import.meta.url), "utf8");
const b64url = (text) => Buffer.from(text).toString("base64url");

function page({ answer, secure = true } = {}) {
  const listeners = [];
  const sent = [];
  const calls = [];
  class CredentialsContainer {}
  CredentialsContainer.prototype.create = async function (options) {
    calls.push(["create", this, options]);
    return "native-create";
  };
  CredentialsContainer.prototype.get = async function (options) {
    calls.push(["get", this, options]);
    return "native-get";
  };
  class PublicKeyCredential {
    get id() {
      throw new TypeError("Illegal invocation");
    }
  }
  class AuthenticatorAttestationResponse {}
  class AuthenticatorAssertionResponse {}
  const window = {
    isSecureContext: secure,
    location: { origin: "https://example.com" },
    CredentialsContainer,
    PublicKeyCredential,
    AuthenticatorAttestationResponse,
    AuthenticatorAssertionResponse,
    addEventListener: (type, listener) => listeners.push(listener),
    postMessage(data, origin) {
      assert.equal(origin, "https://example.com");
      sent.push(data);
      if (data[TAG] === "request" && data.kind !== "cancel" && answer) {
        const reply = { [TAG]: "response", id: data.id, ...answer(data) };
        queueMicrotask(() => listeners.forEach((listener) => listener({ source: window, data: reply })));
      }
    },
  };
  window.globalThis = window;
  new Function("globalThis", source)(window);
  return { window, credentials: new CredentialsContainer(), sent, calls, listeners, PublicKeyCredential };
}

const creationOptions = () => ({
  publicKey: {
    rp: { id: "example.com", name: "Example" },
    user: { id: new TextEncoder().encode("dummy-user"), name: "dummy@example.com", displayName: "Dummy" },
    challenge: new Uint8Array([1, 2, 3, 250, 251, 252]).buffer,
    pubKeyCredParams: [{ type: "public-key", alg: -7 }, { type: "public-key", alg: -257 }],
    excludeCredentials: [{ type: "public-key", id: new Uint8Array([9, 9]) }],
  },
});

const attestation = {
  id: b64url("dummy-cred"),
  clientDataJSON: b64url('{"type":"webauthn.create"}'),
  authenticatorData: b64url("dummy-auth-data"),
  attestationObject: b64url("dummy-attestation"),
  publicKey: b64url("dummy-public-key"),
  publicKeyAlgorithm: -7,
  transports: ["internal", "hybrid"],
};

test("create sends a plain request and returns a credential the page can read", async () => {
  const env = page({ answer: () => ({ credential: attestation }) });
  const result = await env.credentials.create(creationOptions());
  const request = env.sent[0];
  assert.equal(request.kind, "create");
  assert.deepEqual(JSON.parse(JSON.stringify(request.request)), {
    rpID: "example.com",
    rpName: "Example",
    userID: b64url("dummy-user"),
    userName: "dummy@example.com",
    userDisplayName: "Dummy",
    challenge: "AQID-vv8",
    algorithms: [-7, -257],
    excludeCredentials: ["CQk"],
  });
  assert.ok(result instanceof env.PublicKeyCredential);
  assert.equal(result.id, attestation.id);
  assert.equal(result.type, "public-key");
  assert.equal(Buffer.from(result.rawId).toString(), "dummy-cred");
  assert.equal(Buffer.from(result.response.attestationObject).toString(), "dummy-attestation");
  assert.equal(Buffer.from(result.response.getPublicKey()).toString(), "dummy-public-key");
  assert.equal(result.response.getPublicKeyAlgorithm(), -7);
  assert.deepEqual([...result.response.getTransports()], ["internal", "hybrid"]);
  assert.deepEqual(JSON.parse(JSON.stringify(result.getClientExtensionResults())), {});
  assert.equal(result.toJSON().response.attestationObject, attestation.attestationObject);
  assert.equal(env.calls.length, 0);
});

test("get returns an assertion with signature and user handle", async () => {
  const env = page({
    answer: () => ({
      credential: {
        id: b64url("dummy-cred"),
        clientDataJSON: b64url("{}"),
        authenticatorData: b64url("auth"),
        signature: b64url("dummy-signature"),
        userHandle: b64url("dummy-user"),
      },
    }),
  });
  const result = await env.credentials.get({
    publicKey: { rpId: "example.com", challenge: new Uint8Array(16), allowCredentials: [{ type: "public-key", id: new Uint8Array([1]) }] },
  });
  assert.deepEqual(JSON.parse(JSON.stringify(env.sent[0].request)), {
    rpID: "example.com",
    challenge: "AAAAAAAAAAAAAAAAAAAAAA",
    allowCredentials: ["AQ"],
  });
  assert.equal(Buffer.from(result.response.signature).toString(), "dummy-signature");
  assert.equal(Buffer.from(result.response.userHandle).toString(), "dummy-user");
  assert.equal(result.toJSON().response.signature, b64url("dummy-signature"));
});

test("falls back to the browser for conditional, non-passkey, unreadable and declined requests", async () => {
  const env = page({ answer: () => ({ fallback: true }) });
  assert.equal(await env.credentials.get({ mediation: "conditional", publicKey: { challenge: new Uint8Array(16) } }), "native-get");
  assert.equal(await env.credentials.get({ password: true }), "native-get");
  assert.equal(await env.credentials.create({ publicKey: { challenge: "not-a-buffer", user: { id: new Uint8Array(1) } } }), "native-create");
  assert.equal(await env.credentials.create(creationOptions()), "native-create");
  assert.equal(env.sent.length, 1);
  assert.ok(env.calls.every(([, self]) => self === env.credentials));
});

test("errors from the app become DOMExceptions", async () => {
  const env = page({ answer: () => ({ error: "InvalidStateError", message: "dummy" }) });
  await assert.rejects(env.credentials.create(creationOptions()), (error) => error.name === "InvalidStateError");
  const cancelled = page({ answer: () => ({ error: "NotAllowedError" }) });
  await assert.rejects(cancelled.credentials.get({ publicKey: { challenge: new Uint8Array(16) } }), (error) => error.name === "NotAllowedError");
});

test("abort cancels the overlay and rejects", async () => {
  const env = page();
  const controller = new AbortController();
  const promise = env.credentials.get({ signal: controller.signal, publicKey: { challenge: new Uint8Array(16) } });
  controller.abort();
  await assert.rejects(promise, (error) => error.name === "AbortError");
  assert.equal(env.sent.at(-1).kind, "cancel");
  const late = { [TAG]: "response", id: env.sent[0].id, credential: attestation };
  env.listeners.forEach((listener) => listener({ source: env.window, data: late }));
});

test("does nothing outside secure contexts and ignores other windows", async () => {
  const insecure = page({ secure: false });
  assert.equal(await insecure.credentials.create(creationOptions()), "native-create");
  assert.equal(insecure.sent.length, 0);

  const env = page();
  const promise = env.credentials.get({ publicKey: { challenge: new Uint8Array(16) } });
  const id = env.sent[0].id;
  env.listeners.forEach((listener) => listener({ source: {}, data: { [TAG]: "response", id, fallback: true } }));
  env.listeners.forEach((listener) => listener({ source: env.window, data: { [TAG]: "response", id, fallback: true } }));
  assert.equal(await promise, "native-get");
});

test("background relays only top frames of this extension with the sender's origin", () => {
  const sender = { id: "ext", tab: { id: 1 }, frameId: 0, origin: "https://example.com" };
  const message = { kind: "passkeyGet", itemID: "dummy-item", passkey: { challenge: "x" }, url: "https://evil.example.net" };
  assert.deepEqual(nativeMessageFor(message, sender, "ext"), {
    kind: "passkeyGet",
    url: "https://example.com",
    itemID: "dummy-item",
    passkey: { challenge: "x" },
  });
  assert.equal(nativeMessageFor(message, { ...sender, frameId: 2 }, "ext"), null);
  assert.equal(nativeMessageFor(message, { ...sender, id: "other" }, "ext"), null);
  assert.equal(nativeMessageFor(message, { ...sender, tab: undefined }, "ext"), null);
  assert.equal(nativeMessageFor(message, { ...sender, origin: "chrome-extension://x" }, "ext"), null);
  assert.equal(nativeMessageFor({ ...message, kind: "fill" }, sender, "ext"), null);
  assert.equal(nativeMessageFor({ kind: "passkeyGet", passkey: {} }, sender, "ext"), null);
  assert.equal(nativeMessageFor({ kind: "passkeyList", passkey: {} }, sender, "ext").url, "https://example.com");
});
