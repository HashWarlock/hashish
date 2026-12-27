module main

import hashish
import json2
import os
import rand
import time

// Only the host supplies code. A message selects an existing delivery route.
fn main() {
	run() or {
		eprintln('Release review failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-review-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	tools := [
		hashish.VroomTaskTool{
			name: 'review'
			version: 1
			signal: 'release.review'
			key: 'decision'
			accept: fn (input json2.Any) bool {
				return input is string && input.str() == 'Billing'
			}
			validate: fn (payload json2.Any) bool {
				return payload is bool
			}
			finish: fn (input json2.Any, payload json2.Any) !json2.Any {
				return json2.Any(input.str() + if payload.bool() { ' approved' } else { ' held' })
			}
		},
	]
	session := hashish.open_vroom_tasks(root, 'release', 'create', 'demo', tools)!
	defer { session.close() }
	session.exchange('{"op":"start","requestId":"billing","policy":"any","calls":[{"key":"signoff","tool":"review","match":"review-1","input":"Billing"}]}')!
	// A real application authenticates and authorizes the sender first.
	event := '{"match":"review-1","payload":true}'
	if session.ingest(event)!.str() != 'delivered' { return error('Missing delivery') }
	session.close()

	resumed := hashish.open_vroom_tasks(root, 'release', 'write', 'demo', tools)!
	defer { resumed.close() }
	if resumed.ingest(event)!.str() != 'duplicate' { return error('Unexpected retry') }

	// This host declines the timer. Let the native fallback prompt the next step.
	timers := hashish.vroom_host_timers(fn (_ fn (), _ i64, _ bool) !hashish.VroomTimerRegistration {
		return hashish.VroomTimerRegistration{}
	}, fn (_ string) {})
	ready := chan bool{cap: 1}
	alarm := timers.foreground(fn [ready] () { ready <- true }, 1)
	defer { alarm.cancel() }
	select {
		_ := <-ready {}
		5 * time.second { return error('Timeout') }
	}
	step := '{"op":"step","requestId":"billing"}'
	reply := resumed.exchange(step)!
	task := reply.as_map()['task']!
	result := task.as_map()['results']!.as_map()['signoff']!
	if result.str() != 'Billing approved' || resumed.exchange(step)! !is json2.Null {
		return error('Unexpected result')
	}
	println(result.str())
}
