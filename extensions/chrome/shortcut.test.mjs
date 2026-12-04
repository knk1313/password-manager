import assert from "node:assert/strict";
import { test } from "node:test";
import { fillActiveTab, onFillCommand, pickLogin } from "./background.js";

function fakeChrome({ url = "https://dummy.example.com/login", items, fill, filled = 1 } = {}) {
  const sent = [];
  const scripts = [];
  let popups = 0;
  return {
    sent,
    scripts,
    get popups() {
      return popups;
    },
    tabs: { query: async () => [{ id: 7, url }] },
    runtime: {
      sendNativeMessage: async (host, message) => {
        sent.push([host, message]);
        if (message.kind === "list") return items ?? { status: "ok", items: [{ id: "dummy-id", title: "Dummy" }] };
        return fill ?? { status: "ok", credentials: { username: "dummy-user", password: "dummy-pass" } };
      },
    },
    scripting: {
      executeScript: async (options) => {
        scripts.push(options);
        return [{ result: { filled: Array(filled).fill("x") } }];
      },
    },
    action: {
      openPopup: async () => {
        popups += 1;
      },
    },
  };
}

test("fills the only matching login without opening the popup", async () => {
  const api = fakeChrome();
  assert.equal(await onFillCommand(api), "filled");
  assert.deepEqual(
    api.sent.map(([, message]) => message.kind),
    ["list", "fill"],
  );
  assert.equal(api.sent[1][1].itemID, "dummy-id");
  assert.deepEqual(api.scripts[0].target, { tabId: 7, frameIds: [0] });
  assert.equal(api.scripts[0].args[0], "https://dummy.example.com");
  assert.equal(api.popups, 0);
});

test("opens the popup when there is a choice, nothing, or the app is locked", async () => {
  const two = fakeChrome({ items: { status: "ok", items: [{ id: "a" }, { id: "b" }] } });
  assert.equal(await onFillCommand(two), "choose");
  assert.equal(two.popups, 1);
  assert.equal(two.sent.length, 1);

  const none = fakeChrome({ items: { status: "ok", items: [] } });
  assert.equal(await onFillCommand(none), "none");
  assert.equal(none.popups, 1);

  const locked = fakeChrome({ items: { status: "locked" } });
  assert.equal(await onFillCommand(locked), "locked");
  assert.equal(locked.popups, 1);

  const noField = fakeChrome({ filled: 0 });
  assert.equal(await onFillCommand(noField), "nofield");
  assert.equal(noField.popups, 1);
});

test("skips pages that are not web pages and sign-in-with items", async () => {
  const api = fakeChrome({ url: "chrome://settings" });
  assert.equal(await fillActiveTab(api), "page");
  assert.equal(api.sent.length, 0);
  assert.equal(pickLogin([{ id: "a", signInWith: "Google" }]), null);
  assert.equal(pickLogin([{ id: "a" }, { id: "b", signInWith: "Google" }]), null);
  assert.deepEqual(pickLogin([{ id: "a" }]), { id: "a" });
});
