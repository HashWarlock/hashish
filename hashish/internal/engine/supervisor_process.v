module engine

import hashish.internal.chord
import hashish.internal.extensions
import hashish.internal.model { digest }
import hashish.internal.nativeprocess
import json2
import os

// An extra restriction across the spawn boundary, never a credential. The
// child must independently sign in and pass the same checks as its parent.
fn supervisor_binding(source MapSource, id string) string {
	return digest(json2.Any([json2.Any(source.product), json2.Any(id), json2.Any(source.host.user),
		json2.Any(source.host.actor), json2.Any(source.host.approval)]))
}

// Start the installed CLI directly, with enough environment to reach the
// system credential store and the approved product. Do not copy the entire
// launcher environment (provider keys, publish grants or plugin settings).
fn supervisor_env(source MapSource, id string) map[string]string {
	mut env := {
		'HASHISH_ROOM_BINDING':    supervisor_binding(source, id)
		'HASHSTACK_AGENT':         source.host.actor
		'HASHSTACK_POLICY_SHA256': source.host.approval
	}
	for key in ['PATH', 'HOME', 'TMPDIR', 'TEMP', 'TMP', 'USERPROFILE', 'SystemRoot', 'LOCALAPPDATA',
		'APPDATA', 'XDG_RUNTIME_DIR', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'DBUS_SESSION_BUS_ADDRESS',
		'HASHSTACK_ISSUER', 'HASHSTACK_CLIENT_ID', 'HASHSTACK_OAUTH_ORIGINS', 'CURL_CA_BUNDLE',
		'SSL_CERT_FILE', 'SSL_CERT_DIR', 'HASHISH_EXTENSIONS_DIR'] {
		value := os.getenv(key)
		if value != '' { env[key] = value }
	}
	return env
}

fn supervisor_args(source MapSource, id string) []string {
	mut args := ['vroom', 'worker', id, '--root=' + source.root]
	if source.host.path != '' { args << '--policy=' + source.host.path }
	return args
}

struct SupervisedRoom {
	id       string
	embedded bool
mut:
	route       chord.WorkerRoute
	process     ?&nativeprocess.RoomProcess
	input       ?extensions.RoomInput
	output      ChildOutput
	terminating bool
}

fn (room &SupervisedRoom) publish() ! {
	if room.embedded { return }
	supervisor_emit(supervisor_state(room.id, room.route.view()).as_map())!
}

fn (mut room SupervisedRoom) launch(source MapSource, admitted bool, closing bool, now i64) ! {
	if room.process != none { return error('Room already running') }
	room.route.begin(admitted, closing, now)!
	room.output = ChildOutput{}
	room.terminating = false
	stage := extensions.new_room_input() or {
		room.route.reaped(room.route.view().generation, 1, now)!
		return
	}
	room.input = stage
	mut env := supervisor_env(source, room.id)
	env['HASHISH_ROOM_INPUT_ID'] = stage.id
	launch := if room.embedded { nativeprocess.launch_map_room } else { nativeprocess.launch_room }
	room.process = launch(supervisor_args(source, room.id), env) or {
		room.dispose()
		room.route.reaped(room.route.view().generation, 1, now)!
		return
	}
}

fn (mut room SupervisedRoom) apply_action(action chord.WorkerAction) {
	mut child := room.process or { return }
	match action {
		.shutdown { child.shutdown() }
		.kill {
			room.terminating = true
			child.kill()
		}
		else {}
	}
}

fn (mut room SupervisedRoom) dispose() {
	if mut child := room.process {
		child.close()
		room.process = none
	}
	if stage := room.input {
		stage.cleanup() or { eprintln('Vroom worker temporary input cleanup failed') }
		room.input = none
	}
}

// Pump one bounded read per address per turn. Never report an exited
// generation until the process and its pipes are gone. In particular a
// successor cannot take its address while the prior writer can still run.
fn (mut room SupervisedRoom) pump(now i64) ! {
	mut child := room.process or { return }
	generation := room.route.view().generation
	alive, chunk, _ := child.poll() or {
		room.dispose()
		room.route.reaped(generation, 1, now)!
		return
	}
	if !alive {
		code := child.finish()
		complete := room.output.buffer.len == 0
		room.route.process_exited(generation, if complete { code } else { 1 },
			complete && child.ended_by_signal(), now)!
		room.dispose()
		room.route.settled(generation, now)!
		return
	}
	if room.terminating { return }
	if chunk != '' && room.route.view().status != .stopping {
		reports := room.output.receive(chunk) or {
			room.apply_action(room.route.report(generation, .fatal, false, now)!)
			return
		}
		for report in reports {
			before := room.route.view()
			action := room.route.report(generation, report.kind, report.idle, now) or {
				room.apply_action(room.route.report(generation, .fatal, false, now)!)
				return
			}
			room.apply_action(action)
			// One read may contain both busy and idle. Preserve their order.
			if room.route.view() != before { room.publish()! }
			if room.terminating { return }
		}
	}
	// A dead leader's remaining stream bytes are still being drained.
	// A live child that dropped its control link gets one grace period.
	if child.observed_exit() { return }
	previous := room.route.view()
	if child.control_closed() {
		room.route.link_ended(generation, false, false, now)!
	}
	room.apply_action(room.route.tick(now)!)
	if room.route.view() != previous { room.publish()! }
}
