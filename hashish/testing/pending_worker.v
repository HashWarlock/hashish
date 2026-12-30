module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, render, str_field }
import json2
import time

pub struct PendingStats {
pub mut:
	commit_offers int
	tries         int
	failures      int
	waits         int
	unreadable    int
	interrupted   int
	abandoned     int
	removals      int
	removed       int
	running       int
}

struct RetryWindow {
	delay int
	at    i64
}

@[heap]
struct MakeJobs {
	wake chan bool = chan bool{cap: 1}
mut:
	started bool
	version u64
	spaces  map[string]WorkspaceHandler
	active  map[string]context.CancelFn
	waiting map[string]u64
	paused  map[string]u64
	retry   map[string]RetryWindow
	stats   PendingStats
	aborts  map[string][]string
	reports chan string = chan string{cap: 64}
}

fn (j &MakeJobs) signal() {
	select {
		j.wake <- true {
		}
		else {
		}
	}
}

fn (j &MakeJobs) cancel_all() {
	for _, cancel in j.active { cancel() }
}

fn (j &MakeJobs) stop() {
	j.cancel_all()
	for id, phases in j.aborts {
		for phase in phases {
			select {
				j.reports <- 'aborting the made of ' + id + ' during ' + phase + ' failed because pi.things.store ended' {
				}
				else {
				}
			}
		}
	}
	j.signal()
}

// Report interrupted abort requests to the bound local host. Raw
// exceptions and hook arguments never cross this channel.
pub fn (t TestThings) pending_abort_reports(ctx context.Context) !chan string {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	return d.settings.jobs.reports
}

fn (mut j MakeJobs) abort(id string, phase string) {
	if cancel := j.active[id] {
		j.aborts[id] << phase
		cancel()
	}
}

// Cancel only after a successful write. One pass over the removed rows
// tells every affected hook before the write returns. Never join a hook
// while holding the directory writer.
fn (mut j MakeJobs) changed(put map[string]json2.Any, remove []string) {
	mut count := 0
	mut removed := map[string]bool{}
	for key in remove {
		if key.starts_with('workspace/') {
			id := key.all_after('/')
			removed[id] = true
			j.abort(id, 'cut')
		} else if key.starts_with('thing/') {
			removed[key.all_after('/')] = true
		}
	}
	for key in put.keys() {
		if key.starts_with('removed/') {
			id := key.all_after('/')
			removed[id] = true
			j.abort(id, 'cut')
		}
	}
	for key in remove {
		if !key.starts_with('made/') { continue }
		id := key.all_after('/')
		j.retry.delete(id)
		j.waiting.delete(id)
		j.paused.delete(id)
		if id in removed {
			count++
			j.abort(id, 'sweep')
		}
	}
	if count > 0 {
		j.stats.removals++
		j.stats.removed += count
	}
	if j.started && (count > 0 || put.keys().any(it.starts_with('made/'))) { j.signal() }
}

pub fn (t TestThings) pending_stats(ctx context.Context) !PendingStats {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	return PendingStats{ ...d.settings.jobs.stats, running: d.settings.jobs.active.len }
}

struct PendingDeliveryAttempt {
	call   PendingCall
	hook   PendingHook
	epoch  u64
	marker string
	scope  context.Context
	cancel context.CancelFn @[required]
}

// Resolve against the latest binding, even on a retry. Item and workspace
// kinds with identical names are separate registrations.
fn (d &PeopleDirectory) pending_binding(v &PeopleView, call PendingCall) (?PendingHook, bool, u64) {
	if call.parent != '' {
		version := d.settings.jobs.version
		space := d.settings.jobs.spaces[call.kind] or { return none, false, version }
		hook := space.hook or { return none, false, version }
		return hook, true, version
	}
	version := v.make_catalog.generation
	entry := v.make_catalog.kinds[call.kind] or { return none, false, version }
	hook := entry.kind.pending or { return none, false, version }
	input := thing_json(call.input) or { return hook, false, version }
	entry.full.validate('input', input) or { return hook, false, version }
	return hook, true, version
}

// Persist the running marker before the callback. A new process can
// identify an interrupted call without trusting a wall clock deadline.
fn (d &PeopleDirectory) pending_turn(ctx context.Context) !int {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut settings := d.settings
	mut jobs := settings.jobs
	if settings.request_restore != '' { return 60000 }
	mut v := d.question_snapshot()!
	mut wait := 60000
	for key in v.pending_keys() {
		mut row := v.row(key)!.clone()
		call := v.pending_call(key, row)!
		id := call.thing
		if id in settings.delivering || jobs.active.len >= 32 { continue }
		window := jobs.retry[id] or { RetryWindow{} }
		if window.at > v.now {
			if window.at - v.now < wait { wait = int(window.at - v.now) }
			continue
		}
		hook, reads, version := d.pending_binding(v, call)
		streak := contracts.pending_streak(field(row, 'streak').int(), field(row, 'running').bool())
		paused := id in jobs.paused && jobs.paused[id] == version
		action := contracts.pending_dispatch(d.delivery_live(ctx), id in settings.delivering,
			settings.request_restore != '', window.at <= v.now, streak, paused, hook != none, reads)
		match action {
			1 {
				row['running'] = false
				row['streak'] = 0
				v.docs[key] = json2.Any(row)
				v.validate()!
				d.publish(v, ctx)!
				jobs.paused[id] = version
				jobs.stats.interrupted++
				jobs.stats.waits++
				jobs.waiting[id] = version
				return 0
			}
			2 {
				if id !in jobs.waiting || jobs.waiting[id] != version {
					jobs.waiting[id] = version
					jobs.stats.waits++
					if hook != none && !reads { jobs.stats.unreadable++ }
				}
			}
			3 {
				callback := hook or { return error(unavailable) }
				row['running'] = true
				row['streak'] = streak
				v.docs[key] = json2.Any(row)
				v.validate()!
				d.publish(v, ctx)!
				mut base := context.background()
				scope, cancel := context.with_cancel(mut base)
				attempt := PendingDeliveryAttempt{call, callback, settings.restore_epoch, render(json2.Any(row), .canonical), scope, cancel}
				jobs.waiting.delete(id)
				jobs.paused.delete(id)
				jobs.active[id] = cancel
				settings.delivering[id] = true
				jobs.stats.tries++
				spawn d.invoke_pending(attempt)
				return 0
			}
			else {}
		}
	}
	return wait
}

fn (d &PeopleDirectory) invoke_pending(attempt PendingDeliveryAttempt) {
	id := attempt.call.thing
	defer {
		attempt.cancel()
		d.gate.lock()
		mut settings := d.settings
		settings.jobs.active.delete(id)
		settings.jobs.aborts.delete(id)
		settings.delivering.delete(id)
		if !d.registry.closed {
			d.schedule_item_cleanup(id)
			settings.claims.wake_first(id)
			settings.jobs.signal()
		}
		d.gate.unlock()
	}
	mut ok := !thing_cancelled(attempt.scope)
	if ok {
		attempt.hook.run(attempt.call, attempt.scope) or { ok = false }
	}
	d.finish_pending(attempt, ok) or {}
}

fn (d &PeopleDirectory) finish_pending(attempt PendingDeliveryAttempt, ok bool) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	id := attempt.call.thing
	key := 'made/' + id
	mut jobs := d.settings.jobs
	if d.registry.closed { return }
	mut v := d.question_snapshot()!
	action := contracts.pending_ack(d.host.live(), id in jobs.active, key in v.docs && render(field(v.docs, key), .canonical) == attempt.marker,
		d.settings.request_restore == '' && d.settings.restore_epoch == attempt.epoch, thing_cancelled(attempt.scope), ok)
	match action {
		1 {
			mut row := v.row(key)!.clone()
			row['running'] = false
			row['streak'] = 0
			row['attempts'] = contracts.made_failure_count(attempt.call.attempts)
			row['error'] = attempt.hook.failure
			v.docs[key] = json2.Any(row)
		}
		2 { v.docs.delete(key) }
		else { return }
	}
	v.validate()!
	d.publish(v, attempt.scope)!
	if action == 1 {
		last := jobs.retry[id] or { RetryWindow{} }
		delay := contracts.pending_backoff(last.delay)
		jobs.retry[id] = RetryWindow{delay, v.now + delay}
		jobs.stats.failures++
	}
}

// Start after binding the local plugins. On restart, clean up each
// abandoned preparation once. Failed cleanup stays explicitly retryable.
pub fn (t TestThings) start_pending_makes(ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	if !d.delivery_live(ctx) || d.settings.request_restore != '' {
		d.gate.unlock()
		return error(unavailable)
	}
	mut jobs := d.settings.jobs
	if jobs.started {
		jobs.signal()
		d.gate.unlock()
		return
	}
	jobs.started = true
	d.gate.unlock()
	spawn d.run_pending(t)
}

fn (d &PeopleDirectory) run_pending(t TestThings) {
	ctx := context.background()
	ids := t.pending_make_cleanup(ctx) or { []string{} }
	for id in ids {
		if kind := d.claim_preparation(id, ctx) {
			d.gate.lock()
			mut jobs := d.settings.jobs
			jobs.stats.abandoned++
			d.gate.unlock()
			spawn d.finish_item_cleanup(id, kind)
		}
	}
	for {
		wait := d.pending_turn(ctx) or {
			d.gate.lock()
			stopped := d.registry.closed || !d.host.live()
			d.gate.unlock()
			if stopped { return }
			time.sleep(100 * time.millisecond)
			continue
		}
		if wait == 0 { continue }
		select {
			_ := <-d.settings.jobs.wake {
			}
			wait * time.millisecond {
			}
		}
	}
}

fn tell_removed_workspace(tell fn (string, context.Context) !, id string) {
	tell(id, context.background()) or {}
}

// A removed item may still have a plugin call in progress. Run an
// immediate cleanup, retaining the durable obligation for the quiet
// pass. Whichever finishes last schedules that pass under the gate.
fn (d &PeopleDirectory) clear_running_item(id string) {
	mut settings := d.settings
	key := make_pending_prefix + id
	if key in settings.delivering || settings.request_restore != '' { return }
	row := settings.cache[key] or { return }
	entry := settings.make_catalog.kinds[str_field(row.as_map(), 'kind')] or { return }
	cleanup := entry.kind.deleted or { return }
	settings.delivering[key] = true
	spawn d.first_cleanup(id, cleanup)
}

fn (d &PeopleDirectory) first_cleanup(id string, cleanup fn (string, context.Context) !) {
	cleanup(id, context.background()) or {}
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	settings.delivering.delete(make_pending_prefix + id)
	if d.registry.closed { return }
	d.schedule_item_cleanup(id)
	settings.claims.wake_first(id)
}
