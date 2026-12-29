# Terminal confirmation decisions

The [controller](../../hashish/internal/chord/tui_prompt.v) and [question builders](../../hashish/internal/chord/tui_prompt_text.v) port decisions from Chord’s [launcher](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/launcher.ts) and [actions](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/actions.ts). See the [Pi license](PI-LICENSE).

`TerminalPrompt.advance` takes one event and returns ordered effects. It has no OS handles. A choice in this model cannot modify the clipboard, open a browser or read a file. Vroom’s built-in viewer does not forward requests to the OS.

## Render a terminal plugin

A trusted host calls `render_vroom_terminal_plugin(scope, node, source, approve)!` with a host-installed absolute Node path (26.5.1 or later), approved source up to 8 MiB and a fresh authorization callback. Bind `VroomPluginScope` to the user, product, room and `'sha256:' + sha256.hexhash(source)`. Check that exact digest against the approved registry. A digest alone grants no access. Return a current `VroomPluginGrant` for that scope with membership, activity, approval, positive generation and expiry in Unix milliseconds. Any missing grant, change of generation or expiry discards the display.

The [V launcher](../../hashish/internal/roomterminal/isolate.v) passes one 80 × 24 start frame over pipes to the [pinned Chord bridge](../../scripts/vroom-terminal-sandbox-conformance.mjs) in a private directory with an empty environment. Only filtered writes and a final exit code from 0 through 255 can reach the caller. No credentials, clipboard actions, sockets, filesystem requests or interactive commands are forwarded. Limits are 10 seconds for rendering, 256 frames, 1 MiB of framed output and 64 KiB of diagnostics. The public error omits child details.

Use a trusted runtime and operating system isolation for untrusted workloads. The Node permission layer alone leaves gaps for signals, machine details and path existence. The [checks](quality.md#terminal-plugin-isolation) cover one render on Linux. A persistent interactive session needs its own authorization and transport lifecycle.

## Authorize an action

The [native V host](../../hashish/internal/roomterminal/action_host.v) handles clipboard, browser and attachment requests from one authenticated client. It owns the [prompt](../../hashish/internal/chord/tui_prompt.v), checks current permissions and passes approved work to the installed adapters. The built-in transcript reader stays read-only.

Run the [Billing example](../../examples/vroom/terminal-actions/main.v) with `.tools/v/v -cc gcc run examples/vroom/terminal-actions`. It uses recording adapters and simulated keys, replaces an approved file with another of the same length, and checks every reply.

```text
Billing  |  Review text copied
Billing  |  Link declined
Billing  |  Changed attachment blocked
```

### Connect one signed-in client

Create a fresh `hashish.new_vroom_actions(host)` for each connection. Bind the `VroomActionHost` to the signed-in principal digest, product and room UUID. Install the following callbacks in trusted V code. Keep credentials in the system keystore.

| Callback | Responsibility |
|---|---|
| `authorize(principal, product, room, kind, target)` | Consult current broker policy for this client and exact target. Return the exclusive Unix millisecond expiry or zero to deny. The target is the full clipboard text, normalized URL or absolute path. Keep it out of logs. This check must make no file lookup. |
| `display(text)` | Synchronously paint trusted prompt sequences and filtered client output on the same private terminal. Report failure if the question cannot be shown. |
| `post(frame)` | Send one [launcher frame](pipe.md) to this connection. A replacement connection needs a new callback and session. |
| `clipboard(text)` | Send exactly the approved plain text to your clipboard API. |
| `opener(url)` | Hand the approved URL to your platform API as one argument. Never interpolate it into a shell command. |

1. Call `resize(columns, rows)` with the real terminal size and on each change. Pass one complete `request` or `write` frame to `receive(bytes)`. For a local request use `request(id, kind, value)`. Request IDs increase from one on each connection. Repeated IDs are ignored. A second request during a question receives a refusal.
2. Keep the returned `ActionView.ticket` private. In `asking`, route only real terminal keystrokes to `key(ticket, input)`. An exact `y` or `Y` becomes valid 300 ms after the display callback finishes. A redraw restarts that interval. A decline returns false for copy and open, or null for attachment. Ctrl+C closes a question and reports exit code 130.
3. In `ready`, call `dispatch(ticket)` once. The host consumes the ticket before invoking any adapter. It checks the grant again before work and after the callback, before releasing a successful reply. A shorter grant takes effect immediately. A longer one cannot extend a pending action. A refusal after a callback cannot undo an external effect. Never automatically repeat a failed action.
4. Serialize these operations and call `close()` on disconnect, restart or error. Copied handles share the same session. The host rejects reentry, suppresses late responses and resets the terminal. The action API accepts no key, ticket, completion, clock or OS selection from the client pipe.

### Protect the target

Clipboard requests must fit a complete preview of at most five rows and 4,096 UTF-8 bytes. The host rejects empty text, tabs, formatting controls and hidden content. The browser adapter receives the displayed address, including a trailing slash for a bare hostname. The host accepts a restricted ASCII HTTP or HTTPS subset. User info, dot segments, malformed percent escapes and unsupported schemes fail before prompting.

For attachments, set `root` to an existing private directory with trusted ancestors and no trailing separator. Leave it empty to disable attachments. Only normalized absolute paths below that directory with up to 64 components are eligible. Validate the proposed spelling and check permission before showing it. Neither step reads the file.

After confirmation the [file adapter](../../hashish/internal/nativefs/bounded.v) opens each component without following links, checks for a regular single-link file of at most 16 MiB and reads its exact length. The session saves its device, file ID, length and SHA-256 digest. Dispatch reopens the file, checks identity and length on the handle before reading, compares the bytes by digest, then rechecks the grant before delivery. An accepted attachment returns only a basename and binary body. Missing files, links, changes and denied grants use one generic refusal. A path approval covers the file found immediately after the first yes. The host cannot detect an earlier replacement without a trusted prior selection.

The pinned Pi launcher can ask a second question about a resolved link. The native host refuses links, home expansion, relative paths and network shares. Clipboard and browser adapters are supplied by the embedding application. Starting a remote plugin sandbox and selecting default OS adapters remain open.

See [the native tests, comparison and timings](quality.md#terminal-action-consent).

## Event ownership in the prompt controller

Only the trusted host should feed the controller. A sandbox can supply the `BridgeRequest` for a `request` and the untrusted text for a `frame`. All other inputs, including the clock, platform, keys, window dimensions, link resolution and action completion, belong to the host. The action host binds each ticket to the original request, its authorized owner and the current client instance. A `yes` is one answer to the question on screen. It provides no permission to perform an operation or to bypass the capability broker.

| Event | Behavior |
| --- | --- |
| `request` | Ask one question. Reject concurrent requests. Draw at the bottom, closing synchronized updates and resetting attributes to black on white. |
| `input` | Route to the prompt while it is visible. Ignore input for 300 ms. Then only an exact `y` or `Y` means yes. Clear the question and restore the cursor. |
| `resize` | Rewrap the question and redraw. A zero dimension falls back to 80 columns or 24 rows. Require a spare row. |
| `frame` | Apply the [output filter](terminal-filter.md). Hold output while asking and while a confirmed action is pending. Count at most 1,048,576 input UTF-16 units before filtering. |
| `linked` | Show a second question for an attachment’s different resolved path, with a fresh guard interval and the same ticket. |
| `done` | Complete the matching accepted action. Release the held frames in order, then request a redraw. A negative answer releases immediately. |
| `stop` | Discard held frames and request a terminal reset. Ignore further events. |

One Ctrl+C while a question is visible, or three within a rolling second, requests exit with code 130. The owner must serialize input and apply effects synchronously in order. Treat an invalid time, size or input error as a reason to stop. No untrusted source may emit `draw`, `clear` or `exit` effects.

## Bounds of the prompt controller

- Copy questions count UTF-16 units. They show at most five wrapped rows, then the remaining visible character count. Tabs and Unicode format characters can be invisible in the preview. The comparison checks Pi’s prompt semantics only. The action host enforces the stricter preview policy above.
- URL questions accept a restricted ASCII subset of HTTP and HTTPS with lowercase DNS labels and optional explicit non-default ports. User info is refused. General WHATWG normalization, IP literals and IDNs are outside this parser.
- Attachment questions require normalized absolute paths of at most 4,096 UTF-8 bytes. The path check rejects unusual whitespace, control and format characters. Windows also rejects device names and network paths. `prompt_file_matches` compares device, inode, regular-file status and the inclusive 16 MiB size limit on supplied metadata. Home expansion, trusted link resolution, safe opening, file identity retrieval and reading are outside the model.
- The pinned launcher can release a buffered frame after terminal reset on shutdown. V discards the queue before returning control to the shell.
- A resize that leaves too little room cancels the question. Widths below 12 cannot contain the minimum padded line. Dimensions above 9,999 are invalid. Held output also has a 4,096 nonempty-frame ceiling. Empty writes are omitted. Copy and keyboard input are each limited to 1 MiB in UTF-8 bytes.

## Reproduce

Use Node 24 and a local Pi Git repository containing the [pinned revision](upstream.json).

```sh
node --disable-warning=ExperimentalWarning scripts/vroom-tui-prompt-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/tui_prompt_test.v
```

The [generator](../../scripts/vroom-tui-prompt-conformance.mjs) verifies the Git tree and exposes the original class’s private callbacks through a test adapter. It uses a synthetic clock and in-memory output. Questions are captured with a declining action callback, then replayed through the launcher’s confirmation mechanism. No terminal is started. The [V replay](../../hashish/internal/chord/tui_prompt_test.v) compares 151 questions, 56 path checks, six wrapping groups and 23 event traces with 105 events and 123 reference effects. V matches 122 effects and deliberately suppresses the one post-reset write described above. The [fixture](../../hashish/internal/chord/testdata/pi-tui-prompt.json) uses hex for control sequences. Additional native cases exercise link confirmation, identity mismatches, invalid inputs, stale completion and queue bounds.
