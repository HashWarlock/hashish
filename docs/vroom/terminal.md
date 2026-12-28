# Read Vroom from a terminal

Use a signed-in account with direct access to `map.view` and `vroom.read`. Follow the [sign-in and product setup](README.md#launch-from-a-product). Run from the product root, or pass `--root` and the same optional `--policy` file as other Vroom commands. Credentials stay in the operating system keystore.

## Browse interactively

```sh
hashish vroom tui
hashish vroom tui "$ROOM_ID"
```

Open the directory or go straight to a room. Use a terminal with at least 30 columns and six rows. No write grant is needed. Reading here leaves personal read marks unchanged.

| Key | Action |
| --- | --- |
| ↑ and ↓ or K and J | Select a room or message. Scroll one line in the expanded message. |
| Page Up and Page Down | Move one screenful. In the message list this crosses page boundaries, up to 20 messages per key. |
| Home and End | Go to the first or last item on this page, or the beginning or end of the expanded text. |
| Enter | Open a room, expand a message or close the expanded text. |
| ← and → or H and L | Read the previous or next group of up to 20 committed messages at the same revision. |
| R | Refresh the directory or return to the latest messages. |
| Esc or Backspace | Go back. From the directory, exit. |
| Q or Ctrl+C | Exit and restore the previous terminal screen. |

**Live** follows new messages on the last item of the newest page. Select an earlier message, open an earlier page or expand a message to pin the revision. **Pinned** keeps that history even through a concurrent reset. R returns to live data. The directory keeps the selected room by ID when activity changes its position.

For example, on a screen with ten message rows, Page Up moves from message 21 to 11 and then to 1. Page Down returns to 11. Left and Right jump between whole groups instead. A pinned refresh keeps the same message and the reading position in expanded text.

The [V contracts](../../hashish/internal/contracts/terminal.v) bound each Page Up or Page Down jump to the visible height, 20 messages and the available history. V and Z3 verify the target, direction and integer arithmetic. The [reader tests](../../hashish/internal/roomterminal/browser_test.v) cover selection and page loading.

The [transcript reader](transcript-view.md#native-terminal) keeps at most two adjacent groups of sanitized messages for one room and revision. Returning to the previous group still requires a fresh authorized read. A change of revision starts a new history, so an ordinal reused after a reset cannot show the old text.

The [V client](../../cmd/hashish/tui.v) uses `term.ui` for key and resize events. The [browser](../../hashish/internal/roomterminal/browser.v) polls the authorized reader every five seconds while idle, including when pinned. The interval starts again after the last poll finishes. The client rereads the product on room, detail, page and refresh requests. Keyboard selection and resizing reuse the last authorized rows. A grant change can therefore take a polling interval plus request time to appear. Access failure, a changed principal or product, or an inconsistent response clears the screen and ends the session. Start a new session to retry. The exit status is 0 on quit, 130 on Ctrl+C and 1 on failure. A terminal may hide the failure notice when it restores the previous screen.

One expanded message can use up to 4,096 source bytes. Line breaks and repeated spaces collapse into one space. Resizing retains the first visible text position or follows the bottom if you pressed End. Cell widths are estimates. Some graphemes, scripts and emoji can wrap differently in your terminal. Set `NO_COLOR=1` to turn off the accent color.

## Pick a language

Interactive labels default to English. Set `HASHISH_VROOM_LOCALE` to `de`, `en`, `es`, `fr`, `ja`, `ko`, `zh-Hans` or `zh-Hant`. For example, run `HASHISH_VROOM_LOCALE=fr-CA hashish vroom tui` in a POSIX shell to select French. In PowerShell set `$env:HASHISH_VROOM_LOCALE = 'fr-CA'` before starting the reader.

Choose `system` to read the first defined locale from `LC_ALL`, `LC_MESSAGES` or `LANG`. A choice without a matching catalog tries the same environment, then falls back to English. Only these environment variables are inspected. There is no OS language API lookup. Start a new session to change languages.

These [built-in catalogs](../../hashish/internal/roomterminal/labels.v) cover the interactive screen labels. Room titles, message text, command names, diagnostics and the plain snapshot format remain unchanged. [Locale selection](locale.md) uses a subset of BCP 47. The [translation index](translations.md) accepts data only. The [terminal theme](terminal-theme.md) formats the accent color. Registry following and principal choices are independent models.

## Take a snapshot

```sh
hashish vroom terminal
hashish vroom terminal "$ROOM_ID"
```

The first command lists up to 20 rooms in order of latest activity. Copy a room ID to the second command for its 20 most recent messages, oldest first. Each call takes a new snapshot. A message number is local to the current conversation and can change after a reset. Use `vroom entries` for a fixed revision or `vroom list` for machine-readable output.

- The terminal view shows committed messages, including inherited entries. It omits author identifiers, source room metadata, task records and streaming previews. It leaves personal read positions and shared transcripts unchanged. The host records the same `vroom.list` and `vroom.entries` operations as the other clients.
- Each preview occupies one logical line. It collapses ordinary spaces and line breaks and clips titles after 120 Unicode scalars and messages after 180. Terminal width and grapheme clusters can differ from these limits. A clipped field ends in an ellipsis.
- A supported terminal can display a gold heading. Redirected output stays plain. Set `NO_COLOR=1` to disable styling. Keep visible snapshots private. They can contain product names, room IDs, titles and message text.
- The [renderer](../../hashish/internal/roomterminal/view.v) removes control sequences from fields before applying [theme colors](themes.md). It validates every [frame](frames.md) through the [launcher filter](terminal-filter.md) before writing a snapshot. It does not interpret markup, issue commands or activate plugins. The [pipe codec](pipe.md) is independent of this built-in viewer.

## Implementation scope

The built-in viewer runs as native V. It uses the [navigation decisions](navigation.md) and the [terminal output filter](terminal-filter.md). It never downloads or runs a plugin. The [bridge and relay](channel.md), [pipe](pipe.md) and [confirmation model](terminal-prompts.md) are tested separately. Live plugin loading, an isolated launcher, OS clipboard and attachment operations, remote pairing, editing and streaming previews remain open.

## Verify

```sh
.tools/v/v -cc gcc hashish/internal/roomterminal/view_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/browser_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/history_test.v
.tools/v/v -cc gcc hashish/internal/roomterminal/navigation_test.v
.tools/v/v -cc gcc hashish/internal/chord/tui_filter_test.v
.tools/v/v -cc gcc hashish/internal/chord/tui_pipe_test.v
node scripts/vroom-tui-filter-conformance.mjs /path/to/pi --check
node scripts/vroom-pipe-conformance.mjs /path/to/pi --check
```

The [signed-in integration check](../../test/integration/terminal.mjs) uses a read-only role and compares actual CLI output to independently authorized reads, then revokes access and checks both snapshots for empty standard output. Its [Linux pseudo-terminal fixture](../../test/integration/vroom-terminal.py) checks arrows and page keys across a 21-message room, detail view, resizing, reopening the selected room, live updates, access loss while pinned, normal quit, Ctrl+C and restoration of the previous screen and keyboard modes.

## Measure a navigation step

Run this from the repository root in a shell with the pinned V toolchain.

```sh
HASHISH_TERMINAL_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/browser_test.v
HASHISH_TERMINAL_BENCH=pages .tools/v/v -cc gcc hashish/internal/roomterminal/browser_test.v
```

The [Linux capture](terminal-measurements.json) alternates Up and Down in a 100-column, 24-row viewer showing 20 mixed-script messages with true color enabled. After 10 warmups, 100 samples gave a median of 0.125 ms, p95 of 0.497 ms and p99 of 1.275 ms. Each sample measures selection, full-screen string generation, framing and filtering in memory. It excludes key delivery, the 30 Hz UI loop, authorization, database reads, terminal output and display latency. This shared x86-64 host was running other checks. The workflow repeats the benchmark and [64 KiB filter test](terminal-filter.md#local-measurement) on every native target and checks the percentiles against the raw samples.

The `pages` run starts with 2,220 synthetic messages and presses Page Up 110 times at the same screen size. Each step includes a fresh in-memory page, sanitization, an earlier-page ticket, transcript updates and rendering. The reader is called 111 times including the initial page. With the same exclusions and ten warmups, 100 samples on shared Linux x86-64 with V 0.5.3 `396bde5` and GCC 14.2.0 measured **2.113 ms median, 5.920 ms p95 and 22.947 ms p99** by nearest rank. Other builds were active.

<details>
<summary>Page Up times in nanoseconds, in run order</summary>

```text
2112734 3966304 2192742 3791806 3607609 1992622 23880220 2372899 1632645 1739667
2965821 2094672 1508200 2022937 1205322 1886769 4521972 4790624 1197412 3195536
2750739 1569400 2503970 7587917 1300780 2663600 2022323 1870669 2366302 1785244
1441137 2077981 1499497 1942437 3136662 2884699 1671719 2117380 2748383 2773293
20750700 1434960 1607287 2521081 3044997 1392201 2354602 1444754 1688412 4895506
2168519 2092605 5353733 3626999 2121233 3304320 2332165 1731518 5920032 1479143
1589590 2331350 2192160 1522976 2625034 1182561 1443280 2486283 1271096 1494954
4439896 3224227 22947448 2353065 1327653 1252349 8687979 1202810 5551551 5121340
2634570 5462366 2478887 3694937 2176922 2182542 1759187 1323996 1812971 1545698
1133659 3773394 1197271 1408960 1895047 1462669 1105996 1860047 1392779 1282014
```

</details>

## Native terminal attachments

A trusted native host can bind a signed-in user to one existing terminal. Try the [Billing example](../../examples/vroom/terminal-stream/main.v) from the repository root.

```sh
.tools/v/v -cc gcc run examples/vroom/terminal-stream
```

The example runs the sample pipeline, reads the persisted report on `status`, checks the reply at a new width and then revokes access. Its local endpoint recognizes only that query. It cannot execute a shell command. The CLI room browser above remains read-only.

### Connect a host

Use [`hashish.attach_vroom_terminal`](../../hashish/api.v) on a single owner loop. The caller supplies a `VroomTerminalHost` with a fixed principal digest, product ID, room UUID and terminal UUID. Derive these from the authenticated session and authorized product. Resolve the target's current entitlement in `authorize`. A peer must never set its own target, clock, grant or input mode.

- Return `read`, `use` and an exclusive Unix millisecond deadline. Viewing requires `read`. Only a restored screen with both permissions accepts input. Repeat authorization before every parse step, acknowledgement, draw and send. A role change in either direction, lost access, expired grant, backward clock or callback failure closes the attachment and clears the screen once. A fresh grant can shorten the deadline. Extending the session requires a new attachment.
- Supply the initial `snapshot(columns, rows, bytes)`, then use `output(bytes)` and `resize(columns, rows)` **in delivery order**. The stream copies packets. A resize reports a size change made by the session. Each dimension must be between 1 and 4,096.
- Call `frame(ready)` on display ticks, including when credit is due. `ready` means the parser can accept work. A tick can apply up to 1,024 operations, stopping between operations after 8 ms. A slow callback can exceed that budget. Keep ticking while `queued` is true or `due` is positive. Check idle connections on grant changes and at their deadline. The library starts no background timer.
- Feed `reset`, `bytes`, `restored` and `size` to a trusted incremental emulator in `apply`. Preserve split Unicode and control sequences across calls. Limit display memory independently of the stream. Never print arbitrary peer bytes to an OS terminal. Keep the screen private until `draw`. In `clear` discard the screen, parser state and pending UI input. Queue further work for a later tick instead of calling back into the attachment.
- Only local UI events may enter `input`. Pass field values for `input` and `compositionend`, UTF-16 selection offsets for `caret` and `beforeinput`, and actual modifiers for `keydown`. Also supported are `focus`, `modifiers`, `key`, `compositionstart` and `paste`. Supply application cursor and bracketed paste modes from the trusted emulator. Honor `handled` to suppress the default action and `clear` to empty the edit field. Route only the resulting `send` callback to the authorized session.

### Recover a slow viewer

Keep one `VroomTerminalWindow` per viewer and connection. Call `snapshot(size)` for each delivered snapshot. Reserve each live packet with `output(size)` before sending. A false result skips that delivery. Continue updating the authoritative screen. Live output pauses above 256 KiB of unacknowledged post-snapshot bytes. When `acknowledge(bytes)` first returns true at or below 64 KiB, send a fresh screen and record its size. A paused viewer also needs the final screen before an end event.

The viewer limits pending data to 8 MiB and 65,536 operations. A successful parse earns byte credit in up to 64 KiB slices. The next tick flushes a delta once it reaches 64 KiB or ages 50 ms. A newer snapshot on the same connection credits the discarded suffix once. A reconnect always gets a new attachment and window. Close the old pair first. Never retry an ambiguous delta. On a transport failure, start from a new snapshot.

The [comparison and benchmarks](quality.md#native-terminal-streams) cover a local link and trusted callbacks. Network authentication, PTY creation, a complete screen emulator and browser event binding remain host responsibilities.
