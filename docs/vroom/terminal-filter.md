# Terminal output filter

Use [`chord.filter_output(output string) !string`](../../hashish/internal/chord/tui_filter.v) on each complete frame received from a sandbox before sending any of it to a terminal. The V function returns the permitted bytes or a fixed error. It performs no terminal I/O. Connecting it to a launcher and managing the terminal on exit remain separate work.

## Receiving a frame

1. Reject frames larger than **65,536 bytes**. Validate the entire frame as UTF-8, including any content that the filter will drop. For valid UTF-8 the byte limit also bounds the UTF-16 length checked by Pi.
2. Filter each frame independently. Use only the returned string. Discard a rejected frame in full and keep raw frame data out of diagnostics.
3. Keep [frame splitting](frames.md) on the sending side. Its soft target is 16,384 UTF-16 units. One complete escape can exceed the receiving limit even after splitting.

The [plain-text sanitizer](../../hashish/internal/chord/output.v) has different rules. The terminal filter deliberately preserves cursor movement, colors and other screen changes. Its result still controls the display and can contain misleading Unicode text.

## Allowed output

Ordinary text, tab, line feed and carriage return pass. Only seven-bit CSI drawing sequences can pass the escape filter. CSI bodies have at most 128 ASCII bytes. Numeric runs have at most four digits.

| Purpose | Accepted form |
| --- | --- |
| Cursor movement | `A` through `G` and `d` accept at most one field. `H` and `f` accept at most two. |
| Erase | `J` and `K` accept an empty body or one digit from 0 to 2. |
| Colors and styles | `m` accepts digits, semicolons and colons. |
| Scroll region and cursor state | `r` accepts an empty body or two nonempty numbers separated by a semicolon. `s` and `u` require an empty body. |
| Private modes | `h` and `l` accept one question-mark-prefixed mode from 7, 25, 1000, 1002, 1004, 1006, 1049, 2004 and 2026. |

The filter drops other controls, DEL, C1 sequences, charset selection and unrecognized escapes. It consumes OSC, DCS, SOS, PM and APC strings through the first BEL, string terminator or frame boundary. This discards clipboard writes and title changes. Incomplete sequences end with their frame.

## Reproduce the comparison

Use Node 24 with a local Pi checkout containing the [pinned revision](upstream.json). Run from the Hashish root.

```sh
node scripts/vroom-tui-filter-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/tui_filter_test.v
HASHISH_TUI_FILTER_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/tui_filter_test.v
```

The [comparison script](../../scripts/vroom-tui-filter-conformance.mjs) verifies the pinned Chord tree and executes [Pi’s filter](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/node/tui/filter.ts) in memory. Use `--write` to regenerate the [hex fixtures](../../hashish/internal/chord/testdata/pi-tui-filter.json). The [V tests](../../hashish/internal/chord/tui_filter_test.v) check **523 cases**. Of these, **519 match directly** with 99 unchanged frames, 415 filtered frames and five size refusals.

Four malformed escapes use a character outside the Basic Multilingual Plane as an introducer or final. Pi consumes one UTF-16 unit and leaves an unpaired low surrogate. V drops the complete scalar to keep valid UTF-8. The fixture records the leftover unit separately. The tests also check repeat filtering, invalid encodings, incomplete escapes across frames and a 20,000-cell redraw.

## Local measurement

The [raw timings](filter-measurements.json) cover 100 calls after 10 warmups on a shared Linux x86-64 machine under concurrent build load (Xeon Platinum 8573C, V 0.5.3 `396bde5`, GCC 14.2.0, default build). Each call filtered 65,536 bytes containing 1,927 colored cells interleaved with title changes. It kept 44,339 bytes and removed 21,197. The median was **1.692 ms**, p95 **3.108 ms** and p99 **3.412 ms**. Timing includes validation, filtering and allocation. Input construction, result comparison and I/O are outside the measured interval.
