# Chord terminal frames

[Native V splitter](../../hashish/internal/chord/tui_frames.v) · [Pinned Pi source](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/tui/frames.ts) · [MIT license](PI-LICENSE)

`chord.split_frames(data)!` takes one complete UTF-8 write and returns ordered strings. Joining them preserves every byte. An empty write produces one empty frame. The target is `chord.frame_units` (16,384 UTF-16 code units). A supplementary character counts as two. Combining marks can cross frame boundaries.

The splitter recognizes 7-bit ESC sequences. It keeps CSI parameters with their final character and control strings (OSC, DCS, SOS, PM, APC) through BEL, ESC followed by backslash, or the end of the write. C1 controls count as ordinary characters here. An oversized sequence occupies a frame by itself.

**Treat every frame as untrusted.** The splitter neither filters output nor opens a terminal. Apply the launcher's 64 KiB cap and output filter independently to every frame. Reject oversized frames whole. This comparison covers framing in memory. It does not exercise the TUI channel, a sandbox or a terminal device.

## Verify

Run the [offline V tests](../../hashish/internal/chord/tui_frames_test.v) from the repository root. For the [source comparison](../../scripts/vroom-frames-conformance.mjs), use Node 24 and a local Pi Git repository containing the [pinned commit](upstream.json). Replace `--check` with `--write` to regenerate the [fixture](../../hashish/internal/chord/testdata/pi-frames.json).

```sh
.tools/v/v -cc gcc hashish/internal/chord/tui_frames_test.v
node scripts/vroom-frames-conformance.mjs ../pi --check
HASHISH_FRAME_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/tui_frames_test.v
```

The script reads the pinned splitter and output filter directly from Git objects. It stores hex input recipes and numeric frame lengths. It checks that Pi's filter accepts all 23 frames of the [20,000-cell paint](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/test/tui/frames.test.ts) unchanged and rejects a control string over 64 KiB.

- **38 matches** compare all byte and UTF-16 lengths, valid UTF-8 and exact reassembly.
- **Two adaptations** cover an emoji in place of an ESC introducer or CSI final at the cut. Pi returns a high surrogate at the end of one frame and a low surrogate at the start of the next. Each frame is unrepresentable in UTF-8. The fixture records Pi's unit counts and leaves the byte counts empty. V keeps the full scalar with the sequence in the next frame.
- **12 local rejections** cover six invalid byte strings, each alone and inside a control string after a full frame. These include surrogate encodings. JavaScript strings with unpaired surrogates cannot be supplied as valid UTF-8.

## Measurement

On Linux x86-64 (Xeon Platinum 8573C, V 0.5.3 `396bde5`, GCC 14.2.0, default build), the 397,094-byte paint took **4.339 ms median, 5.816 ms p95 and 6.282 ms p99**. The benchmark records [100 calls](frame-measurements.json) after 10 warmups and emits raw nanoseconds. The native CI workflow also verifies the payload, frame count and percentiles on each platform. Each call includes validation, splitting and allocation. Input construction, reassembly checks, filtering and I/O are outside the timed interval. These local measurements describe one machine.
