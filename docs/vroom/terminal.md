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
| Page Up and Page Down | Move by the height of the visible list or text. |
| Home and End | Go to the first or last item on this page, or the beginning or end of the expanded text. |
| Enter | Open a room, expand a message or close the expanded text. |
| ← and → or H and L | Read the previous or next group of up to 20 committed messages at the same revision. |
| R | Refresh the directory or return to the latest messages. |
| Esc or Backspace | Go back. From the directory, exit. |
| Q or Ctrl+C | Exit and restore the previous terminal screen. |

**Live** follows new messages on the last item of the newest page. Select an earlier message, open an earlier page or expand a message to pin the revision. **Pinned** keeps that history even through a concurrent reset. R returns to live data. The directory keeps the selected room by ID when activity changes its position.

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
.tools/v/v -cc gcc hashish/internal/roomterminal/navigation_test.v
.tools/v/v -cc gcc hashish/internal/chord/tui_filter_test.v
.tools/v/v -cc gcc hashish/internal/chord/tui_pipe_test.v
node scripts/vroom-tui-filter-conformance.mjs /path/to/pi --check
node scripts/vroom-pipe-conformance.mjs /path/to/pi --check
```

The [signed-in integration check](../../test/integration/terminal.mjs) uses a read-only role and compares actual CLI output to independently authorized reads, then revokes access and checks both snapshots for empty standard output. Its [Linux pseudo-terminal fixture](../../test/integration/vroom-terminal.py) checks arrow keys, detail view, resizing, reopening the selected room, live updates, access loss while idle, normal quit, Ctrl+C and restoration of the previous screen and keyboard modes.

## Measure a navigation step

Run this from the repository root in a shell with the pinned V toolchain.

```sh
HASHISH_TERMINAL_BENCH=1 .tools/v/v -cc gcc hashish/internal/roomterminal/browser_test.v
```

The [Linux capture](terminal-measurements.json) alternates Up and Down in a 100-column, 24-row viewer showing 20 mixed-script messages with true color enabled. After 10 warmups, 100 samples gave a median of 0.125 ms, p95 of 0.497 ms and p99 of 1.275 ms. Each sample measures selection, full-screen string generation, framing and filtering in memory. It excludes key delivery, the 30 Hz UI loop, authorization, database reads, terminal output and display latency. This shared x86-64 host was running other checks. The workflow repeats the benchmark and [64 KiB filter test](terminal-filter.md#local-measurement) on every native target and checks the percentiles against the raw samples.
