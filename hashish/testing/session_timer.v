module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field }
import time

// The timer carries no authorization or directory contents across wakes.
// A changed deadline wakes the one worker. Every deletion rereads Chord
// under the same gate as a renewal and is subject to its revision check.
@[heap]
struct GrantTimer {
	wake chan bool = chan bool{cap: 1}
	done chan bool = chan bool{cap: 1}
mut:
	started bool
	end     i64
}

fn (timer &GrantTimer) signal() {
	select {
		timer.wake <- true {
		}
		else {
		}
	}
}

fn (v &PeopleView) nearest_end() !i64 {
	mut nearest := i64(0)
	for key, doc in v.docs {
		request := key.starts_with('request/') && !question_closed(doc.as_map())
		if !request && !key.starts_with('elevation/') { continue }
		due := people_time(field(doc.as_map(), if request { 'expiresAt' } else { 'until' }))!
		if due > 0 && (nearest == 0 || due < nearest) { nearest = due }
	}
	return nearest
}

fn (mut v PeopleView) sweep_elevations() !int {
	mut count := 0
	for key in v.docs.keys() {
		if !key.starts_with('elevation/') { continue }
		if v.elevation_phase(v.row(key)!)! == 0 {
			v.tell_end(v.row(key)!, Actor{}, false, true, false)!
			v.docs.delete(key)
			count++
			if count == 128 { break }
		}
	}
	return count
}

fn (d &PeopleDirectory) schedule_grants(end i64) {
	if d.config.now != none { return }
	mut timer := d.timer
	if end == timer.end { return }
	timer.end = end
	if !timer.started {
		timer.started = true
		spawn d.grant_loop()
	} else {
		timer.signal()
	}
}

// Cap each batch so Chord's per-commit edit bound still holds at startup.
fn (d &PeopleDirectory) expire_due(ctx context.Context, opening bool) !int {
	mut total := 0
	for {
		if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
			return error(unavailable)
		}
		mut v := d.load(false)!
		mut count := if opening && v.docs.keys().any(it.starts_with('detached/')) {
			v.sweep_cuts()
		} else {
			0
		}
		if count == 0 { count = v.sweep_elevations()! }
		if count == 0 && d.settings.request_restore == '' && v.sweep_questions()! > 0 {
			v.validate()!
			d.publish(v, ctx)!
			continue
		}
		if count == 0 {
			d.schedule_grants(v.nearest_end()!)
			return total
		}
		v.validate()!
		d.publish(v, ctx)!
		total += count
	}
	return total
}

fn (d &PeopleDirectory) grant_loop() {
	timer := d.timer
	defer { timer.done <- true }
	for {
		d.gate.lock()
		if d.registry.closed {
			d.gate.unlock()
			return
		}
		mut wait := contracts.session_delay(time.now().unix_milli(), timer.end)
		if wait == 0 {
			d.expire_due(context.background(), false) or { wait = 250 }
			if d.settings.request_restore != '' { wait = 250 }
		}
		d.gate.unlock()
		if wait < 0 {
			_ := <-timer.wake
		} else if wait > 0 {
			select {
				_ := <-timer.wake {
				}
				wait * time.millisecond {
				}
			}
		}
	}
}

// Synthetic clocks advance only when the test says so. The live host
// uses the same sweep at startup and on every nearest deadline.
pub fn (t TestThings) expire_elevations(ctx context.Context) !int {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.expire_due(ctx, false)!
}
