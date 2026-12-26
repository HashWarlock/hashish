module chord

import crypto.sha256
import encoding.hex
import hashish.internal.contracts
import hashish.internal.nativeprocess
import json2
import os
import time

struct DiagnosticCase {
	name          string
	word          string
	count         int
	rounds        int
	bytes         int
	dropped_bytes int
	dropped_lines int
	retained      int
	digest        string
}

struct CommandTails {
	revision string
	limit    int
	marker   string
	cases    []DiagnosticCase
}

fn command_tails() !CommandTails {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-command.json').to_string()
	return json2.decode[CommandTails](raw, strict: true)!
}

// The test binary only emits a fixed, synthetic failure. A single pipe per
// run avoids ordering assumptions about writes to different descriptors.
fn testsuite_begin() {
	if os.args.len != 4 || os.args[1] != '--chord-diagnostic' { return }
	if os.args[2] !in ['stdout', 'stderr'] { exit(10) }
	source := command_tails() or { exit(11) }
	i := os.args[3].int()
	if i < 0 || i >= source.cases.len { exit(12) }
	sample := source.cases[i]
	word := hex.decode(sample.word) or { exit(13) }
	block := word.bytestr().repeat(sample.count).bytes()
	mut pipe := if os.args[2] == 'stdout' { os.stdout() } else { os.stderr() }
	for _ in 0 .. sample.rounds {
		mut pos := 0
		for pos < block.len {
			n := pipe.write(block[pos..]) or { exit(14) }
			if n < 1 { exit(15) }
			pos += n
		}
	}
	pipe.write_string(source.marker) or { exit(16) }
	pipe.flush()
	exit(23)
}

fn check_command_tail(ref CommandTails, i int, stream string) ! {
	sample := ref.cases[i]
	mut child := os.new_process(os.executable())
	child.set_args(['--chord-diagnostic', stream, i.str()])
	child.set_redirect_stdio()
	if _ := nativeprocess.read_child_bytes(mut child, .stdout) { assert false }
	child.run()
	defer {
		if child.is_alive() { child.signal_kill() }
		child.wait()
		child.close()
	}
	assert child.pid > 0
	if _ := nativeprocess.read_child_bytes(mut child, .stdin) { assert false }
	mut buffer := output_buffer(OutputLimits{ref.limit, max_int, .tail})!
	pipe := if stream == 'stdout' { os.ChildProcessPipeKind.stdout } else { os.ChildProcessPipeKind.stderr }
	mut total := 0
	timer := time.new_stopwatch()
	for {
		if timer.elapsed() > 30 * time.second { return error('Diagnostic fixture timed out') }
		alive := child.is_alive()
		chunk := nativeprocess.read_child_bytes(mut child, pipe)!
		if chunk.len == 0 {
			if !alive { break }
			time.sleep(100 * time.microsecond)
			continue
		}
		total += chunk.len
		// Split scalars independently of the OS pipe read size. A complete
		// crossing chunk plus a lookbehind may precede the visible tail.
		for at := 0; at < chunk.len; at += 2053 {
			end := int_min(at + 2053, chunk.len)
			buffer.push_bytes(chunk[at..end], none)!
			assert buffer.stored_bytes() <= ref.limit + 2053 + 4
		}
	}
	child.wait()
	assert child.code == 23
	assert total == sample.bytes
	buffer.end()!
	view := buffer.snapshot()!
	assert view.text.len <= ref.limit
	assert view.dropped_bytes == sample.dropped_bytes
	assert view.dropped_lines == sample.dropped_lines
	assert buffer.stored_bytes() <= ref.limit + 4
	text := view.text.trim_space()
	assert text.ends_with(ref.marker)
	assert text.len == sample.retained
	assert sha256.hexhash(text) == sample.digest, '${stream} ${sample.name}'
}

fn test_child_failure_tail_matches_pinned_command() ! {
	ref := command_tails()!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.limit == 65536 && ref.cases.len == 7
	for i, _ in ref.cases {
		for stream in ['stdout', 'stderr'] {
			check_command_tail(ref, i, stream)!
		}
	}
}

fn test_tail_margins_with_unlimited_bytes_or_lines() ! {
	assert !contracts.drop_output_chunk(max_int, max_int, max_int, max_int)
	assert !contracts.drop_output_chunk(max_int, 4, max_int - 1, 3)
	assert contracts.drop_output_chunk(max_int, 5, max_int, 3)
	assert contracts.drop_output_chunk(max_int, 0, max_int - 2, max_int)
	assert !contracts.drop_output_chunk(-1, 3, 0, 0)
	for limits in [OutputLimits{max_int, 2, .tail}, OutputLimits{8, max_int, .tail},
		OutputLimits{max_int, max_int, .tail}] {
		mut stream := output_buffer(limits)!
		mut all := ''
		for part in ['a\n', 'two', '\n', 'é', 'z', '\n', 'xyz'] {
			all += part
			stream.push_text(part, none)!
		}
		view := stream.snapshot()!
		expected := bound_output(all, limits)!
		assert view.text == expected.text
		assert view.dropped_lines == expected.dropped_lines && view.dropped_bytes == expected.dropped_bytes
	}
}
