// Copyright 2026 Denis Florent Media Group SRL
// Licensed under the Apache License, Version 2.0.

/**
 * Apple's push service, reached with a provider token: a JWT signed ES256
 * with the team's APNs authentication key.
 */

const encoder = new TextEncoder();

function base64url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

function pemToDer(pem) {
  const body = pem.replace(/-----(BEGIN|END) [A-Z ]+-----/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

/** The token signed with each key, by key ID. */
const cached = new Map();

/**
 * The provider token for one key, signed again every 50 minutes: Apple
 * refuses one older than an hour, and one renewed more often than every
 * 20 minutes.
 */
export async function providerToken({ keyId, privateKey, teamId }, now = Date.now()) {
  const entry = cached.get(keyId);
  if (entry && now - entry.issuedAt < 50 * 60 * 1000) return entry.token;
  const header = base64url(encoder.encode(JSON.stringify({ alg: "ES256", kid: keyId })));
  const claims = base64url(encoder.encode(JSON.stringify({
    iss: teamId,
    iat: Math.floor(now / 1000),
  })));
  const key = await crypto.subtle.importKey(
    "pkcs8", pemToDer(privateKey),
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  // WebCrypto returns the raw r‖s pair a JWT expects.
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" }, key, encoder.encode(`${header}.${claims}`),
  );
  const token = `${header}.${claims}.${base64url(new Uint8Array(signature))}`;
  cached.set(keyId, { token, issuedAt: now });
  return token;
}

/** Forgets a key's cached token after Apple refused it, or every key's. */
export function forgetProviderToken(keyId) {
  if (keyId === undefined) cached.clear();
  else cached.delete(keyId);
}

/** Reasons for which the device will never accept this app's notifications again. */
const GONE = new Set(["BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered"]);

/**
 * Sends one notification. Resolves to whether it was delivered, and
 * whether the device token is gone for good.
 */
export async function sendToAPNs({ host, deviceToken, topic, token, priority, payload, fetchImpl = fetch }) {
  const response = await fetchImpl(`${host}/3/device/${deviceToken}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${token}`,
      "apns-topic": topic,
      "apns-push-type": "alert",
      "apns-priority": String(priority),
      "apns-expiration": String(Math.floor(Date.now() / 1000) + 24 * 60 * 60),
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });
  if (response.ok) return { ok: true, status: response.status };
  const reason = (await response.json().catch(() => ({}))).reason;
  return { ok: false, status: response.status, reason, gone: response.status === 410 || GONE.has(reason) };
}
