# Connect a Vroom to a native host

A product owner can share an authorized Vroom with an existing user or guest through a host-supplied relay. The host bridge keeps the product page covered while the page and host agree on its current layout. After a browser process exits, the host can reopen the last product route and repeat the handshake.

[Run the billing example](../../examples/vroom/relay/main.v) from the repository root. Use Clang on macOS.

```sh
.tools/v/v -cc gcc run examples/vroom/relay
```

```text
Billing  |  Remote access off
Billing  |  Reviewer connected
Billing  |  Release view restored
Billing  |  Reviewer disconnected
```

The example uses one synthetic principal for the owner, one for the reviewer and a private in-memory transport. It creates a replacement page, checks its route and attempts a denied send after revocation. No account, external service, public listener or invitation is created.

## Bind an approved product

Use [the public V API](../../hashish/api.v) on a single owner loop. Derive principal digests, product ID, room UUID, approved gateway, organization, account and origin from trusted configuration and the authenticated session. The peer cannot select the local socket or supply local roles. The host owns the clock, transport, sign-out notifications, roster updates and browser event loop.

- Use the product's [owner and reader permissions](../role-access.md). The relay's authorization callback takes the principal, product, room and operation. The host and page bindings take the principal, product, room and trusted origin. Check the origin and require read permission in each binding. Call the broker for every `manage` and `read` authorization. Return the grant's exclusive Unix millisecond deadline, or zero on refusal or lookup failure. A positive deadline must represent the exact subject, product, room and operation. A product role does not automatically authorize any tool.
- Pass a fixed, canonical HTTPS origin, including a non-default port when applicable. The host and page each know the origin of their own trusted peer. Bind the browser sender to the main frame or expected parent by object identity. Never trust an origin, frame flag or principal from a message body.
- Keep OAuth credentials in the [system keystore](../authentication.md). The host obtains a fresh bearer directly in its authorized connection callback. The V relay never stores one. Keep received channel tickets in the pairing call only. Never include ticket values, raw frames, access lists or credentials in telemetry, errors or prompts.
- Serialize events, including timer callbacks and transport completions. Queue new work outside callbacks. Close the bridge on grant loss or navigation outside the trusted origin. Clear the displayed content on denial. A stopped handle cannot be reactivated. An extension of an existing deadline requires a fresh binding.

## Connect the relay

Create a `VroomRelayAdapter` and call `new_vroom_relay`. Its initial `status()` is `off`. Give only the signed-in owner the switch. Keep the returned link with the authenticated transport. Each channel is private to its approved viewer.

1. `enable(identities)` checks the current local owner, a fresh `manage` grant and the device lock. Connect with `pi-server.host.v6`, bridge `pi-host`, join prefix `/_pi-roam/invite/`, channel tickets and replacement requested. The adapter must complete the authenticated upgrade before returning. Do not follow redirects. Repeated enable refreshes the current roster. A later connection gets a new generation.
2. Supply verified `VroomRelayIdentity` rows mapping a registered user's or guest admission's subject to a local principal digest. `report(users, admissions)` receives sorted, deduplicated subjects with current read permission. The owner is omitted. Return success only once the configured service acknowledges the entire list. A conflicting identity, failed report or more than 1,000 users or 10,000 admissions shuts down the registration.
3. Call `refresh(identities)` on membership or permission changes. Retired or reassigned identities lose their live channels before the new report is sent. Call `tick()` regularly and at access deadlines, including idle periods. It rechecks the active set, can remove expired access and returns a ping after 20 seconds of silence. Send nonempty results on the host socket. After 60 seconds of silence the link closes. Deliver version 2 ping, pong and connection-close frames through `control` and transmit nonempty replies.
4. Pass a version 2 `connection_open` to `open`. It requires a fresh UUIDv4 channel, the registered public origin and one matching Origin header, method GET, path `/chord` and a known principal. The adapter opens only a preselected local service. It receives the resolved local identity. Peer headers, hostnames and paths are never forwarded to that service. Session authority and product scope must remain attached to the local endpoint.
5. `attach` and `pair` return 101 for success. Pair over `pi-server.channel.v1` with only the supplied ticket when present. A refused ticket upgrade can retry once with a fresh bearer. An empty callback ticket means the adapter obtains that bearer. An invalid ticket, transport error, redirect or rejected bearer does not trigger a retry. Handle a rejected open as a refusal on the owner transport. Keep transports paused until both sides are accepted.
6. `forward(to_relay, bytes, binary)` sends one message. True means pause the source. Call `completed(to_relay, count)` only on trusted write completion. True means resume that source. Each direction pauses above 256 KiB outstanding and resumes at or below 64 KiB. Never retry a send whose outcome is uncertain. Call `close(code)` on either endpoint's close, and close both sockets once in `closed`.
7. `disable()` closes all channels, attempts to clear the access report and disconnects. `sign_out()` retires the whole relay. Call it before releasing the account. After a disconnection, only the owner can establish a new link. Old handles cannot affect a replacement connection.

Each relay supports 64 channels, control frames below 16 KiB, message payloads up to 32 MiB and visible ASCII tickets up to 256 bytes. The supported subject identifiers are ASCII letters, digits, periods, colons, underscores, hyphens and @, up to 128 bytes. The relay uses existing confirmed accounts and guest admissions. Issuer enrollment, invitation redemption, arbitrary HTTP forwarding and gateway provisioning remain separate work. The shipped dashboard does not turn on remote access.

## Restore a page

Create `new_vroom_host_bridge(binding, route)` and `new_vroom_page_bridge(binding)` for an authorized host and document. Exchange the exact `pi-host` envelope through their respective `receive(origin, source_matches, raw)` methods. The native host advertises `route` and `signIn`. The wire readers also validate pointer and file drag messages. They never perform file transfers or open URLs.

- Start the window with `observe`. Pass only events from the trusted browser and sign-in service. Execute the ordered effects on the bound device. A `hello` effect has a corresponding frame, which the host sends once. Use `frames` for wire data. The bridge consumes `ready` and `signedOut` exclusively from numbered page messages. Never pass untrusted input into `observe`.
- The page calls `arrive` with light, dark or system appearance. The host answers with a numbered hello and layout. Submit changes through `metrics`. At each display frame the page calls `frame(rendered)`. Pass true once content has actually appeared. Send each nonempty reply. A change during the wait restarts the two-frame count. A stale answer cannot uncover a newer document.
- Treat `covered` as the visibility decision. Send a move through `navigate(key, entry)`. The receiving page requests an authorized local navigation, then reports the actual route with `route(key, title, entry)`. Keep the destination within the approved product. Route validation checks syntax and excludes internal sign-in paths. It cannot grant permission to load a different resource.
- `leave(false)` ends the visit. Reopen it through `arrive` on restoration. `leave(true)` ends the signed-in page. On a browser crash discard the lost page, act on the returned recreation and load effects, and handshake with a new page. A second loss before a successful display falls back to user action. Saved navigation is local to the live host. Durable Vroom content remains in its original store.

The V library supplies decisions and frames. The embedder supplies the actual operating system window, page painting, secure sockets, keystore and identity callbacks. See [the verified scope and measurements](quality.md#native-host-bridge-and-relay).
