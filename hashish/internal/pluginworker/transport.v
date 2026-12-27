module pluginworker

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { argument_snapshot, field, str_field, strings_any }
import json2
import time

// Only parent-issued nonces correlate frames. A peer cannot authorize a
// replacement or change the approved member list in its ready report.
fn decode_frame(raw string, members []string) !(int, string, string) {
	if raw.contains_any('\r\n\x00') { return error(unavailable) }
	obj, complete := argument_snapshot(raw)!
	if !complete { return error(unavailable) }
	if data := chord.control_of(json2.Any(obj)) {
		if obj.len != 1 || data !is map[string]json2.Any { return error(unavailable) }
		body := data.as_map()
		id := str_field(body, 'id')
		match str_field(body, 'kind') {
			'started' {
				if body.len == 2 { return 1, id, '' }
			}
			'ready' {
				if body.len == 4 && field(body, 'idle') == json2.Any(true)
					&& field(body, 'members') == json2.Any(strings_any(members)) {
					return 2, id, ''
				}
			}
			'idle' {
				if body.len == 3 {
					if field(body, 'idle') == json2.Any(false) { return 3, id, '' }
					if field(body, 'idle') == json2.Any(true) { return 5, id, '' }
				}
			}
			else {}
		}
		return error(unavailable)
	}
	if obj.len != 2 || field(obj, 'result') !is string {
		return error(unavailable)
	}
	result := str_field(obj, 'result')
	if result.len > 2048 || result.contains_u8(0) { return error(unavailable) }
	return 4, str_field(obj, 'id'), result
}

fn (mut s Session) report(kind int) ! {
	spec := s.grant.plugin
	mut runs := map[string]chord.LoadedScript{}
	event := match kind {
		1 { chord.WorkerEventKind.started }
		2 {
			runs[spec.name] = chord.LoadedScript{ digest: spec.digest, dir: spec.name }
			chord.WorkerEventKind.ready
		}
		3, 5 { chord.WorkerEventKind.idle }
		else { return error(unavailable) }
	}
	action := s.slot.advance(chord.WorkerEvent{
		kind:        event
		incarnation: 1
		at_ms:       s.clock.elapsed().milliseconds()
		runs:        runs
		idle:        kind in [2, 5]
	})!
	if action != .none { return error(unavailable) }
}

// stderr and stdout are separate pipes. Receiving the last control
// frame does not imply that the preceding diagnostics were drained.
fn (mut s Session) quiet(clock time.StopWatch, bytes int, prior int) !int {
	mut diagnostics := prior
	for {
		live, extra, dropped := s.child.poll()!
		diagnostics += dropped
		if extra != '' || !contracts.plugin_budget(clock.elapsed().milliseconds(),
			s.grant.plugin.timeout_ms, bytes, diagnostics, live) || !s.current() {
			return error(unavailable)
		}
		if dropped == 0 { return diagnostics }
	}
	return error(unavailable)
}

fn (mut s Session) exchange(line string, ticket string, member string, start i64, lease i64) !string {
	clock := time.new_stopwatch()
	calling := member != ''
	timeout := s.grant.plugin.timeout_ms
	mut diagnostics := s.quiet(clock, 0, 0)!
	if !contracts.plugin_publish(start, time.now().unix(), lease, lease, !s.current())
		|| !s.child.send_frame(line) {
		return error(unavailable)
	}
	mut total := 0
	mut buffer := ''
	mut answer := ''
	count := if calling { 3 } else { 2 }
	mut index := 0
	for index < count {
		live, block, dropped := s.child.poll()!
		total += block.len
		diagnostics += dropped
		if !contracts.plugin_budget(clock.elapsed().milliseconds(), timeout, total, diagnostics, live)
			|| !s.current() {
			return error(unavailable)
		}
		if block == '' {
			time.sleep(time.millisecond)
			continue
		}
		buffer += block
		for {
			end := buffer.index_u8(10)
			if end < 0 { break }
			if end < 1 || end >= 4096 { return error(unavailable) }
			raw := if buffer[end - 1] == 13 { buffer[..end - 1] } else { buffer[..end] }
			buffer = buffer[end + 1..]
			kind, id, result := decode_frame(raw, s.grant.plugin.members)!
			if !contracts.plugin_frame(calling, index, kind, id == ticket) {
				return error(unavailable)
			}
			if kind == 4 {
				answer = result
			} else {
				s.report(kind)!
			}
			index++
		}
		if buffer.len >= 4096 { return error(unavailable) }
	}
	if buffer != '' { return error(unavailable) }
	// The peer must remain idle and connected. Never reuse a queued frame.
	s.quiet(clock, total, diagnostics)!
	current := s.grant.lease(member)
	if !contracts.plugin_publish(start, time.now().unix(), lease, current, !s.current())
		|| clock.elapsed().milliseconds() >= timeout {
		return error(unavailable)
	}
	return answer
}

// Give the SDK time to run registered closers on an orderly shutdown.
// A failed exchange never sends another request. The native owner always
// reaps the process group or Job before releasing the address.
fn (mut s Session) release(graceful bool) {
	defer { release_address(s.address) }
	action := s.slot.advance(chord.WorkerEvent{
		kind:        if graceful { chord.WorkerEventKind.stop } else { chord.WorkerEventKind.fatal }
		incarnation: 1
		at_ms:       s.clock.elapsed().milliseconds()
	}) or { chord.WorkerAction.kill }
	mut status := -1
	if action == .shutdown && s.child.send_frame('{"chord.workers":{"kind":"shutdown"}}\n') {
		s.child.shutdown()
		timer := time.new_stopwatch()
		mut diagnostics := 0
		for timer.elapsed() < 3 * time.second {
			alive, data, dropped := s.child.poll() or { break }
			diagnostics += dropped
			if data != '' || diagnostics > 65536 { break }
			if !alive {
				status = s.child.finish()
				break
			}
			time.sleep(time.millisecond)
		}
	}
	s.child.close()
	if base := s.base { base.reaped() }
	s.slot.advance(chord.WorkerEvent{
		kind:        .exited
		incarnation: 1
		at_ms:       s.clock.elapsed().milliseconds()
		exit_code:   status
	}) or { return }
	s.slot.advance(chord.WorkerEvent{ kind: .settled, incarnation: 1, at_ms: s.clock.elapsed().milliseconds() }) or {}
}
