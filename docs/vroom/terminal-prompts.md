# Terminal confirmation decisions

The [controller](../../hashish/internal/chord/tui_prompt.v) and [question builders](../../hashish/internal/chord/tui_prompt_text.v) port decisions from Chord’s [launcher](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/launcher.ts) and [actions](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/actions.ts). See the [Pi license](PI-LICENSE).

`TerminalPrompt.advance` takes one event and returns ordered effects. It has no OS handles. A choice in this model cannot modify the clipboard, open a browser or read a file. Vroom’s built-in viewer does not forward requests to the OS.

## Event ownership

Only the trusted host should feed the controller. A sandbox can supply the `BridgeRequest` for a `request` and the untrusted text for a `frame`. All other inputs, including the clock, platform, keys, window dimensions, link resolution and action completion, belong to the host. A future launcher must bind each ticket to the original immutable request, its authorized owner and the current client instance. A `yes` is one answer to the question on screen. It provides no permission to perform an operation or to bypass the capability broker.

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

## Bounds and differences

- Copy questions count UTF-16 units. They show at most five wrapped rows, then the remaining visible character count. Tabs and Unicode format characters can be invisible in the preview. The comparison checks Pi’s prompt semantics only. Clipboard integration needs a separate trust policy.
- URL questions accept a restricted ASCII subset of HTTP and HTTPS with lowercase DNS labels and optional explicit non-default ports. User info is refused. General WHATWG normalization, IP literals, IDNs and opening URLs are outside this implementation.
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
