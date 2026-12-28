# Terminal launcher pipe

The [private terminal action host](terminal-prompts.md#authorize-an-action) accepts a complete request or write frame. Keep its keyboard and dispatch methods out of the client protocol.

The [V encoder](../../hashish/internal/chord/tui_pipe.v) and [reader](../../hashish/internal/chord/tui_pipe_reader.v) implement the launcher's side of [Chord's pipe codec](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/pipe.ts) at the [pinned Pi revision](upstream.json). The [bridge types](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/bridge.ts) define the messages. See the [Pi license](PI-LICENSE).

**All decoded data remains untrusted.** The codec performs no I/O, launches no processes and executes no payloads. A consumer must independently check access, confirm actions where required and filter terminal output before display. Keep body text, paths, attachment bytes and failure messages out of logs.

## Wire format

Two unsigned 32-bit big-endian words precede the JSON header and optional body. The first gives the remaining frame length, including the second word. The second gives the header length in bytes.

| Direction | API | Messages |
| --- | --- | --- |
| Launcher to sandbox | `start_frame` | Startup metadata as JSON and opaque UTF-8 source text as the body |
| Launcher to sandbox | `launcher_frame` | `input`, `resize`, `socket_opened`, `socket_message`, `socket_closed`, `reply`, `attached`, `refused` |
| Sandbox to launcher | `FrameReader.push` | `write`, `socket_open`, `socket_send`, `socket_close`, `request`, `outdated`, `failed`, `exit` |

Create one `FrameReader{}` per stream. Pass successive chunks to `push` and process the complete messages it returns in order. An empty result can mean a partial frame. Call `finish()` at EOF to detect truncation. Any error rejects the entire current batch and closes the reader. Closing releases buffered bytes. Previously returned strings and socket bytes remain valid.

Requests retain only their declared fields. The five alternatives are `base`, `fetch` with a path, `copy` with text, `open` with a URL and `attach` with a path. The codec checks field types. It cannot vouch for paths or URL destinations. Input and write bodies contain text. Socket and attachment bodies carry uninterpreted bytes. A write preserves a leading byte order mark and replaces malformed UTF-8 within that frame. An absent or unsafe exit code defaults to 1.

## Limits

- The maximum payload is 17 MiB plus the outer four-byte length on the wire. A sandbox header may use up to 1 MiB. The reader checks both lengths before growing storage for a body. Launcher headers can be larger within the total frame budget.
- Socket and request identifiers use signed JavaScript safe integers. The V encoder also checks integer resize dimensions and valid UTF-8 in outbound strings. Application-level file and bundle policies belong to the launcher.
- The V adapter limits one `push` to 17 MiB plus four bytes and 65,536 complete messages. Feed large streams in smaller chunks, for example 64 KiB. At most one unfinished frame is retained between calls. Returned messages and transient JSON or UTF-8 decoding allocations are separate from the frame buffer.
- Native safeguards go beyond the pinned reader. The shared [Chord JSON checks](../../hashish/internal/chord/link_text.v) reject invalid UTF-8 in headers, duplicate keys, non-finite numbers, more than 64 nested containers or over 65,536 values. The encoder rejects oversized output before returning a frame. The native reader can reject a bad header length before receiving the rest of that frame.
- Startup metadata and reply values must be JSON. Arbitrary JavaScript objects, custom serializers and exact JavaScript property ordering or float formatting for every possible JSON value are outside the comparison. The codec does not implement the child bootstrap, pipe transport, action policy, rendering or filtering.

## Reproduce the comparison

With Node 24, a local checkout containing the pinned Pi commit and the project's V compiler, run

```sh
node scripts/vroom-pipe-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/tui_pipe_test.v
```

The [generator](../../scripts/vroom-pipe-conformance.mjs) loads only the pinned codec and its test frame builder from local Git objects. Use `--write` to regenerate the [fixture](../../hashish/internal/chord/testdata/pi-tui-pipe.json) after reviewing a pin change.

The [V tests](../../hashish/internal/chord/tui_pipe_test.v) compare 16 outbound byte sequences, 34 decoded messages, 32 refusals and four exact or oversized length boundaries. The 34 valid messages are replayed at all 1,682 individual split points, including the two endpoints, and as one continuous stream in six chunk sizes. Additional native cases cover failure state, truncated EOF, storage reuse, ambiguous headers and local size limits.
