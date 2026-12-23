module chord

import encoding.hex
import encoding.utf8
import hashish.internal.model { encode }
import json2
import os
import strings
import time

struct FrameFixture {
	revision string
	limit    int
	cases    []FrameCase
}

struct FrameCase {
	name  string
	parts []FramePart
	paint int
	units []int
	bytes []int
}

struct FramePart {
	hex   string
	count int
}

fn frame_input(sample FrameCase) !string {
	mut input := strings.new_builder(sample.paint * 20)
	for part in sample.parts {
		text := hex.decode(part.hex)!.bytestr()
		input.write_string(text.repeat(part.count))
	}
	for cell in 0 .. sample.paint {
		input.write_string('\x1b[38;2;${cell % 256};12;200m')
		input.write_string(if cell % 7 == 0 { '😀' } else { 'é' })
	}
	return input.str()
}

fn frame_length(frame string) int {
	mut units := 0
	for scalar in frame.runes() {
		units += if scalar > 0xffff { 2 } else { 1 }
	}
	return units
}

fn test_pinned_tui_frame_boundaries() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-frames.json').to_string()
	fixture := json2.decode[FrameFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.limit == frame_units
	assert fixture.cases.len == 40
	mut adapted := 0
	for sample in fixture.cases {
		input := frame_input(sample)!
		frames := split_frames(input)!
		// Never include terminal data in assertion diagnostics.
		intact := frames.join('') == input
		assert intact, sample.name
		for frame in frames {
			valid := utf8.validate_str(frame)
			assert valid, sample.name
		}
		lengths := frames.map(it.len)
		units := frames.map(frame_length(it))
		if sample.bytes.len == 0 {
			// Pi split one scalar into unpaired surrogates. Keep it intact
			// with the introducer, without substituting replacement text.
			assert sample.name in ['malformed short at cut', 'malformed CSI at cut']
			assert sample.units == [frame_units, 1]
			prefix := if sample.name == 'malformed short at cut' { 1 } else { 2 }
			assert lengths == [frame_units - prefix - 1, prefix + 4]
			assert units == [frame_units - prefix - 1, prefix + 2]
			adapted++
		} else {
			assert lengths == sample.bytes, sample.name
			assert units == sample.units, sample.name
		}
	}
	assert adapted == 2
}

fn test_tui_rejects_invalid_utf8_before_framing() {
	for bytes in ['80', 'c080', 'eda080', 'edb080', 'f4908080', 'f09f98'] {
		bad := hex.decode(bytes) or { panic('Invalid test recipe') }
		for prefix in ['', 'x'.repeat(frame_units) + '\x1b]'] {
			if _ := split_frames(prefix + bad.bytestr()) {
				assert false, 'Accepted invalid UTF-8'
			}
		}
	}
}

fn test_tui_frame_benchmark() ! {
	if os.getenv('HASHISH_FRAME_BENCH') != '1' { return }
	input := frame_input(FrameCase{ paint: 20000 })!
	mut ns := []i64{cap: 100}
	for batch in 0 .. 110 {
		timer := time.new_stopwatch()
		frames := split_frames(input)!
		elapsed := timer.elapsed().nanoseconds()
		assert frames.len == 23
		intact := frames.join('') == input
		assert intact
		if batch >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'bytes':   json2.Any(input.len)
		'frames':  23
		'warmup':  10
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ordered[49]
		'p95Ns':   ordered[94]
		'p99Ns':   ordered[98]
	})))
}
