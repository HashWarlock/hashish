module durable

import encoding.hex
import hashish.internal.chord
import json2
import os
import time

struct ToolOutputFixture {
	revision string
	results  []ToolOutputRun
	costs    []ToolOutputCost
}

struct ToolOutputCost {
	prior   string @[json: 'from']
	current string @[json: 'to']
	bytes   int
}

struct ToolOutputRun {
	label     string
	tail      bool
	max_bytes int
	max_lines int
	steps     []ToolOutputWrite
	before    []ToolOutputView
	commits   []ToolOutputCommit
	final     ToolOutputCommit
}

struct ToolOutputWrite {
	text   string
	raw    string
	repeat int
	skip   ?ToolOutputGap
}

struct ToolOutputGap {
	bytes    i64
	newlines i64
	ends     bool @[json: 'endsWithNewline']
}

struct ToolOutputView {
	text      string
	truncated bool
}

struct ToolOutputCommit {
	text    string
	bytes   i64
	lines   i64
	warning string
}

fn output_invocation() !(JobHost, JobInvocation) {
	job := open_job('', 'review', '{"name":"build.check","version":1,"args":{"type":"string"},"result":{"type":"string"}}')!
	job.start('"Billing"', none)!
	return job, job.claim()![0]
}

fn output_frame(ch chan ToolFrame) !ToolFrame {
	select {
		value := <-ch {
			return value
		}
		5 * time.second {
			return error('Timed out waiting for tool frame')
		}
	}
	return error('No tool frame')
}

fn compare_frame(frame ToolFrame, expected ToolOutputCommit, terminal bool) {
	assert frame.terminal == terminal
	assert frame.dropped_bytes == expected.bytes
	assert frame.dropped_lines == expected.lines
	assert frame.text == expected.text
	assert frame.warning == expected.warning
}

fn test_tool_output_matches_pinned_live_and_terminal_results() ! {
	reference := json2.decode[ToolOutputFixture]($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-tool-output.json').to_string())!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert reference.results.len == 14
	assert reference.costs.len == 9
	for cost in reference.costs {
		assert stream_cost(cost.prior, cost.current) == cost.bytes
	}
	job, work := output_invocation()!
	defer { job.close() or {} }
	for trial in reference.results {
		opts := ToolLimits{ tail: trial.tail, max_lines: trial.max_lines, max_bytes: trial.max_bytes, interval_ms: 60000 }
		frames := chan ToolFrame{cap: 5}
		late := chan ToolStream{cap: 1}
		result := work.run_tool(opts, fn [opts, trial, frames, late] (out ToolStream) ! {
			assert out.limits() == opts
			late <- out
			mut seen := 0
			for i, item in trial.steps {
				mut gap := ?chord.OutputSkip(none)
				if skip := item.skip {
					gap = chord.OutputSkip{ bytes: skip.bytes, newlines: skip.newlines, ends_with_newline: skip.ends }
				}
				if item.raw != '' {
					out.bytes(hex.decode(item.raw)!, gap)!
				} else {
					out.text(item.text.repeat(item.repeat), gap)!
				}
				view := out.retained()!
				assert view.text == trial.before[i].text
				assert (view.dropped_bytes > 0) == trial.before[i].truncated
				if seen == 0 && (view.text.len != 0 || view.dropped_bytes > 0) {
					compare_frame(output_frame(frames)!, trial.commits[0], false)
					seen++
				}
				assert out.state.buffer.stored_bytes() <= opts.max_bytes + 2 * output_piece + 8
			}
			assert seen == trial.commits.len
		}, fn [frames] (value ToolFrame) ! {
			frames <- value
		})!
		compare_frame(result, trial.final, true)
		assert output_frame(frames)! == result
		assert frames.len == 0
		stream := <-late
		if _ := stream.retained() {
			assert false
		}
		if _ := stream.text('late', none) {
			assert false
		}
		if _ := stream.bytes([u8(65)], none) {
			assert false
		}
	}
}

fn test_tool_output_rejects_wrong_phase_bad_skip_and_invalid_limits() ! {
	job, work := output_invocation()!
	defer { job.close() or {} }
	never := fn (_ ToolStream) ! {
		assert false
	}
	pass := fn (_ ToolFrame) ! {}
	for opts in [ToolLimits{ max_bytes: 1048577 }, ToolLimits{ max_lines: -1 },
		ToolLimits{ interval_ms: 3600001 }] {
		if _ := work.run_tool(opts, never, pass) {
			assert false
		}
	}
	result := work.run_tool(ToolLimits{}, fn (out ToolStream) ! {
		out.bytes([u8(0xf0), 0x9f], none)!
		if _ := out.text('bad', chord.OutputSkip{ bytes: 5 }) {
			assert false
		}
		out.bytes([u8(0x99), 0x82], none)!
	}, pass)!
	assert result.text == '🙂'
	assert result.dropped_bytes == 0
	work.succeed('"ok"')!
	if _ := work.run_tool(ToolLimits{}, never, pass) {
		assert false
	}
	pending := job.claim()![0]
	if _ := pending.run_tool(ToolLimits{}, never, pass) {
		assert false
	}
	pending.finish()!
}

fn test_tool_output_cancel_and_errors_close_the_stream() ! {
	job, work := output_invocation()!
	defer { job.close() or {} }
	never := fn (_ ToolFrame) ! {
		assert false
	}
	if _ := work.run_tool(ToolLimits{}, fn (_ ToolStream) ! {
		return error('private exception')
	}, never) {
		assert false
	} else {
		assert err.msg() == stream_failed
	}
	if _ := work.run_tool(ToolLimits{}, fn (_ ToolStream) ! {}, fn (frame ToolFrame) ! {
		assert frame.terminal
		return error('private failure')
	}) {
		assert false
	} else {
		assert err.msg() == stream_failed
	}
	if _ := work.run_tool(ToolLimits{}, fn [job, work] (out ToolStream) ! {
		assert job.abort(work.id)! == 'marked'
		if _ := out.text('secret', none) {
			assert false
		}
	}, never) {
		assert false
	} else {
		assert err.msg() == stream_closed
	}
}

fn test_tool_output_overlap_and_defensive_bounds() ! {
	assert stream_cost('same', 'same') == 0
	assert stream_cost('ok', 'oké') == 2
	assert stream_cost('old💡abc', '💡abcd') == 1
	assert stream_cost('old💡abc', '✨abc') == 6
	assert stream_cost('x'.repeat(70), 'x'.repeat(68) + '💡') == 4
	assert stream_cost('😎', '') == 0
	job, work := output_invocation()!
	defer { job.close() or {} }
	final := work.run_tool(ToolLimits{ tail: true }, fn (out ToolStream) ! {
		out.text('ok', none)!
		if _ := out.bytes([u8(65)], chord.OutputSkip{ bytes: 1, newlines: 2 }) {
			assert false
		}
		if _ := out.text('no', chord.OutputSkip{ bytes: max_i64 }) {
			assert false
		}
		assert out.retained()!.text == 'ok'
	}, fn (_ ToolFrame) ! {})!
	assert final.text == 'ok'
}

fn blocked_stream(work JobInvocation, captured chan ToolStream, frames chan ToolFrame, started chan bool, release chan bool, fail bool) !ToolFrame {
	return work.run_tool(ToolLimits{ interval_ms: 3600000 }, fn [captured, started] (out ToolStream) ! {
		captured <- out
		out.text('one', none)!
		_ := <-started
		out.text('\ntwo', none)!
	}, fn [frames, started, release, fail] (frame ToolFrame) ! {
		frames <- frame
		if !frame.terminal {
			started <- true
			_ := <-release
			if fail { return error('private progress failure') }
		}
	})!
}

fn test_tool_output_joins_running_delivery_and_fences_late_messages() ! {
	job, work := output_invocation()!
	defer { job.close() or {} }
	for fail in [true, false] {
		captured := chan ToolStream{cap: 1}
		frames := chan ToolFrame{cap: 4}
		started := chan bool{cap: 1}
		release := chan bool{cap: 1}
		call := spawn blocked_stream(work, captured, frames, started, release, fail)
		stream := <-captured
		first := output_frame(frames)!
		assert first.text == 'one' && !first.terminal
		// Wait for the producer to return while the observer is blocked.
		timer := time.new_stopwatch()
		for {
			stream.retained() or { break }
			assert timer.elapsed() < 5 * time.second
			time.sleep(time.millisecond)
		}
		if _ := stream.text('late', none) {
			assert false
		}
		assert frames.len == 0
		release <- true
		if fail {
			if _ := call.wait() {
				assert false
			} else {
				assert err.msg() == stream_closed
			}
		} else {
			final := call.wait()!
			assert final.terminal && final.text == 'one\ntwo'
			assert output_frame(frames)! == final
		}
		assert frames.len == 0
	}
}

fn test_tool_output_timing() ! {
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	job, work := output_invocation()!
	defer { job.close() or {} }
	payload := 'stored\n'.repeat(32768).bytes()
	opts := ToolLimits{ tail: true, max_lines: 2, max_bytes: 24, interval_ms: 100 }
	mut samples := []i64{cap: 100}
	for cycle in 0 .. (if measuring { 110 } else { 1 }) {
		frames := chan ToolFrame{cap: 8}
		clock := time.new_stopwatch()
		value := work.run_tool(opts, fn [payload] (out ToolStream) ! {
			out.bytes(payload, none)!
			out.text('verified\ncomplete\n', chord.OutputSkip{ bytes: 65536, newlines: 256, ends_with_newline: true })!
		}, fn [frames] (frame ToolFrame) ! { frames <- frame })!
		elapsed := clock.elapsed().nanoseconds()
		assert value.text == 'verified\ncomplete\n'
		assert value.dropped_bytes == payload.len + 65536
		assert value.dropped_lines == 32768 + 256
		assert value.terminal
		assert frames.len >= 1
		for frames.len > 0 {
			entry := <-frames
			if frames.len == 0 {
				assert value == entry
			} else {
				assert !entry.terminal
			}
		}
		if cycle >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'bytes':   json2.Any(payload.len + 18)
		'skipped': 65536
		'lines':   2
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
