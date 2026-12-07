// Copyright 2026 Denis Florent Media Group SRL
// Licensed under the Apache License, Version 2.0.
//
// Run with `node --test`.

import assert from "node:assert/strict";
import { test } from "node:test";
import { forgetProviderToken, providerToken, sendToAPNs } from "../src/apns.js";
import worker, { apnsRequest, notify } from "../src/index.js";

const decode = (part) => JSON.parse(Buffer.from(part, "base64url").toString());

async function testKey() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
  const pem = `-----BEGIN PRIVATE KEY-----\n${der.match(/.{1,64}/g).join("\n")}\n-----END PRIVATE KEY-----`;
  return { pem, publicKey: pair.publicKey };
}

const deviceToken = "a".repeat(64);

test("the provider token is an ES256 JWT that verifies with the key", async () => {
  forgetProviderToken();
  const { pem, publicKey } = await testKey();
  const token = await providerToken({ keyId: "KEY123", teamId: "TEAM45", privateKey: pem }, 1_800_000_000_000);
  const [header, claims, signature] = token.split(".");
  assert.deepEqual(decode(header), { alg: "ES256", kid: "KEY123" });
  assert.deepEqual(decode(claims), { iss: "TEAM45", iat: 1_800_000_000 });
  const valid = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, publicKey,
    Buffer.from(signature, "base64url"), new TextEncoder().encode(`${header}.${claims}`),
  );
  assert.ok(valid);
});

test("nothing but the IDs and the count reaches Apple", () => {
  const { payload, priority } = apnsRequest({
    event_id: "$event", room_id: "!room:example.org",
    sender: "@mallory:example.org", sender_display_name: "Mallory", room_name: "Secret plans",
    content: { body: "the launch codes" }, counts: { unread: 3 },
  });
  assert.equal(priority, 10);
  assert.deepEqual(payload, {
    aps: { alert: { title: "Plic", body: "New message" }, sound: "default", "mutable-content": 1 },
    room_id: "!room:example.org", event_id: "$event", unread_count: 3,
  });
  assert.ok(!JSON.stringify(payload).includes("Mallory"));
  assert.ok(!JSON.stringify(payload).includes("launch codes"));
});

test("a count update clears the badge, and is otherwise not sent", () => {
  assert.deepEqual(apnsRequest({ counts: { unread: 0 } }), { priority: 5, payload: { aps: { badge: 0 } } });
  assert.equal(apnsRequest({ counts: { unread: 1 } }), null);
  assert.equal(apnsRequest({}), null);
});

test("devices route to their environment, signed with its key, and gone or foreign ones are rejected", async () => {
  forgetProviderToken();
  const sandbox = await testKey();
  const production = await testKey();
  const env = {
    APNS_TEAM_ID: "T", APNS_TOPIC: "im.plic",
    APNS_SANDBOX_KEY_ID: "SANDBOX", APNS_SANDBOX_PRIVATE_KEY: sandbox.pem,
    APNS_PRODUCTION_KEY_ID: "PRODUCTION", APNS_PRODUCTION_PRIVATE_KEY: production.pem,
  };
  const sent = [];
  const send = async (request) => {
    sent.push(request);
    return request.deviceToken.startsWith("b") ? { ok: false, status: 410, gone: true } : { ok: true };
  };
  const rejected = await notify({
    event_id: "$e", room_id: "!r", counts: { unread: 1 },
    devices: [
      { app_id: "im.plic.ios", pushkey: deviceToken },
      { app_id: "im.plic.ios.dev", pushkey: "b".repeat(64) },
      { app_id: "io.element.elementx", pushkey: "c".repeat(64) },
      { app_id: "im.plic.ios", pushkey: "not a token" },
    ],
  }, env, send);
  // Sent concurrently: in either order.
  assert.deepEqual(
    sent.map((r) => [r.host, decode(r.token.split(".")[0]).kid]).sort(),
    [["https://api.push.apple.com", "PRODUCTION"], ["https://api.sandbox.push.apple.com", "SANDBOX"]],
  );
  assert.deepEqual(rejected.sort(), ["b".repeat(64), "c".repeat(64), "not a token"].sort());
});

test("APNs is called with the provider token and the app's topic", async () => {
  let seen;
  const fetchImpl = async (url, init) => {
    seen = { url, init };
    return new Response(JSON.stringify({ reason: "Unregistered" }), { status: 410 });
  };
  const result = await sendToAPNs({
    host: "https://api.sandbox.push.apple.com", deviceToken, topic: "im.plic",
    token: "jwt", priority: 10, payload: { aps: {} }, fetchImpl,
  });
  assert.equal(seen.url, `https://api.sandbox.push.apple.com/3/device/${deviceToken}`);
  assert.equal(seen.init.headers.authorization, "bearer jwt");
  assert.equal(seen.init.headers["apns-topic"], "im.plic");
  assert.deepEqual(result, { ok: false, status: 410, reason: "Unregistered", gone: true });
});

test("the endpoint answers the push gateway API and nothing else", async () => {
  const notFound = await worker.fetch(new Request("https://push.example/other"), {});
  assert.equal(notFound.status, 404);
  const notJSON = await worker.fetch(new Request("https://push.example/_matrix/push/v1/notify", { method: "POST", body: "{" }), {});
  assert.equal((await notJSON.json()).errcode, "M_NOT_JSON");
  const health = await worker.fetch(new Request("https://push.example/health"), {});
  assert.equal(await health.text(), "ok");
});
