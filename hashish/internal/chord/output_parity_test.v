module chord

import crypto.sha256
import encoding.hex
import json2
import os
import strings
import time

struct SliceReference {
	input     string
	sanitized string
	digest    string
}

struct StreamStep {
	kind       string
	input      string
	skipped    bool
	omitted    i64
	newlines   i64
	terminated bool
	accepted   bool
	before     int
	after      int
	output     string
	bytes      i64
	lines      i64
}

struct StreamReference {
	retain    string
	max_bytes int
	max_lines int
	records   []StreamStep
}

struct OutputReference {
	revision string
	windows  int
	slices   []SliceReference
	streams  []StreamReference
}

fn output_reference() !OutputReference {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-output.json').to_string()
	reference := json2.decode[OutputReference](raw, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return reference
}

// Compare every byte cutoff in each example, including inside multibyte
// characters, with 0..6 lines. The transcript of each sweep has one
// digest to keep the fixture small. Hex preserves NULs and newlines.
fn test_pinned_chord_output_windows() ! {
	reference := output_reference()!
	mut windows := 0
	for i, sample in reference.slices {
		raw := hex.decode(sample.input)!
		text := raw.bytestr()
		assert utf8_byte_length(text) == raw.len
		assert sanitize_output(text).bytes().hex() == sample.sanitized, 'Sanitizing sample ${i}'
		mut out := strings.new_builder(512)
		for size in 0 .. raw.len + 2 {
			out.writeln(character_end(raw, int_min(size, raw.len)).str())
			for keep in [Retain.head, Retain.tail] {
				for lines in 0 .. 7 {
					s := bound_output(text, OutputLimits{size, lines, keep})!
					out.writeln('${s.bytes},${s.dropped_bytes},${s.dropped_lines},${s.text.bytes().hex()}')
					windows++
				}
			}
		}
		assert sha256.hexhash(out.str()) == sample.digest, 'Output sample ${i}'
	}
	assert windows == reference.windows && windows == 5642
}

fn test_pinned_chord_output_streams() ! {
	reference := output_reference()!
	assert reference.streams.len == 17
	for i, stream in reference.streams {
		keep := if stream.retain == 'head' { Retain.head } else { Retain.tail }
		mut b := output_buffer(OutputLimits{stream.max_bytes, stream.max_lines, keep})!
		for j, step in stream.records {
			raw := hex.decode(step.input)!
			mut skipped := ?OutputSkip(none)
			if step.skipped {
				skipped = OutputSkip{step.omitted, step.newlines, step.terminated}
			}
			tag := 'Output stream ${i}, step ${j}'
			match step.kind {
				'bytes' {
					assert b.push_bytes(raw, skipped)! == step.accepted, tag
				}
				'text' {
					assert b.push_text(raw.bytestr(), skipped)! == step.accepted, tag
				}
				'end' { b.end()! }
				else { return error('Unknown stream step') }
			}
			assert b.stored_bytes() == step.before, tag
			view := b.snapshot()!
			assert view.text.bytes().hex() == step.output, tag
			assert view.dropped_bytes == step.bytes && view.dropped_lines == step.lines, tag
			assert b.stored_bytes() == step.after, tag
			assert b.snapshot()! == view, tag
		}
	}
}

// Opt-in companion to scripts/vroom-output-conformance.mjs. Time byte
// decoding, buffering and progress snapshots together for the same input.
fn test_chord_output_throughput() ! {
	if os.getenv('HASHISH_CHORD_OUTPUT_BENCH') != '1' { return }
	input := 'transfer 👋 1234\x1b[32m ready\x1b[0m\r\n'.repeat(8).bytes()
	mut results := map[string]json2.Any{}
	for retain in [Retain.head, Retain.tail] {
		mut runs := []json2.Any{}
		mut metrics := map[string]json2.Any{}
		for i in 0 .. 55 {
			mut peak := 0
			timer := time.new_stopwatch()
			mut b := output_buffer(OutputLimits{8192, 100, retain})!
			for j in 0 .. 512 {
				b.push_bytes(input, none)!
				peak = int_max(peak, b.stored_bytes())
				if j % 16 == 15 { b.snapshot()! }
			}
			b.end()!
			view := b.snapshot()!
			ns := timer.elapsed().nanoseconds()
			if i >= 5 { runs << json2.Any(ns) }
			item := {
				'peak':       json2.Any(peak)
				'bytes':      view.dropped_bytes
				'lines':      view.dropped_lines
				'hash':       sha256.hexhash(view.text)
				'inputBytes': input.len * 512
			}
			if i == 0 {
				metrics = item.clone()
			} else {
				assert metrics == item
			}
		}
		results[retain.str()] = json2.Any({
			'metrics': json2.Any(metrics)
			'ns':      runs
		})
	}
	println(json2.encode(results))
}
