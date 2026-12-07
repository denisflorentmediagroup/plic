// Copyright 2026 Denis Florent Media Group SRL
// Licensed under the Apache License, Version 2.0.

/**
 * Plic's Matrix push gateway.
 *
 * A homeserver calls it for each notification its push rules raise; it
 * passes them on to Apple, which wakes the Plic app on the device. Only the
 * room ID, the event ID and the unread count leave for Apple: whatever else
 * a homeserver includes (sender, room name, message text) is dropped here,
 * and the app fetches and decrypts the message itself.
 *
 * Spec: https://spec.matrix.org/latest/push-gateway-api/
 */

import { forgetProviderToken, providerToken, sendToAPNs } from "./apns.js";

/**
 * Plic's app IDs, the Apple environment each one's device tokens belong
 * to, and the prefix of the secrets that hold that environment's key: each
 * environment has an APNs key of its own.
 */
export const ENVIRONMENTS = {
  "im.plic.ios": { host: "https://api.push.apple.com", secrets: "APNS_PRODUCTION" },
  "im.plic.ios.dev": { host: "https://api.sandbox.push.apple.com", secrets: "APNS_SANDBOX" },
};

/** The key that signs for an environment, from the Worker's secrets. */
function keyFor(environment, env) {
  return {
    keyId: env[`${environment.secrets}_KEY_ID`],
    privateKey: env[`${environment.secrets}_PRIVATE_KEY`],
    teamId: env.APNS_TEAM_ID,
  };
}

/** A device token, as the app registers it: hexadecimal. */
const DEVICE_TOKEN = /^[0-9a-f]{64,200}$/i;

/** More devices than one person has; the rest of a larger request is refused. */
const MAX_DEVICES = 20;

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

/**
 * The notification Apple delivers: generic text for the app to replace once
 * it has decrypted the message. The badge is the app's to set: the
 * homeserver counts what it cannot read, reactions and edits in encrypted
 * rooms among them, as unread. A count update is passed on only when it
 * clears the badge, and is otherwise null: nothing to send.
 */
export function apnsRequest(notification) {
  const unread = Number.isInteger(notification.counts?.unread) ? notification.counts.unread : undefined;
  if (!notification.event_id) {
    return unread === 0 ? { priority: 5, payload: { aps: { badge: 0 } } } : null;
  }
  return {
    priority: 10,
    payload: {
      aps: {
        alert: { title: "Plic", body: "New message" },
        sound: "default",
        "mutable-content": 1,
      },
      room_id: notification.room_id,
      event_id: notification.event_id,
      ...(unread === undefined ? {} : { unread_count: unread }),
    },
  };
}

/**
 * Sends the notification to each device. Resolves to the push keys the
 * homeserver should forget: Plic's own that Apple declares gone, and any
 * that are not Plic's.
 */
export async function notify(notification, env, send = sendToAPNs) {
  const devices = notification.devices.slice(0, MAX_DEVICES);
  const request = apnsRequest(notification);
  const rejected = [];
  if (!request) return rejected;
  await Promise.all(devices.map(async (device) => {
    const environment = ENVIRONMENTS[device?.app_id];
    const pushkey = device?.pushkey;
    if (!environment || typeof pushkey !== "string" || !DEVICE_TOKEN.test(pushkey)) {
      if (typeof pushkey === "string") rejected.push(pushkey);
      return;
    }
    const key = keyFor(environment, env);
    const token = await providerToken(key);
    const result = await send({ host: environment.host, deviceToken: pushkey, topic: env.APNS_TOPIC, token, ...request });
    if (!result.ok) {
      // The reason only: no token, no room, nothing that identifies anyone.
      console.log(`APNs ${result.status} ${result.reason ?? ""} (${device.app_id})`);
      if (result.status === 403) forgetProviderToken(key.keyId);
      if (result.gone) rejected.push(pushkey);
    }
  }));
  return rejected;
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === "/health") return new Response("ok");
    if (pathname !== "/_matrix/push/v1/notify") {
      return json({ errcode: "M_UNRECOGNIZED", error: "Unrecognized request" }, 404);
    }
    if (request.method !== "POST") {
      return json({ errcode: "M_UNRECOGNIZED", error: "Use POST" }, 405);
    }
    let body;
    try {
      body = await request.json();
    } catch {
      return json({ errcode: "M_NOT_JSON", error: "The body is not JSON" }, 400);
    }
    const notification = body?.notification;
    if (!notification || !Array.isArray(notification.devices)) {
      return json({ errcode: "M_BAD_JSON", error: "No notification devices" }, 400);
    }
    return json({ rejected: await notify(notification, env) });
  },
};
