(() => {
  const TAG = "__passwordManagerPasskey";
  const scope = globalThis;
  const container = scope.CredentialsContainer?.prototype;
  if (!container || !scope.isSecureContext || container[TAG]) return;
  const originalCreate = container.create;
  const originalGet = container.get;
  const pending = new Map();

  const toBytes = (source) => {
    if (source instanceof ArrayBuffer) return new Uint8Array(source);
    if (ArrayBuffer.isView(source)) return new Uint8Array(source.buffer, source.byteOffset, source.byteLength);
    throw new TypeError("not a BufferSource");
  };
  const encode = (source) => {
    let text = "";
    for (const byte of toBytes(source)) text += String.fromCharCode(byte);
    return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  };
  const decode = (text) => {
    const base = text.replace(/-/g, "+").replace(/_/g, "/");
    const binary = atob(base + "===".slice((base.length + 3) % 4));
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
    return bytes.buffer;
  };

  const creationRequest = (options) => ({
    rpID: options.rp?.id,
    rpName: options.rp?.name,
    userID: encode(options.user.id),
    userName: options.user?.name,
    userDisplayName: options.user?.displayName,
    challenge: encode(options.challenge),
    algorithms: (options.pubKeyCredParams ?? []).map((param) => param.alg),
    excludeCredentials: (options.excludeCredentials ?? []).map((item) => encode(item.id)),
  });
  const assertionRequest = (options) => ({
    rpID: options.rpId,
    challenge: encode(options.challenge),
    allowCredentials: (options.allowCredentials ?? []).map((item) => encode(item.id)),
  });

  const define = (target, values) => {
    for (const [key, value] of Object.entries(values)) {
      Object.defineProperty(target, key, { value, enumerable: true, configurable: true });
    }
    return target;
  };
  const make = (proto) => Object.create(proto ?? Object.prototype);

  const credential = (json, kind) => {
    const created = kind === "create";
    const clientDataJSON = decode(json.clientDataJSON);
    const authenticatorData = decode(json.authenticatorData);
    const response = created
      ? define(make(scope.AuthenticatorAttestationResponse?.prototype), {
          clientDataJSON,
          attestationObject: decode(json.attestationObject),
          getTransports: () => [...(json.transports ?? [])],
          getAuthenticatorData: () => authenticatorData,
          getPublicKey: () => decode(json.publicKey),
          getPublicKeyAlgorithm: () => json.publicKeyAlgorithm,
        })
      : define(make(scope.AuthenticatorAssertionResponse?.prototype), {
          clientDataJSON,
          authenticatorData,
          signature: decode(json.signature),
          userHandle: json.userHandle ? decode(json.userHandle) : null,
        });
    const responseJSON = created
      ? {
          clientDataJSON: json.clientDataJSON,
          attestationObject: json.attestationObject,
          authenticatorData: json.authenticatorData,
          transports: [...(json.transports ?? [])],
          publicKey: json.publicKey,
          publicKeyAlgorithm: json.publicKeyAlgorithm,
        }
      : {
          clientDataJSON: json.clientDataJSON,
          authenticatorData: json.authenticatorData,
          signature: json.signature,
          userHandle: json.userHandle ?? undefined,
        };
    return define(make(scope.PublicKeyCredential?.prototype), {
      id: json.id,
      rawId: decode(json.id),
      type: "public-key",
      authenticatorAttachment: "platform",
      response,
      getClientExtensionResults: () => ({}),
      toJSON: () => ({
        id: json.id,
        rawId: json.id,
        type: "public-key",
        authenticatorAttachment: "platform",
        clientExtensionResults: {},
        response: responseJSON,
      }),
    });
  };

  scope.addEventListener("message", (event) => {
    if (event.source !== scope || event.data?.[TAG] !== "response") return;
    const resolve = pending.get(event.data.id);
    if (!resolve) return;
    pending.delete(event.data.id);
    resolve(event.data);
  });

  const ask = (kind, request, signal) =>
    new Promise((resolve, reject) => {
      if (signal?.aborted) {
        reject(new DOMException("aborted", "AbortError"));
        return;
      }
      const id = crypto.randomUUID();
      pending.set(id, resolve);
      signal?.addEventListener("abort", () => {
        if (!pending.delete(id)) return;
        scope.postMessage({ [TAG]: "request", id, kind: "cancel" }, scope.location.origin);
        reject(new DOMException("aborted", "AbortError"));
      });
      scope.postMessage({ [TAG]: "request", id, kind, request }, scope.location.origin);
    });

  const wrap = (kind, original, toRequest) =>
    async function (options) {
      const publicKey = options?.publicKey;
      if (!publicKey || options.mediation === "conditional") return original.call(this, options);
      let request;
      try {
        request = toRequest(publicKey);
      } catch {
        return original.call(this, options);
      }
      const answer = await ask(kind, request, options.signal);
      if (answer.fallback) return original.call(this, options);
      if (answer.credential) return credential(answer.credential, kind);
      throw new DOMException(answer.message ?? "パスキーを使わなかった", answer.error ?? "NotAllowedError");
    };

  Object.defineProperty(container, TAG, { value: true });
  container.create = wrap("create", originalCreate, creationRequest);
  container.get = wrap("get", originalGet, assertionRequest);
})();
