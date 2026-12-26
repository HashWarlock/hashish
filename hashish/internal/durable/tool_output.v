module durable

import encoding.utf8
import encoding.utf16
import hashish.internal.chord
import hashish.internal.contracts
import sync
import time

// The host selects limits and registers both callbacks. No tool name,
// actor, path, credential or grant is read from untrusted tool output.
pub struct ToolLimits {
pub:
	max_bytes   int = 51200
	max_lines   int = 2000
	tail        bool
	interval_ms int = 100
}

pub struct ToolFrame {
pub:
	text          string
	dropped_bytes i64
	dropped_lines i64
	terminal      bool
	warning       string
}

@[noinit]
pub struct ToolStream {
	state    &ToolStreamState
	schedule &chord.Progress
}

// All copies refer to one attempt. The gate protects the decoder and
// the decision to take a snapshot. It is never held over a user callback.
@[heap]
struct ToolStreamState {
	gate    &sync.Mutex = sync.new_mutex()
	job     JobInvocation
	deliver fn (ToolFrame) ! @[required]
	options ToolLimits
mut:
	phase    int = 1
	buffer   chord.OutputBuffer
	previous string
}

const stream_closed = 'Tool output unavailable'
const stream_failed = 'Tool callback failed'

fn (s &ToolStreamState) open_for(event int) int {
	return contracts.tool_stream_step(s.phase, !s.job.aborted(), event)
}

pub fn (s ToolStream) limits() ToolLimits {
	return s.state.options
}

pub fn (s ToolStream) retained() !ToolFrame {
	mut state := s.state
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.open_for(1) == 0 { return error(stream_closed) }
	return state.frame(false)!
}

// Break up a large delivery before retention. A full head and the
// tail's one-chunk lookbehind can keep at most one extra piece each.
const output_piece = 16384

pub fn (s ToolStream) text(chunk string, skipped ?chord.OutputSkip) ! {
	if !utf8.validate_str(chunk) { return error('Invalid tool text') }
	s.push(chunk, skipped)!
}

pub fn (s ToolStream) bytes(chunk []u8, skipped ?chord.OutputSkip) ! {
	s.push(chunk, skipped)!
}

fn (s ToolStream) push[T](chunk T, skipped ?chord.OutputSkip) ! {
	mut state := s.state
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.open_for(1) == 0 { return error(stream_closed) }
	gap := skipped or { chord.OutputSkip{} }
	if !contracts.tool_counter_room(state.buffer.observed_bytes(), chunk.len, gap.bytes) {
		return error('Output counter overflow')
	}
	mut at := 0
	mut changed := false
	for {
		mut end := at + int_min(chunk.len - at, output_piece)
		omitted := if at == 0 { skipped } else { ?chord.OutputSkip(none) }
		$if T is string {
			for end < chunk.len && (chunk[end] & 0xc0) == 0x80 { end-- }
			changed = state.buffer.push_text(chunk[at..end], omitted)! || changed
		} $else {
			changed = state.buffer.push_bytes(chunk[at..end], omitted)! || changed
		}
		if end == chunk.len { break }
		at = end
	}
	if changed {
		mut schedule := s.schedule
		schedule.mark()
	}
}

fn (mut s ToolStreamState) frame(terminal bool) !ToolFrame {
	snapshot := s.buffer.snapshot()!
	mut warning := ''
	if terminal && snapshot.dropped_bytes > 0 {
		place := if s.options.tail { 'end' } else { 'beginning' }
		warning = 'Output truncated to its ${place}: ${snapshot.dropped_lines} lines, ${snapshot.dropped_bytes} bytes dropped'
	}
	return ToolFrame{snapshot.text, snapshot.dropped_bytes, snapshot.dropped_lines, terminal, warning}
}

// Pi's delta overlap searches the last 65,536 UTF-16 units with two
// probes, each limited to eight candidates. The charge is in UTF-8 bytes.
fn stream_cost(previous string, current string) int {
	if current.starts_with(previous) {
		return contracts.tool_charge(current.len, previous.len)
	}
	if current.len == 0 { return 0 }
	a := utf16.encode(previous)
	b := utf16.encode(current)
	first := int_max(0, a.len - 65536)
	for probe in [int_min(b.len, 64), 1] {
		mut tried := 0
		for i := first; i <= a.len - probe; i++ {
			if a[i] != b[0] || a[i..i + probe] != b[..probe] { continue }
			tried++
			if tried > 8 { break }
			n := a.len - i
			if n <= b.len && a[i..] == b[..n] {
				return contracts.tool_charge(current.len, utf16.decode(b[..n]).len)
			}
		}
		if probe == 1 { break }
	}
	return current.len
}

fn (mut s ToolStreamState) capture() ![]ToolFrame {
	s.gate.lock()
	defer { s.gate.unlock() }
	// A queued callback that has not started when the tool returns is
	// covered by the final snapshot. A running callback is joined below.
	if s.phase == 2 { return [] }
	if s.open_for(2) == 0 { return error(stream_closed) }
	return [s.frame(false)!]
}

fn (mut s ToolStreamState) stop() {
	s.gate.lock()
	s.phase = 0
	s.gate.unlock()
}

fn (mut s ToolStreamState) drain() ! {
	s.gate.lock()
	defer { s.gate.unlock() }
	s.phase = s.open_for(3)
	if s.phase == 0 { return error(stream_closed) }
	s.buffer.end()!
}

fn (mut s ToolStreamState) terminal() !ToolFrame {
	s.gate.lock()
	defer { s.gate.unlock() }
	s.phase = s.open_for(4)
	if s.phase == 0 { return error(stream_closed) }
	return s.frame(true)!
}

// Only a live, registered job body may invoke the supplied implementation.
// A callback error ends the stream without revealing exception details.
pub fn (work JobInvocation) run_tool(options ToolLimits, execute fn (ToolStream) !, deliver fn (ToolFrame) !) !ToolFrame {
	if work.step != 2 || work.aborted() || !contracts.tool_window(options.max_bytes, options.max_lines, options.interval_ms) {
		return error(stream_closed)
	}
	buffer := chord.output_buffer(chord.OutputLimits{
		max_bytes: options.max_bytes
		max_lines: options.max_lines
		retain:    if options.tail { .tail } else { .head }
	})!
	mut state := &ToolStreamState{ job: work, options: options, buffer: buffer, deliver: deliver }
	mut schedule := chord.new_progress(fn [mut state] () !int {
		frames := state.capture()!
		if frames.len == 0 { return 0 }
		frame := frames[0]
		state.deliver(frame)!
		cost := stream_cost(state.previous, frame.text)
		state.previous = frame.text
		return cost
	}, fn [mut state] (_ IError) {
		state.stop()
	}, time.Duration(options.interval_ms) * time.millisecond)
	defer { state.stop() }
	execute(ToolStream{state, schedule}) or {
		state.stop()
		schedule.stop()
		return error(stream_failed)
	}
	state.drain() or {
		state.stop()
		schedule.stop()
		return error(stream_closed)
	}
	schedule.stop()
	final := state.terminal()!
	deliver(final) or { return error(stream_failed) }
	return final
}
