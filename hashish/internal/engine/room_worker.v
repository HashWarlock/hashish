module engine

// One authenticated room worker per process. The launcher chooses the room,
// signed-in user and product locally. Stdin is a control pipe, never an
// authority for those choices, a script, a task, or the address lock.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import hashish.internal.telemetry { RunTrace }
import json2
import os
import rand
import time

fn worker_interval(value string) !int {
	if value.len == 0 || value.len > 5 || !value.bytes().all(it.is_digit())
		|| !contracts.worker_idle_seconds(value.int()) {
		return error('Expected an idle limit of 1 to 86400 seconds')
	}
	return value.int() * 1000
}

enum WorkerCommand {
	wait
	shutdown
	reload
}

// Accept only two small messages, one per line. Count separators as well as
// keys because a JSON map alone loses duplicate keys. No accepted key or
// value contains a literal colon. Limit nesting before decoding.
fn worker_command(line string) !WorkerCommand {
	if line.len > 1024 || line.count('{') != 2 || line.count('[') > 1 {
		return error('Invalid worker control')
	}
	raw := parse_json(line)!
	message := chord.control_of(raw) or { return error('Missing worker envelope') }
	if raw.as_map().len != 1 || message !is map[string]json2.Any {
		return error('Invalid worker envelope')
	}
	body := message.as_map()
	kind := str_field(body, 'kind')
	if kind == 'shutdown' && body.len == 1 && line.count(':') == 2 { return .shutdown }
	if kind == 'reload' && body.len == 2 && line.count(':') == 3 {
		scripts := field(body, 'scripts')
		if scripts is []json2.Any && scripts.as_array().len == 0 { return .reload }
	}
	return error('Unsupported worker message')
}

struct WorkerInput {
mut:
	buffer string
}

fn (mut pipe WorkerInput) next() !WorkerCommand {
	if !pipe.buffer.contains('\n') {
		chunk, eof := nativeprocess.link_input()!
		if eof {
			if pipe.buffer != '' { return error('Truncated worker control') }
			return .shutdown
		}
		pipe.buffer += chunk
	}
	end := pipe.buffer.index('\n') or {
		if pipe.buffer.len > 1024 { return error('Oversized worker control') }
		return .wait
	}
	line := pipe.buffer[..end]
	pipe.buffer = pipe.buffer[end + 1..]
	return worker_command(line)!
}

fn send_worker_event(message map[string]json2.Any) ! {
	mut output := os.stdout()
	output.writeln(encode(chord.envelope(json2.Any(message))))!
	output.flush()
}

struct RoomWorker {
	source  MapSource
	room    string
	clock   time.StopWatch
	managed bool
mut:
	slot chord.WorkerSlot
	idle bool
}

fn (mut worker RoomWorker) advance(kind chord.WorkerEventKind) !chord.WorkerAction {
	// Each process controls a single incarnation. The cross-process address
	// lock is held through the final synchronous task and its audit.
	return worker.slot.advance(chord.WorkerEvent{
		kind:        kind
		incarnation: 1
		at_ms:       worker.clock.elapsed().milliseconds()
		idle:        worker.idle
	})!
}

fn (mut worker RoomWorker) flip(idle bool) ! {
	if worker.idle == idle { return }
	worker.idle = idle
	worker.advance(.idle)!
	send_worker_event({
		'kind': json2.Any('idle')
		'idle': idle
	})!
}

// The native worker runs brokered tasks only. Like workerMain without a
// loaded plugin runtime, answer empty reloads explicitly. Accept no code.
fn (mut worker RoomWorker) reload() ! {
	was_idle := worker.idle
	worker.flip(false)!
	send_worker_event({
		'kind':  json2.Any('reload_failed')
		'error': chord.crossed(chord.WorkerError{ message: 'worker: plugins.load was never called' })
		'runs':  json2.Any(map[string]json2.Any{})
	})!
	worker.flip(was_idle)!
}

fn (mut worker RoomWorker) run(initial []json2.Any) ! {
	worker.advance(.start)!
	worker.advance(.started)!
	send_worker_event({
		'kind': json2.Any('started')
	})!
	mut pending := initial.clone()
	worker.idle = pending.len == 0
	worker.advance(.ready)!
	send_worker_event({
		'kind':   json2.Any('ready')
		'idle':   worker.idle
		'report': chord.crossed_report(chord.WorkerReport{})!
		'runs':   json2.Any(map[string]json2.Any{})
	})!
	mut pipe := WorkerInput{}
	mut delay := 1000
	mut scan_at := worker.clock.elapsed().milliseconds() + delay
	mut waiting_since := i64(-1)
	mut reloads := 0
	for {
		// Read between individual claims, even within a discovery batch.
		// A stop never interrupts a durable write or admits another task.
		match pipe.next()! {
			.shutdown {
				worker.advance(.stop)!
				break
			}
			.reload {
				reloads++
				if reloads > 8 { return error('Too many consecutive worker reloads') }
				worker.reload()!
				waiting_since = -1
				continue
			}
			.wait {}
		}
		now := worker.clock.elapsed().milliseconds()
		if pipe.buffer != '' {
			if waiting_since < 0 { waiting_since = now }
			if now - waiting_since >= 5000 { return error('Worker control timeout') }
			continue
		}
		waiting_since = -1
		reloads = 0
		if pending.len == 0 && (now >= scan_at || (!worker.managed && worker.slot.idle_due(now))) {
			// Recheck access and the queue at the idle boundary. A turn
			// submitted in the last polling interval keeps the worker up.
			pending = scan_turns(worker.source, worker.room)!
			if pending.len == 0 {
				if !worker.managed && worker.advance(.tick)! == .shutdown { break }
				delay = int_min(5000, delay * 2)
				scan_at = worker.clock.elapsed().milliseconds() + delay
			} else {
				worker.flip(false)!
			}
			continue
		}
		if pending.len == 0 { continue }
		run_candidate(worker.source, pending.pop_left())
		$if !windows {
			if worker.managed && nativeprocess.room_interrupted() {
				// The claim settled. Let the supervisor retire the whole
				// process group before another task can start.
				return error('Managed extension interrupted')
			}
		}
		if pending.len == 0 {
			worker.flip(true)!
			delay = 1000
			scan_at = worker.clock.elapsed().milliseconds() + delay
		}
	}
	worker.advance(.exited)!
	worker.advance(.settled)!
}

fn start_room_worker(root string, policy string, room string, idle_ms int) ! {
	source := map_source(root, harness_host(policy))!
	clock := time.new_stopwatch()
	trace := RunTrace{source.root, rand.uuid_v4(), source.host.user}
	trace.event(source.host.actor, 'vroom.worker', '', 'started', clock)!
	run_room_worker(source, room, idle_ms) or {
		trace.event(source.host.actor, 'vroom.worker', '', 'failure', clock)!
		return err
	}
	trace.event(source.host.actor, 'vroom.worker', '', 'success', clock)!
}

fn run_room_worker(source MapSource, room string, idle_ms int) ! {
	// The parent binds its signed-in principal and address. A sign-in
	// change between admission and child startup must fail closed.
	binding := os.getenv('HASHISH_ROOM_BINDING')
	if binding != '' && binding != supervisor_binding(source, room) {
		return error('Worker identity changed')
	}
	$if !windows {
		if binding != '' { nativeprocess.enter_room_group()! }
	}
	// Verify the room exists and the principal has permission before
	// creating any lock file. Claims always recheck this scan's results.
	initial := scan_turns(source, room)!
	mut owner := chord.lock_worker(source.root, source.product, room, source.host.actor, source.host.user)!
	defer { owner.release() }
	mut worker := RoomWorker{
		source:  source
		room:    room
		clock:   time.new_stopwatch()
		slot:    chord.WorkerSlot{ idle_ms: idle_ms }
		managed: binding != ''
	}
	worker.run(initial)!
}

fn serve_room_worker(root string, policy string, room string, seconds string) ! {
	if !roomfs.valid_room(room) { return error('Expected a Vroom ID') }
	idle_ms := worker_interval(seconds)!
	start_room_worker(root, policy, room, idle_ms) or {
		// Do not expose the underlying identity, path or provider error.
		send_worker_event({
			'kind':  json2.Any('fatal')
			'error': chord.crossed(chord.WorkerError{ message: 'Vroom worker unavailable', code: 'unavailable' })
		}) or {}
		return error('Vroom worker unavailable. Check access, room ownership and control input.')
	}
}
