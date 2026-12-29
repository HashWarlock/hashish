module engine

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.telemetry { RunTrace }
import json2
import rand
import time

// One foreground controller per signed-in product. All requests, reports,
// timers and process exits for an address run on this serial event loop.
struct RoomSupervisor {
	source  MapSource
	idle_ms int
	embedded bool
	automatic bool
	clock   time.StopWatch
mut:
	rooms   []&SupervisedRoom
	closing bool
}

fn (s &RoomSupervisor) now() i64 {
	return s.clock.elapsed().milliseconds()
}

fn (s &RoomSupervisor) admitted(id string) bool {
	if s.embedded {
		s.source.host.call(s.source.root, Operation{
			action: 'vroom.view'
			request: { 'product': json2.Any(s.source.product), 'room': id }
		}) or { return false }
		return true
	}
	scan_turns(s.source, id) or { return false }
	return true
}

// The CLI streams every transition. An embedded supervisor returns the same
// state only to the authenticated caller and never writes to the map console.
fn (mut s RoomSupervisor) command(request SupervisorRequest) ! {
	state := s.transition(request) or { return supervisor_denied(request.id) }
	supervisor_emit(supervisor_state(request.id, state).as_map())!
}

fn (mut s RoomSupervisor) transition(request SupervisorRequest) !chord.WorkerView {
	id := request.id
	kind := request.kind
	mut index := -1
	mut active := 0
	for i, item in s.rooms {
		if item.id == id { index = i }
		if item.route.reserved() { active++ }
	}
	exists := index >= 0
	if kind == 'hold' {
		reserved := exists && s.rooms[index].route.reserved()
		if !contracts.worker_capacity(active, s.rooms.len, exists, reserved) {
			return error('Worker request denied')
		}
	} else if !exists {
		return error('Worker request denied')
	}
	// Release and stop must always remain possible, including after a
	// grant is revoked. All requests that can start a child require a
	// fresh scan under the original principal and reviewed product.
	admitted := kind in ['hold', 'retry', 'status'] && s.admitted(id)
	if !admitted && kind !in ['stop', 'release'] { return error('Worker request denied') }
	if !exists {
		index = s.rooms.len
		s.rooms << &SupervisedRoom{ id: id, route: chord.worker_route(s.idle_ms), embedded: s.embedded }
	}
	mut room := s.rooms[index]
	action := room.route.request(kind, s.now()) or { return error('Worker request denied') }
	room.apply_action(action)
	if room.route.wants_worker() && kind in ['hold', 'retry'] {
		room.launch(s.source, admitted, s.closing, s.now())!
	}
	return room.route.view()
}

fn (mut s RoomSupervisor) stop_all() ! {
	s.closing = true
	for mut room in s.rooms {
		if room.process == none { continue }
		action := room.route.request('stop', s.now())!
		room.apply_action(action)
		room.publish()!
	}
}

fn (mut s RoomSupervisor) poll() !bool {
	return s.poll_workers(false)!
}

// One authorized apply reaches each previously failed address once.
// A live worker, a later failure and a user suspension survive this event.
// Every replacement goes through the normal admission check below.
fn (mut s RoomSupervisor) poll_workers(applied bool) !bool {
	mut active := false
	mut index := 0
	for index < s.rooms.len {
		mut room := s.rooms[index]
		if room.route.forgettable(s.now()) || (s.embedded && !s.automatic && room.route.abandoned(s.now())) {
			s.rooms.delete(index)
			continue
		}
		index++
		if room.process == none {
			if !s.automatic { continue }
			recovered := if applied && s.embedded {
				room.route.recover_rollout(s.now(), s.closing)!
			} else {
				room.route.recover_due(s.now(), s.closing)!
			}
			if !recovered { continue }
			room.publish()!
		} else {
			s.poll_child(mut room)!
		}
		// Only a newly admitted held route can start a replacement. A
		// suspension, expired view or shutdown beats a due timer.
		if !s.closing && room.route.wants_worker() {
			allowed := s.admitted(room.id)
			if allowed {
				room.launch(s.source, allowed, s.closing, s.now())!
				room.publish()!
			} else {
				room.route.request('stop', s.now())!
				if !s.embedded { supervisor_denied(room.id)! }
			}
		}
		if room.process != none { active = true }
	}
	return active
}

fn (s &RoomSupervisor) poll_child(mut room SupervisedRoom) ! {
	// A release can set a deadline shorter than the child's scan
	// backoff. Recheck before polling its final reports. A task
	// claimed during this check will also have sent a busy report.
	now := s.now()
	if room.route.idle_due(now) {
		if pending := scan_turns(s.source, room.id) {
			if pending.len > 0 { room.route.defer_idle(now)! }
		}
	}
	room.pump(now)!
	if room.process == none { room.publish()! }
}

fn (mut s RoomSupervisor) run() ! {
	defer {
		for mut room in s.rooms { room.dispose() }
	}
	supervisor_emit({
		'kind': json2.Any('ready')
	})!
	mut input := SupervisorInput{}
	for {
		if s.closing {
			time.sleep(10 * time.millisecond)
		} else {
			request := input.next()!
			if request.kind == 'shutdown' {
				s.stop_all()!
			} else if request.kind != '' {
				s.command(request)!
			}
		}
		if !s.poll()! && s.closing { return }
	}
}

fn serve_supervisor(root string, policy string, seconds string, automatic bool) ! {
	idle_ms := worker_interval(seconds)!
	source := map_source(root, harness_host(policy))!
	source.host.call(root, Operation{
		action:  'vroom.admit'
		request: {
			'product': json2.Any(source.product)
		}
	})!
	timer := time.new_stopwatch()
	trace := RunTrace{source.root, rand.uuid_v4(), source.host.user}
	trace.event(source.host.actor, 'vroom.supervise', '', 'started', timer)!
	mut supervisor := RoomSupervisor{ source: source, clock: timer, idle_ms: idle_ms, automatic: automatic }
	supervisor.run() or {
		trace.event(source.host.actor, 'vroom.supervise', '', 'failure', timer)!
		return error('Vroom supervisor closed. Check the control pipe and product access.')
	}
	trace.event(source.host.actor, 'vroom.supervise', '', 'success', timer)!
}
