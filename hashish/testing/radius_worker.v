module testing

import context
import hashish.internal.model { field }
import json2

// The two ownership bits and actual target rows are the durable work
// list. Wakes only request another scan. A stop never needs to persist
// a job, and a reload never borrows access from the previous binding.
@[heap]
struct RadiusWorker {
	wake chan bool = chan bool{cap: 1}
	done chan bool = chan bool{cap: 1}
mut:
	started bool
}

fn (worker &RadiusWorker) signal() {
	select {
		worker.wake <- true {
		}
		else {
		}
	}
}

// Call under the directory gate. Test fixtures may hold the worker to
// exercise the interval between a switch write and a crash.
fn (d &PeopleDirectory) schedule_radius() {
	if !d.config.radius || d.config.hold_radius || d.registry.closed { return }
	mut worker := d.radius_worker
	if !worker.started {
		worker.started = true
		spawn d.radius_loop()
	}
	worker.signal()
}

fn (d &PeopleDirectory) radius_loop() {
	defer { d.radius_worker.done <- true }
	ctx := context.background()
	for {
		_ := <-d.radius_worker.wake
		d.gate.lock()
		live := d.delivery_live(ctx)
		d.gate.unlock()
		if !live { return }
		for target in radius_targets {
			d.radius_turn(target.control.field, .pass, false, Actor{}, ctx) or {
				// A refused pass needs a change, never a busy loop.
				// Its public reason is recorded under the writer gate.
				continue
			}
		}
	}
}

fn radius_failure(message string) string {
	return match message {
		'invalid/keptArchived', 'forbidden/policyKept', 'forbidden/policyLocked',
		'forbidden/policyInvalid',
		'forbidden/policyNoMake', 'forbidden/policyNotListed', 'forbidden/policyNotAllowed' {
			message
		}
		else { unavailable }
	}
}

fn (d &PeopleDirectory) radius_changes(view &PeopleView, put map[string]json2.Any, remove []string) {
	if !d.config.radius || d.config.hold_radius { return }
	if policy_version_key in put || remove.any(it.starts_with('archive/')) {
		d.schedule_radius()
		return
	}
	if view.radius_intent != none { return }
	for key in remove {
		if !key.starts_with('thing/') { continue }
		row := view.before.docs[key] or { continue }
		if field(row.as_map(), 'kind').str() in ['pi.mcp.server', 'pi.radius.models'] {
			d.schedule_radius()
			return
		}
	}
}
