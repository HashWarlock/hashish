module chord

// Replay control from ten actual Chord worker processes against the V
// supervisor. See scripts/reference/worker/capture.py. MIT, see docs/vroom/PI-LICENSE.
import hashish.internal.model { encode, str_field }
import json2

struct ProcessTraces {
	revision string
	trees    map[string]string
	cases    []ProcessTrace
}

struct ProcessTrace {
	name                string
	requested           []WorkerScript
	events              []json2.Any
	outcome             string
	closed              []string
	code                int
	label               string
	local_calls         int @[json: 'localCalls']
	additional_messages int @[json: 'additionalMessages']
}

fn observed_event(name string) !WorkerEventKind {
	return match name {
		'started' { WorkerEventKind.started }
		'ready' { WorkerEventKind.ready }
		'idle' { WorkerEventKind.idle }
		'fatal' { WorkerEventKind.fatal }
		'reloaded' { WorkerEventKind.reloaded }
		'reload_failed' { WorkerEventKind.reload_failed }
		else { return error('Unexpected worker event') }
	}
}

fn observed_advance(mut slot WorkerSlot, kind WorkerEventKind, at i64) !WorkerAction {
	return slot.advance(WorkerEvent{ kind: kind, incarnation: 1, at_ms: at })!
}

fn replay_process(sample ProcessTrace) ! {
	mut slot := WorkerSlot{}
	assert slot.advance(WorkerEvent{ kind: .start, incarnation: 1, scripts: sample.requested })! == .none
	mut kinds := []string{}
	mut at := i64(0)
	mut live := []WorkerScript{}
	for event in sample.events {
		at++
		message := control_of(event) or { return error('Missing Chord worker control') }
		assert envelope(message) == event
		fields := message.as_map()
		kind := observed_event(str_field(fields, 'kind'))!
		kinds << kind.str()
		mut idle := false
		if kind in [.idle, .ready] {
			state := fields['idle']!
			assert state is bool
			idle = state.bool()
		}
		if kind == .idle && !idle && sample.name in ['reload', 'reject'] {
			// Both reference scenarios requested an empty plugin set.
			assert observed_advance(mut slot, .rollout, at)! == .reload
		}
		if kind in [.ready, .reloaded] {
			raw := fields['report']!
			report := uncrossed_report(raw)!
			assert crossed_report(report)! == raw
			if sample.name == 'partial' {
				assert report.failed.len == 1 && report.failed[0].plugin == 'broken'
			} else {
				assert report.failed.len == 0
			}
			if kind == .reloaded {
				assert report.plugins.removed == ['notes']
			}
		}
		if kind in [.fatal, .reload_failed] {
			raw := fields['error']!
			problem := uncrossed(raw)!
			assert crossed(problem) == raw
			if kind == .fatal {
				assert problem.message == 'no [redacted] here'
			} else {
				assert problem.message == 'reload rejected'
			}
		}
		mut runs := map[string]LoadedScript{}
		if kind in [.ready, .reload_failed, .reloaded] {
			raw := fields['runs']!
			live = json2.decode[[]WorkerScript](encode(raw), strict: true)!
			if sample.name in ['empty', 'unloaded'] || kind == .reloaded {
				assert live.len == 0
			} else {
				assert live.len == 1 && live[0] == sample.requested[0]
			}
			runs = start_set_of(live).scripts.clone()
		}
		action := slot.advance(WorkerEvent{ kind: kind, incarnation: 1, at_ms: at, idle: idle, runs: runs })!
		if kind == .fatal {
			assert action == .kill
		} else {
			assert action == .none
		}
		if kind in [.idle, .ready] {
			assert slot.idle_due(at + 300_000) == idle
		}
		if kind in [.ready, .reload_failed, .reloaded] {
			// An identical proposal cannot trigger another reload, even
			// after a rejected replacement or a partial initial load.
			assert slot.advance(WorkerEvent{ kind: .rollout, incarnation: 1, at_ms: at, scripts: live })! == .none
		}
	}
	match sample.name {
		'invoke' {
			assert kinds == ['started', 'ready', 'idle', 'idle']
			assert sample.label == 'S1 v1' && sample.local_calls == 1000 && sample.additional_messages == 0
		}
		'reload' {
			assert kinds == ['started', 'ready', 'idle', 'reloaded', 'idle']
		}
		'reject' {
			assert kinds == ['started', 'ready', 'idle', 'reload_failed', 'idle']
		}
		'startup' {
			assert kinds == ['started']
		}
		'fatal' {
			assert kinds == ['fatal']
		}
		else {
			assert kinds == ['started', 'ready']
		}
	}
	if sample.name == 'fatal' {
		assert sample.closed.len == 0 && sample.code == 1
	} else {
		assert sample.closed == ['store', 'host'] && sample.code == 0
		if sample.name in ['signal', 'disconnect'] {
			assert observed_advance(mut slot, .link_closed, at + 1)! == .none
		} else {
			assert observed_advance(mut slot, .stop, at + 1)! == .shutdown
		}
	}
	assert slot.advance(WorkerEvent{ kind: .exited, incarnation: 1, at_ms: at + 2, exit_code: sample.code })! == .none
	assert slot.awaiting_settlement()
	if _ := slot.advance(WorkerEvent{ kind: .start, incarnation: 2, at_ms: at + 2 }) {
		assert false, 'Replacement admitted before settlement'
	}
	result := observed_advance(mut slot, .settled, at + 3)!
	assert result.str() == sample.outcome
	assert !slot.awaiting_settlement()
	assert (slot.status() == .failed) == (result == .failed)
	if result != .failed {
		assert slot.advance(WorkerEvent{ kind: .start, incarnation: 2, at_ms: at + 4 })! == .none
		for kind in [WorkerEventKind.started, .ready, .idle, .fatal, .exited] {
			if _ := observed_advance(mut slot, kind, at + 4) {
				assert false, 'Old process altered replacement'
			}
		}
		assert slot.status() == .starting
	}
	println('Checked ' + sample.name + ' ' + kinds.len.str() + ' events ' + result.str())
}

fn test_pinned_worker_control_from_child_processes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/worker-process.json').to_string()
	reference := json2.decode[ProcessTraces](raw, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert reference.trees['chord'] == 'e43602b22e70d243ff5880b5433169ff46f03e60'
	assert reference.cases.map(it.name) == ['empty', 'invoke', 'startup', 'signal', 'disconnect',
		'reload', 'reject', 'unloaded', 'partial', 'fatal']
	for sample in reference.cases {
		replay_process(sample)!
	}
}
