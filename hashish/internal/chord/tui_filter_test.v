module chord

import encoding.hex
import encoding.utf8
import hashish.internal.model { encode }
import json2
import os
import strings
import time

struct TerminalFilterFixture {
	revision string
	limit    int
	cases    []TerminalFilterCase
}

struct TerminalFilterPart {
	hex   string
	count int
}

enum TerminalFilterOutcome {
	same
	filtered
	rejected
	adapted
}

struct TerminalFilterCase {
	name    string
	parts   []TerminalFilterPart
	outcome TerminalFilterOutcome
	keep    string
	low     int
}

// Compare data in memory. Even on failure, assertions report an index or
// count, never a raw input, terminal escape, or untrusted output string.
fn test_tui_filter_matches_pinned_output_allowlist() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-tui-filter.json').to_string()
	fixture := json2.decode[TerminalFilterFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.limit == max_terminal_frame
	assert fixture.cases.len == 523
	mut counts := [0, 0, 0, 0]
	for i, sample in fixture.cases {
		counts[int(sample.outcome)]++
		mut input := strings.new_builder(128)
		for part in sample.parts {
			assert part.count > 0 && part.count <= max_terminal_frame + 1
			text := hex.decode(part.hex)!.bytestr()
			input.write_string(text.repeat(part.count))
		}
		frame := input.str()
		label := 'Terminal fixture ' + i.str()
		if sample.outcome == .rejected {
			assert frame.len > max_terminal_frame, label
			if _ := filter_output(frame) {
				assert false, label
			}
			continue
		}
		actual := filter_output(frame)!
		valid := utf8.validate_str(actual)
		assert valid && actual.len <= frame.len, label
		if sample.outcome == .adapted {
			// Pi left the low surrogate of U+1F600 after a malformed
			// introducer or final. The V port discards the full scalar.
			assert sample.low == 0xde00 && sample.keep == '6162', label
		}
		expected := if sample.outcome == .same { frame } else { hex.decode(sample.keep)!.bytestr() }
		matches := actual == expected
		assert matches, label
		stable := filter_output(actual)! == actual
		assert stable, label
	}
	assert counts == [99, 415, 5, 4]
}

fn test_tui_filter_validates_entire_frame_before_discarding_control_strings() {
	for value in ['80', '9b', 'c2', 'c080', 'e0809b', 'eda080', 'edb080', 'f4908080', 'f09f98'] {
		bytes := hex.decode(value) or { panic('Invalid test recipe') }
		for prefix in ['', '\x1b[31m', '\x1b]0;', '\x1bP', 'x'.repeat(max_terminal_frame - bytes.len)] {
			if _ := filter_output(prefix + bytes.bytestr()) {
				assert false, 'Accepted invalid terminal UTF-8'
			} else {
				safe := err.msg() == 'Expected UTF-8 terminal frame'
				assert safe
			}
		}
	}
}

fn test_tui_filter_never_completes_an_escape_across_frames() ! {
	for first in ['\x1b', '\x1b(', '\x1b[', '\x1b[38;2;', '\x1b]52;c;hidden', '\x1bPopen', '\u009b31',
		'\u009fhidden'] {
		left := filter_output('prefix' + first)!
		right := filter_output('42mvisible\x07')!
		intact := left + right == 'prefix42mvisible'
		assert intact
	}
	// The plain-text sanitizer and the terminal allowlist have different
	// callers. Color and CR must survive only on the terminal path.
	frame := '\x1b[31mtext\x1b[0m\r\n'
	distinct := filter_output(frame)! == frame && sanitize_output(frame) == 'text\n'
	assert distinct
}

fn test_tui_filter_enforces_its_own_limit_after_splitting() ! {
	// A single unbroken control string can exceed the soft frame target.
	oversized := split_frames('\x1b]' + '中'.repeat(24000) + '\x07')!
	assert oversized.len == 1
	if _ := filter_output(oversized[0]) {
		assert false, 'Accepted oversized terminal write'
	} else {
		safe := err.msg() == 'Terminal frame exceeds 64 KiB'
		assert safe
	}
	render := '\x1b[38;2;12;34;56m█\x1b[0m'.repeat(20000)
	frames := split_frames(render)!
	assert frames.len > 1
	for frame in frames {
		preserved := filter_output(frame)! == frame
		assert preserved
	}
}

fn test_tui_filter_benchmark() ! {
	if os.getenv('HASHISH_TUI_FILTER_BENCH') != '1' { return }
	paint := '\x1b[38;2;12;34;56m█\x1b[0m'
	cell := paint + '\x1b]0;hidden\x07'
	cells := max_terminal_frame / cell.len
	tail := ' '.repeat(max_terminal_frame - cells * cell.len)
	input := cell.repeat(cells) + tail
	expected := paint.repeat(cells) + tail
	assert input.len == max_terminal_frame
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		actual := filter_output(input)!
		elapsed := timer.elapsed().nanoseconds()
		matches := actual == expected
		assert matches
		if i >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'bytes':        json2.Any(input.len)
		'cells':        cells
		'keptBytes':    expected.len
		'droppedBytes': input.len - expected.len
		'warmup':       10
		'samples':      ns.len
		'ns':           json2.Any(ns.map(json2.Any(it)))
		'p50Ns':        ordered[49]
		'p95Ns':        ordered[94]
		'p99Ns':        ordered[98]
	})))
}
