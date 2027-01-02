# External tools in a private Vroom

A private V host can discover tools on several MCP servers, search the approved tools and call one by its published name. Each call checks that the tool still has the same meaning and that its grant is current. A retired name cannot silently select a different server.

A server that offers prompts or resources without advertising tools can
connect. Vroom shows an empty tool list for that server and never sends it
a tool request. Other approved servers in the same catalog remain available.
An invalid tools declaration stops the handshake. See the [negotiation
checks](quality.md#mcp-tool-negotiation).

## Try a Billing review

Run the [offline example](../../examples/vroom/mcp-catalog/main.v) from the repository root with `v -cc gcc run examples/vroom/mcp-catalog`. Its synthetic server replaces the review tool after the first call. The second call using the original listing is refused. A fresh listing exposes the release tool.

```text
Billing  |  Review complete
Billing  |  Previous tool withdrawn
Billing  |  Release approved
```

The [two-server example](../../test/integration/mcp_catalog/main.v) also shows how to connect a replay-safe read to [private V turns](turns.md). Its [test host](../../test/integration/mcp-catalog.mjs) opens two temporary loopback listeners. Use the [test commands](quality.md#external-mcp-catalog) to run it.

Use [managed connections](#connect-a-registered-mcp-server) for an approved HTTP endpoint or installed local worker. If your host already owns a transport, supply a callback as described below.

## Run a private MCP script

Use `hashish.open_vroom_mcp_code(root, store, mode, owner, host, peers, revision)`
with a current catalog revision and a trusted `VroomCodeHost` for the same
principal. The host supplies the product and room. Each store holds one
program. See the [two-server example](../../test/integration/mcp_catalog/worker.v).

* Grant `session` and `model` for `codemode`. Grant `script` for each
  approved published tool name. The server and original tool grants must
  also remain live.
* To allow discovery, grant `script` for `pi.codemode.api` and, separately,
  `pi__things__workspace__things` for server rows. The first supports
  `await api("mcp__Billing")`. The second returns `name` and `toolsIn` for
  held servers with script-visible tools. A server ID resolves collisions.
* Submit the source under `code` with `session.submit(request, 'codemode',
  args)` and drive `session.run()`. Calls return the filtered MCP structured
  result. Discovery rechecks the listing. An ordinary tool call checks
  both grants again at the transport boundary.
* Close the session before its catalog. A reopened store requires matching
  identity, room, tool grants, route and schema fingerprints. Use a new
  server ID when replacing a registration. Never reuse a server ID for
  another endpoint.

The V interpreter supports sequential calls, awaited result fields and
fixed projections such as `.map((r) => [r.name, r.toolsIn ?? null])`.
A projection accepts at most eight named fields. This adapter allows 30
authorized MCP tools plus the two discovery operations. The private
journal limits each value to 2 KiB. Large descriptions fall back to a
name index. Complex schemas may display as `unknown`. Validation uses
the original wire schema. Other JavaScript expressions, full Things
metadata and general discovery searches remain outside this adapter.

### Wait for an approved server

Before the first refresh, reserve a specific registered server ID and
raw tool name with `hashish.open_vroom_connecting_mcp_code(root, store,
mode, owner, host, peers, server, raw)`. The host must choose both values.
The session accepts just that script tool. Show `connecting_section()`
while the first connection is pending. Run `peers.refresh()` on the
host’s worker and call `session.run()` when the attempt settles or the
earliest deadline arrives.

A `sleeping` result carries an absolute `until` time in Unix milliseconds.
The first wait lasts at most one minute. Honor an earlier script `deadline`.
Repeated polls and restarts preserve the original times. Reopen with
`write` and renegotiate the same listing before recovering a stored
intent or result. Failed connections and missing tools end the wait.
Reopening after an interrupted dispatch never retries the tool.

## Bind the host

1. Authenticate the user. Create one catalog per product, principal and access scope. Pass the principal digest and reviewed `hashish.VroomMcpServer` entries to `hashish.open_vroom_mcp`. Give each connection an immutable ID, a name, an optional alias and an `exchange` callback.
2. Resolve permissions in the host's `authorize(principal, id, raw)` callback. An empty `raw` asks whether the principal may use this server. Any other value asks about that exact tool on that server. Check the current role or owner grant on each request. Keep the allowlist in trusted host code. The example uses synthetic grants.
3. Call `refresh()` before preparing an offer. It returns an opaque `revision` and an array of `tools`. Each entry carries a public name, namespace, description, input parameters and structured output schema. Treat peer descriptions and instructions as untrusted data. Review what can be shared with a model.
4. Call `search(revision, query, limit)` to rank candidates. Select an exact name from the current offer. Call `call(revision, name, arguments)` with a JSON object encoded as a string. The reply carries `output`, `isError` and `structuredOutput`. Inspect `isError` before using the answer.
5. Route a peer's `notifications/tools/list_changed` message to `notify(id, wire)`. A refresh, search or call holds one exclusive slot. A concurrent request fails immediately. A change notification or `close()` can interrupt that slot. Closing one handle retires every copy. Use an optional `release` callback to close the connection. It runs once, after any active exchange finishes. Reconnecting requires a new catalog.

A catalog revision is local to an open handle. Reordering an identical list keeps the revision. Changes to public definitions or private routing replace it. Search and execution both relist all eligible servers to catch missed notifications. A failed listing clears the offer, including partially read pages. After a refusal, obtain a new listing and review the new offer before issuing a fresh request. A lost reply can follow an actual effect on the server. Reconcile the outcome before any retry. Only bind replay-safe operations to durable steps.

## Transport and limits

The host pins the authenticated transport, validates the server, enforces deadlines and bounds response bytes. Keep credentials in the system keystore. Endpoints, executables, headers and credentials stay outside tool arguments and model messages. Each exchange sends one JSON-RPC 2.0 message and returns its matching response, or an empty string for the initialized notification. The V client handles initialization, pagination and dispatch. It accepts protocol versions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05.

| Limit | Value |
| --- | --- |
| Registered servers | 16 |
| Pages per server | 16 |
| Listed tools including filtered entries | 256 total |
| Reply or argument bytes | 256 KiB |
| Cumulative listing replies | 1 MiB |
| Published declaration bytes | 4 MiB |
| Public name | 64 ASCII characters |

The last authorized registration with a shared label gets the unsuffixed namespace. Earlier ones add a stable suffix derived from the server ID. If two raw names normalize to one public name, both receive suffixes. A residual collision refuses the listing.

The client preserves nested schema references for discovery. Calls require object arguments, supported object schemas, text blocks and optional structured objects. The [schema checks](../../hashish/internal/durable/document_definition.v) support typed object properties, required fields, arrays, string enums and bounded values. Unsupported constraints, including references, stop execution before dispatch. The client strips peer metadata and checks for credential markers. The native host remains responsible for data classification and redaction.

This interface is for trusted native V callers. Browser configuration, reconnect subscriptions, multimedia blocks and arbitrary code execution remain outside it. The existing inbound Hashish MCP service has its own broker grants.

## Connect a registered MCP server

Use `hashish.connect_vroom_mcp` to let a trusted V host manage the transport. It returns the same private catalog used by `open_vroom_mcp`. The native host supplies the signed-in principal, product, reviewed peer definitions and a function that looks up current grant expiry times. A catalog holds one product and principal. Do not share a handle across products or users.

| Registration | How Vroom connects |
| --- | --- |
| `url: 'https://tools.example.org/mcp'` | POST to that exact URL using the bearer in the operating system's credential store. |
| `url: 'http://127.0.0.1:PORT/mcp'` and `allow_loopback: true` | Explicit local testing on an IPv4 loopback port with a disposable token. |
| `worker: 'ext.release'` and `worker_digest: 'sha256:…'` | Verify one installed image in `HASHISH_EXTENSIONS_DIR` and launch it with private standard streams. |

Register one transport per entry. The host assigns a lowercase peer ID and a visible name. Call `hashish.vroom_mcp_binding(principal, product, peer)` **at approval time**. Store that returned digest in the approved registry with the exact server and raw tool names. A changed endpoint or executable digest requires a new binding. Never obtain an approved binding from a proposed tool call. Do not place secrets in paths, arguments, environment variables or product records.

The grant callback receives `(principal, product, peer_id, binding, raw_tool)`. Return the grant's exclusive Unix expiry in seconds or zero for denial. Check the role or owner grant, the stored binding and any revocation on every lookup. An empty raw name asks for server access. Each named tool requires a separate grant. A current server grant alone cannot invoke a tool. A refusal before registration or discovery opens no connection. Access is checked again before releasing the response.

### HTTP

After authenticating the user, pass the bearer directly from a trusted sign-in callback to `hashish.store_vroom_mcp_bearer(principal, product, peer, token)`. The native host calls `hashish.forget_vroom_mcp_bearer(principal, product, peer)` on disconnect or sign-out when the credential should be retired. Close the catalog and remove the old account before changing the registered endpoint. The account name is derived from the reviewed scope. Vroom never exposes a read-back API for the token. Storage uses Secret Service on Linux, Keychain on macOS and Credential Manager on Windows. An unavailable or locked store prevents access.

An HTTP request uses the negotiated protocol version and the peer's session ID only after initialization. Each request checks the credential generation before and after I/O. Replacing even the same token retires the current connection on its next exchange. The adapter accepts one JSON object or one complete server-sent message per request and an empty 202 or 204 acknowledgement for initialization. It rejects replies whose decoded strings or keys contain the bearer or session ID. Use opaque, high-entropy values to avoid matching ordinary response text. It refuses redirects, credential challenges, expired sessions, ambiguous content types and changed session IDs. No request is automatically replayed. Reconcile any pending effect before signing in again and opening a new catalog.

### Standard input and output

Install an approved extension under an operator-controlled directory with stable ancestors. Use the exact extension name, adding `.exe` on Windows. The executable runs without arguments in its install directory with `LC_ALL=C` and, on Windows, `SystemRoot`. The host verifies the SHA-256 digest before launch. The private process group or Windows job is closed when the lease drains. A reviewed native process still has the operating system permissions of its account. Run it with the minimum permissions needed.

Each request is a single UTF-8 JSON-RPC line of up to 4 KiB including the newline. Replies accept LF and CRLF with at most 256 KiB of JSON. The adapter counts and discards diagnostics, stops after 64 KiB per exchange and rejects extra frames. The default exchange timeout is five seconds. HTTP checks the elapsed time on receipt and before accepting a response. The operating system can take longer to return from a blocked lookup or connection attempt. The host can configure 1 to 30,000 milliseconds. A failed write, malformed reply, process exit or timeout requires a fresh connection. A late response cannot complete the next request.

See the [native host fixture](../../test/integration/mcp_catalog/peers.v) and [transport tests](../../test/integration/mcp-peers.mjs). Managed connections cover reviewed native hosts. Browser sign-in for external servers, OAuth challenge negotiation, background subscriptions, automatic reconnection and interactive command entry remain separate work.
## Recover MCP file sessions

A trusted V host opens a product policy with
`hashish.open_vroom_mcp_file_policy(root, principal, product, create, grant)`.
Use `create: true` once during provisioning and `false` on every reopen.
The grant callback takes the authenticated principal, product and one of
`read`, `edit` or `policy`. Return a positive generation while access
holds and zero when denied. Issue a new generation on regrant. This
lookup must be read-only because it also runs inside a transaction.

The machine file starts enabled and the project file starts disabled.
`policy.read()!` returns the current revision. An editor can change
one switch with `policy.edit(revision, '{"projectFile":true}')!`. An
administrator passes the resolved MCP files kind from policy to
`policy.apply(revision, '{"value":{"machineFile":false},"lock":true}')!`.
Omitted switches keep their previous value. A stale revision or a
conflicting edit under a lock fails. Reapplying the same state preserves
the revision. The product store in `.hashstack/vroom-mcp-files.sqlite`
holds the switches, lock, revision and an integrity check. Keep
credentials in the operating system's store.

### Register a location

Call `hashish.connect_vroom_mcp_files(policy, peers, generation, read, expiry)`
for each authorized work location. Supply up to 16 reviewed peers.
The registration pins each local image or exact network address.
The private lease has the same grant, digest, protocol and credential
checks as [the managed transport](#connect-a-registered-mcp-server).

- `generation()` returns a positive, non-recycled location generation.
  Advance it for changes to file contents, machine identity, Settings
  ownership or sign-in. Return zero on loss of Work.
- `read(machine, project)` reads only the requested files and returns a
  `VroomMcpFileSnapshot`. The snapshot has two bounded JSON strings,
  `settings_known` and `taken`, the registered IDs already claimed in
  Settings. A URL waits for those IDs. A Settings claim wins.
- `expiry` checks both server use and the exact raw tool as in the
  [connection API](#connect-a-registered-mcp-server). File settings never
  substitute for broker approval.
- Call `withdraw()` as soon as an external file, grant or location
  changes. Committed changes through a shared policy handle notify its
  sessions automatically. Other processes revalidate the stored revision
  on access and require host notification for immediate idle teardown.

For a peer named `fake` with the reviewed worker `ext.mcp-files`,
the machine may select that registration using

```json
{"mcpServers":{"fake":{"command":"ext.mcp-files"}}}
```

A project may set `{"mcpServers":{"fake":{"enabled":false}}}` to disable
it. An entry cannot overwrite the machine transport. Only an exact peer
name and transport match is accepted. A nonempty argument list, process
environment, alternate working directory, credential, placement,
custom protocol or timeout is refused. The report contains a count of
refusals. It omits raw definitions and rejected values.

Use `refresh()!` for a fresh offer, then `search` and `call` with its
revision. A disabled location can return an empty tool list. `reload()`
retires the old offer before discovery. A broken transport requires a
fresh offer. A call interrupted after dispatch can have an unknown
outcome. Vroom never automatically repeats it. Use `close()` at teardown.

### Publish session status

Open `hashish.open_vroom_mcp_file_board(product, access)`. The trusted
host checks the product, session UUID, authenticated role and identity.
For the worker role, accept only the UUID assigned to that session.
Use a positive, non-recycled grant generation. Deny all other identities.
People and server readers use their principal digests.

Attach the authorized session with `board.attach(session, worker, runtime)!`.
After a successful discovery, call `reporter.report()!`. A read with
`board.read(session, role, identity)!` returns a missing or current
summary containing only switch state, lock and refusal count. Workers
cannot read the board. A reporter cannot supply status text or a new
destination. A board reset clears all reports. Republish from the live
worker to restore them. Release the reporter on a link drop with
`reporter.close()`. A different worker cannot keep its report alive.

See the [public host](../../test/integration/mcp_catalog/files.v),
[report tests](../../hashish/internal/mcpclient/file_session_test.v)
and [scope of the comparison](quality.md#mcp-file-recovery).

## Workspace settings

Use `open_vroom_mcp_workspace(policy, actor, path, access)` with a policy
bound to the authenticated principal and product. Resolve the active
room and its parents in the trusted host. Supply one to 32 distinct
workspace UUIDs, nearest first. Keep this path out of tool arguments.
The access callback receives the principal, product, actor, workspace
and operation (`read`, `make`, `configure` or `credential`). Return the
live role and a positive generation for an approved operation. Deny
unknown scopes. Advance the active room's read generation on changes to
identity, delegation or ancestry, then reopen the handle.

A viewer can read the effective switches. A person needs Editor or
Admin to create or update settings. An agent needs Admin for writes.
Only a person with the credential grant can change a sign-in. The
product lock takes precedence over workspace overrides. Keep the
underlying product policy in the host and use `workspace.effective()`
for a read-only worker view.

### Save an override

Mount `vroom_mcp_settings(workspace)` on the approved, signed product
page for the same root, product and principal. **Save here** copies
inherited values into the current room. Each subsequent save writes one
switch. After a refused save, reload the saved values and review the
change before trying again. The adapter checks the page grant and
revision at commit. The page store does not keep a second settings copy.

For a native editor, read `workspace.panel()` and call
`workspace.save(panel.revision, files, patch)`. Use an empty files ID
for creation or the local record ID for a change. A patch such as
`{"projectFile":false}` preserves the other switch. SQLite commits the
row before the host notifies workers on the affected path. Other
processes need host invalidation or an explicit refresh.

For a Chord script session, bind `bind_vroom_mcp_file_tools(workspace)`
to the authenticated agent. The tools are `pi__mcp__files__make`,
`pi__mcp__files__config` and `pi__mcp__files__configure`. Recovery
can repeat a read. Inspect the saved state before submitting a new
write after interruption. Unauthorized scripts receive a generic
refusal at submission. No script receives credential callbacks.

### Connect a workspace account

Create a login with `vroom_mcp_file_login(workspace, peer, machine,
use, renew)`. The machine grant callback receives the principal,
product, room, machine and reviewed registration digest. Return a
positive generation and change it on replacement or revocation.
Loopback server keys include the machine. The vault also scopes entries
to the installation, principal, product, effective files record and peer.

Read `login.status()` before `login.sign_in(revision, exchange)` or
`login.sign_out(revision)`. The native exchange callback receives the
reviewed URL and machine. Renewal also receives the refresh token.
Return an access token, optional refresh token and Unix expiry in
seconds (zero for no deadline). A thrown renewal error preserves the
current selection. An empty access token signals a definitive refusal.
Keep callbacks and results inside the trusted host.

Pass the login and its original workspace to
`connect_vroom_mcp_workspace`. A 401 can rotate the credential for a
future request. Refresh the tool list and explicitly submit any new
call. A stale list cannot replay the original call. The OS keystore
holds two slots and a selector. Activation cleans abandoned writes.
Sign-out retires both slots and retains a revision to reject old saves.

See the [host example](../../test/integration/mcp_catalog/login.v),
[signed page test](../../hashish/mcp_settings_test.v) and
[verification scope](quality.md#mcp-workspace-verification). The example
uses a local test exchange. For public OAuth clients the host can also
[run discovery and exchange in V](#authorize-an-mcp-file-server).

## Authorize an MCP file server

Use the native OAuth client for a reviewed HTTP peer in a workspace.
Run it on the approved machine. The server must support public clients,
authorization codes, S256 PKCE and dynamic client registration.

### Register the provider

Create a `VroomMcpOAuthProvider` in trusted configuration. Set
`metadata` to the protected resource metadata URL, `issuer` to the
expected issuer, and `authorization`, `registration` and `token` to their
exact endpoints. Set `scope` to the approved value. These values never
come from a tool call, an agent or the project's MCP file.

1. Compute `vroom_mcp_oauth_approval(principal, product, peer, provider)!`.
   Bind this digest to the principal, product, workspace and machine in
   the host's grant registry. Keep the worker's server and tool grants
   separate. Changing an endpoint or scope needs a new approval.
2. Open `vroom_mcp_oauth_host(workspace)!` for the current workspace and
   reuse it across peer logins. Reopen it after an effective record
   change. Its in-memory list retains up to 64 recent server challenges.
3. Create `vroom_mcp_oauth_login(host, peer, machine, provider, use)!`.
   The callback receives the principal, product, room, machine and
   approval digest. Return a positive generation only while this exact
   grant is active. Change the generation on replacement or withdrawal.

Use HTTPS. For a local development provider, enable loopback explicitly
on the peer and use the same `127.0.0.1` listener with a port for every
cleartext provider endpoint. Vroom checks a challenge against the
reviewed metadata and scope. It reads resource and issuer documents,
requires the registered endpoints and sends one exact callback URI.
An HTTP redirect does not grant authority to contact another endpoint.

### Complete a sign-in

Use the running host's `vroom_oauth_returns()` registry. Reserve the
callback on the trusted listener before opening the provider. Use
`/x/pi.auth/callback` on an admitted HTTPS origin. A local listener can
also use `/callback` with its bound loopback port. Never construct the
return address from a request header. See the [callback tests](../../hashish/internal/auth/oauth_redirect_test.v).

```v
status := login.status()!
attempt := hashish.start_vroom_mcp_oauth(login, status.revision, returns,
    redirect, cancelled)!
defer { attempt.cancel() }
open_for_signed_in_person(attempt.url)!
attempt.finish()!
```

Here `open_for_signed_in_person` is the host's private browser handoff.
Only the initiating person may see this URL. Handle the browser return
on the listener while the sign-in waits. For a pasted return, pass the
whole address to `attempt.paste(address)`. A false result leaves the
pending attempt available for its own valid return. Only one return can
win. Receipt alone does not confirm sign-in. Wait for `finish()` before
reconnecting or reporting success.

An attempt lasts five minutes. Close the cancellation channel or call
`cancel()` when the user leaves. If a provider rejects HTTPS registration,
offer an explicit new attempt with an approved local return. No fallback
starts automatically. Recheck the current revision after any refusal.

### Recover the connection

Pass the login to `connect_vroom_mcp_workspace` with the original
workspace. A later process can reopen the same provider and read the
selected credential from the system keystore. The client ID and
rotating refresh token share a credential slot. The verifier is
temporary. Keep all authorization URLs and callback data out of logs.

A 401 ends the request. If renewal succeeds, refresh the server listing
and issue a new call explicitly. An omitted replacement refresh token
preserves the current one. A definite `invalid_grant` on renewal
requires a new sign-in. A network error or ambiguous reply preserves
the last selection. To remove it, call `login.sign_out(login.status()!.revision)!`.

The [V integration fixture](../../test/integration/mcp_catalog/oauth.v)
shows the public API. The [tests and limits](quality.md#mcp-oauth-verification)
cover local providers, callback handling and process recovery.

## Respond to an MCP sign-in request

The V host can mount a private sign-in form for a single request. The
[request host](../../hashish/testing/mcp_sign_in.v) implements the Pi
`pi.mcp.sign-in` declaration in the Chord test directory. Its authentication
helpers are for fixtures only. An application must supply its own trusted
session and request adapter to the public [V API](../../hashish/api.v).

1. Register `mcp_sign_in_form()` under `mcp_sign_in_type`. Bind the worker
   to its own session. Call `ask_mcp_sign_in` with the invocation, conversation,
   tool call, server ID and reason. A trusted resolver reads the server as
   that worker, returning the session where it can be held or its readable
   place. Bound the first connection to ten seconds. Refuse a sourced
   server, an unreadable server, or any settled status other than `signIn`.
2. Freeze the session's editor audience when raising the request. Preserve
   an editor's option to decline even when the product denies server edits.
   Each response checks current membership, role and expiry under the writer.
   An agent receives only the request ID and status on raise.
3. Create one `vroom_mcp_sign_in_panel` per authenticated person, product,
   workspace, server and request. Supply a reviewed OAuth login, the literal
   listener origin, a receiver, a cancellation channel and native actions.
   The rights callback validates the entire target on each read. Change its
   generation on every replacement or revocation. The server watcher reports
   the exact URL and a new positive generation for each fresh challenge,
   including a repeated challenge with identical text. These callbacks must
   read snapshots without entering the panel or keyring.
4. Route authenticated GET and POST requests to `panel.serve` on a clean
   path. Derive the principal from SSO and reject duplicate headers, oversized
   bodies and query parameters at the listener. Forward the returned status,
   headers and body unchanged. Treat the 303 destination and POST bodies as
   private. Use a separate callback route at `/x/pi.auth/callback`. Forward
   its method, trusted origin, path and raw query to `returns.receive`. Never
   log the redirect, query, ticket or callback. Return the browser to the
   fixed clean path, without forwarding query data or a referrer.
5. Schedule `panel.advance()` after a delivered callback, upon connection
   changes and when rights finish refreshing. Serialize these events and
   retry a busy notification on the next turn. A successful exchange starts
   a reconnect. Only a confirmed connection to the original server can
   submit one automatic answer. A replacement challenge or failure ends
   automatic submission. Reconnect explicitly checks the server again.
   A recovered connection offers **Done**. A failed reply also needs an
   explicit retry.
6. Settle with `reply_sign_in` or an equivalent transaction that rechecks
   the live request and generation. Send an empty object on acceptance.
   The agent must reread connectivity even after a successful reply.
   Close the cancellation channel on removal or sign-out, then call
   `panel.close()` after any active operation returns. Release the return
   registry when its owner shuts down.

The [browser exercise](../../test/integration/mcp-sign-in.mjs) uses a private
pipe and loopback HTTP to drive the [V fixture](../../test/integration/mcp_catalog/sign_in.v).
Only the fixture supplies simulated session identity and failure controls.
See the [verification scope](quality.md#mcp-sign-in-requests).

## Edit an MCP server

A product owner registers a set of reviewed connections for one workspace and server. Call `vroom_mcp_server_settings` with the authenticated target, the private product root, the allowed choices and a live policy. A choice pairs a host peer with an HTTP address or the exact local command line and folder used to identify that installation. Register only public display values. Keep arguments free of credentials. Vroom never feeds a submitted command line into a shell or changes an installed worker's launch arguments. Two choices with the same display transport are ambiguous and fail registration.

Use `choice.key()` and `settings.provision(alias, key)` once under the creation grant. The database binds a new life and revision to the product, workspace and server. It saves the alias and the opaque registration reference. The host supplies the reviewed choices on each open. Keep them stable across restarts. A missing choice, duplicate create or corrupt row fails closed. A changed worker pin needs a new reviewed choice. Keep access tokens in the system keystore.

Create one `vroom_mcp_settings_panel` per authenticated page. Mount `panel.serve` on a private route. Derive the principal from the session and reject duplicate Origin and Content-Type headers before passing a request to V. Forward the response headers unchanged. Each form ticket lasts five minutes and authorizes one action. Reopening the page refreshes all values. The next save also follows another editor's changes to untouched fields. Conflicting edits to the same field require review. Validation precedes both writes. A successful alias survives a refused connection change. Retry selects only the pending connection.

The host owns the status, public tool descriptions and account connections. Use a positive generation for read access and rotate it on any role or governing policy change. Return zero after access ends. Bind the action callback to the exact target, life, route and revision. Check its supplied guard at the point of action. Reconnect and sign-in use host callbacks. A managed Radius account links to `/account/radius` only when that account is visible. Viewers see status and tools. Inherited editors see read-only configuration. A file-fixed connection allows alias edits.

Open a catalog with `settings.connect(expiry)`. The server and each raw tool still require current Use. A local installation additionally requires Work. A new revision invalidates old leases even if the original connection is later restored. Close superseded catalogs to release worker processes. See the [two-editor integration](../../test/integration/mcp_catalog/settings.v) and [verification limits](quality.md#mcp-server-settings).

## Recover an MCP route

Share one `VroomMcpRouteLines` across settings for a product. Changes for the same server take turns in order. Another server can proceed independently. Close the cancellation channel to remove a waiting caller. An in-flight write checks cancellation again before committing. Across processes SQLite checks the expected life and revision under its writer lock.

For a product creation that spans two stores, call `settings.prepare(alias, key)` first. Keep the returned life with the pending product entry. Call `settings.activate(life)` only after that entry is authoritative. An unfinished creation cannot connect or be updated by an ordinary edit. On restart, compare it with the product entry before activating or retiring it. The host grants `retire` separately. A request for a retired life cannot edit a replacement.

Read `settings.selection()` to capture the current life, revision and opaque registration key. Use `settings.change(request, cancel)` with the captured life and revision. Three writers have distinct authority.

| Writer | Host requirement |
| --- | --- |
| `caller` | A current editor of a directly editable server. |
| `keeper` | A registered file owner delegated by the host. Supply the observed generation and a live `file` callback. A changed generation blocks the write. |
| `source` | A delegated provider managing this server. Bind the callback to that specific provider and server. |

The host must derive writer authority and file generations from authenticated state. Never forward a browser-supplied role or trust an agent to choose the writer. An unchanged selection needs no write. A refused preflight leaves the server available. Once a change starts, the store closes the route, commits the selected registration, then records which transport the route now uses. An interruption between steps leaves it closed.

Grant `recover` to the activation service. Call `settings.recover()` for each registered server on startup. A pending creation returns false and needs the product owner's decision. Recovery settles an interrupted change from the committed registration. It cannot grant Use, restore Work or authorize a denied address. A healthy server keeps its revision. If settlement fails, the `pending` callback should enqueue the server ID and return. Use `VroomMcpRouteRecovery` with a single scheduled worker that calls `round()`. Provide a bounded delay in `pause` and an asynchronous `wake`. Keep callbacks short and avoid re-entering the same server inline. Retry failures and call `close()` on shutdown. The retry queue lives in memory. The interrupted state survives a restart.

A trusted sign-in handler for an HTTP registration calls `settings.select_bearer(request, token)` with the exact request it started from. Call `settings.sign_out(request)` to revoke that selection. The system keystore holds the bearer. SQLite records an opaque slot identifier scoped by product, workspace, server life, connection epoch and user. A move to another address or a program invalidates the previous slots, including after a move back. Use this API for new settings instead of the standalone peer sign-in API. Pre-migration HTTP rows can use their original binding until a new selection, sign-out or route change.

Vroom registers each new key slot in SQLite before writing the system keystore. The writer checks the reservation and selection, writes and reads back the key, rechecks access and commits the pointer. On a crash or a failed commit, the old selection still applies. Recovery may delete an abandoned reservation before publication. A stale writer must then start over. See the [interruption tests](quality.md#mcp-transport-policy).

Call `settings.collect_accounts()` on activation for each authenticated user, including after restoring access to a product. The sweep holds the same writer used for publication. It visits up to 32 records, protects the selected slot even while a route is changing and retries failed erasures on the next pass. Schedule another pass if it returns 31 or more removals. A locked or unavailable vault can delay removal. Previous untracked keys, inactive users’ vaults and provider-side revocation still need host management.

## Manage a server through an account provider

Only trusted plugin code may create a managed server. Keep the credentials out of agent inputs, browser forms and provider metadata. Register every allowed HTTP destination as a server choice.

1. Resolve the authenticated user and the actual plugin caller. Set the display label in `rights.source` and supply the `provider` callback. It returns a `VroomMcpSource` with a stable source ID and maker, the current registration key, a positive version, the sign-in state and the archive flag. Use an empty source when a provider is absent.
2. Check the maker through the capability broker before delegating `source`. Derive the caller from the plugin host. Call `settings.provision_source(maker, alias, key)` with that identity. Store the returned server life with the product. The server binds the provider and maker to this life. Ordinary edits and personal sign-in cannot take ownership.
3. Advance the version on sign-out, sign-in, rotation, address change and re-registration. Never reuse a version for a different credential, including after a restart. Pass the exact `settings.selection()` captured at sign-in, the authenticated maker, the captured version and the bearer to `settings.source_sign_in`. The address, maker, role, current version and policy must still match. Provider callbacks run during storage checks. They must read host state without opening another settings writer.
4. Run `settings.watch_source(life, changes, observe)` on a host worker, or call `settings.follow_source(life)` at activation and on every provider, device policy or workspace change. The watcher reads current state at startup and after each signal. Close the signal channel to stop. Retry transient host errors under the service lifetime. The host closes a superseded catalog and opens a new one through `settings.connect` after selecting the provider’s matching credential. The watcher can move a server even when no connection is open.

| Result | Host behavior |
| --- | --- |
| `written` | The provider moved to a reviewed address. Select its current sign-in before reconnecting. |
| `unchanged` | The address still matches. A rotated version needs its own credential. |
| `waiting` | Wait for activation, settlement or workspace restoration. |
| `refused` | Policy or registration blocked a move. Retry when the policy or provider changes. |
| `signed-out` or `unavailable` | Stop using the old catalog. Wait for the account or provider to return. |
| `gone` | Stop watching this life. A future server at this ID requires its own subscription. |

Grant `retire` separately. The first removal closes the server durably. The `gone` callback receives the target and server life. Use these as an idempotency key. If the provider cannot acknowledge deletion, retry `settings.retire(life)` after restart. Only a successful acknowledgement or an absent provider permits removal. A different provider cannot acknowledge an old owner’s deletion.

Use `vroom_mcp_message` to render a catalog key with an optional translated template. A single `{0}` denotes the supplied parameter. Treat the result as plain text and escape it for the output surface. Pass only approved display values. Use `VroomMcpObservation.failure` to report a connection problem in Settings. The supported kinds are `expired`, `http`, `initialize`, `rpc`, `timeout`, `closed`, `request`, `fetch` and `lost`. The renderer shows recognized error codes and bounded HTTP status numbers. It does not display raw provider output, addresses or standard error. See [the comparison scope](quality.md#mcp-managed-sign-in).

A file-managed connection shows its address or local command as text.
An authorized editor can change the alias. Agents see names in the form
`mcp__alias__tool`. Open **Technical details** to inspect a diagnostic
when a safe explanation is available.

## Keep device servers in sync

Use this path for product servers controlled by the local installation or its administrator. [Agent file sessions](#recover-mcp-file-sessions) have separate machine and project switches. The host reads each private file, resolves the product and user, and supplies only reviewed server registrations. An administrator entry wins by name. Removing an override exposes the local entry again.

1. Read both `mcp.json` files into `VroomMcpKeptInput`. Set `absent` only for a confirmed absent file. Use `unreadable` for access errors and broken links. A blank, malformed, oversized or duplicate-key file holds the affected servers. A bad entry affects only its own name. An explicit `enabled: false` disables that entry even if it has unsupported fields.
2. Build one snapshot with `vroom_mcp_kept_files(generation, local, admin)`. Use a positive generation and advance it on every observed change, including a change back to an earlier value. Return the live generation in `policy.file`. The callback must be safe to call inside a storage transaction. Keep raw input and the parsed snapshot private. For display, `files.report(name)` returns only the selected layer, state, fixed reason codes and any unapplied fields.
3. Bind each server to its product ID and the same stable name in the file. Set `rights.kept` and delegate `keeper` only to the authenticated owner of this entry. Use `rights.create` for creation and delegate `retire` separately for removal. Check administrator ownership in the host before allowing an administrator-only creation. Every address or program must exactly match a host registration. Program arguments and folders are part of that match. A program also needs Work.
4. Call `settings.follow_kept(files, life, device_ready)` at startup, on file and policy changes and when the device becomes ready. Supply an empty life only for an unclaimed ID. Save the returned life with the product on `created`. Clear it on `removed`. Include previously claimed IDs when an entry disappears. Retry with the current snapshot after a concurrent edit. A stale snapshot cannot commit a move or remove a replacement server.

| Result | Host action |
| --- | --- |
| `hold` or `refused` | Preserve the previous selection. Show the reason without any file values. |
| `waiting` | Retry when the device can use the reviewed folder. HTTP servers can apply immediately. |
| `absent` or `disabled` | The host has no active entry for this ID. |
| `missing` | The product still claims a server without stored settings. Reconcile its ownership before recreating it. |
| `unchanged` | Keep the current connection and credential. |
| `written` | Reopen the catalog for the new selection. A changed address requires its own sign-in. |
| `created` or `removed` | Update the product entry and start or close its catalog. |

The parser accepts names up to 200 ASCII letters, digits, underscores or hyphens. Applying an entry also requires a valid Hashish server ID. A layer has a 256 KiB and 128-entry limit. Local program folders must be absolute paths for this OS. The host verifies placement before registering a worker. No shell, path expansion or filesystem resolution takes place in the parser. Provide credentials through the sign-in handler and OS keyring. The file cannot set headers, authentication, environment, execution location or sharing. Timeout and protocol settings are reported as unapplied.

## Recover a local server after a crash

Provision the product’s file policy once. When a host restarts, reopen that
policy with `create = false` and obtain the current grants. A new session
reads the approved files, checks the installed executable against its digest
and discovers the available tools again. A failed tool call needs an explicit
new request.

On Linux and macOS, each persistent stdio server runs with a supervisor in a
private process group. Losing the host’s pipe stops that group, including
children that ignore input closure and termination requests. A child that
deliberately leaves the group can escape this cleanup. On Windows the host
assigns the process to a job before execution. Closing the last job handle
ends the tree. These mechanisms govern local processes. They cannot stop an
independent remote HTTP service.

A token refresh, sign-in reply, settings action or route recovery round may
already be running. Vroom refuses a competing action on that handle without
waiting on a callback. After a 401, refresh can update the stored grant for
the next request. The original request is never replayed automatically.
See the [recovery checks](quality.md#mcp-worker-lifetime).
