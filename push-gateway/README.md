# Plic push gateway

The Matrix push gateway for Plic on iPhone and iPad, as a Cloudflare Worker.
A homeserver calls it for each notification; it passes them on to Apple's
push service, which wakes Plic on the device.

Only the room ID, the event ID and the unread count leave for Apple. A
homeserver may include the sender, the room name or the message itself; the
gateway drops them. Plic fetches and decrypts the message on the device.

## App IDs

| App ID            | Apple environment | Used by            |
|-------------------|-------------------|--------------------|
| `im.plic.ios`     | production        | App Store builds   |
| `im.plic.ios.dev` | sandbox           | Development builds |

Any other app ID's push keys are returned as rejected, so the homeserver
drops them.

## Deploying

```sh
npm test                                   # node --test, no dependencies
npx wrangler secret put APNS_KEY_ID        # the .p8 key's ID
npx wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXXXXXXXX.p8
npx wrangler deploy
```

The key is an APNs authentication key from the Apple Developer account
(Certificates, Identifiers & Profiles › Keys, with Apple Push Notifications
service enabled). It never goes into the repository.

The Worker logs APNs failures with their status and reason only: no device
token, room or event.
