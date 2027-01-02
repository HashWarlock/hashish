module testing

import context
import hashish.internal.contracts
import rand

struct RemovalCall {
	key          string
	lease        string
	people       []string
	contributors []string
}

fn (mut r RemovalRegistry) report(kind string, batch RemovalRow) {
	if r.reports.len < 256 {
		r.reports << ThingJobReport{kind, batch.key[removal_prefix.len..], batch.attempts}
	}
}

// A lease is in memory. A running row from another host records a process
// interruption. Reloading the directory on this host is not a crash.
fn (j RemovedJobs) claim(ctx context.Context) !(RemovalCall, bool) {
	d := j.d
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut r := d.removals
	mut view := d.load(false)!
	mut keys := view.docs.keys().filter(it.starts_with(removal_prefix))
	keys.sort()
	for key in keys {
		mut batch := view.removal_row(key)!
		paused := batch.paused == host.identity
		same := paused && batch.table == r.signature()
		interrupted := batch.running != '' && batch.running != host.identity
		delay := r.delays[key]
		choice := contracts.removal_offer(key in r.active, interrupted, batch.crashes,
			delay.due <= r.now, r.steps.len > 0, same)
		if choice == 0 { continue }
		if choice == 1 {
			batch.running = ''
			batch.paused = host.identity
			batch.table = r.signature()
			batch.crashes = 0
			batch.attempts = 0
			view.put_removal(batch)
			d.publish(view, ctx)!
			r.report('job_interrupted', batch)
			return RemovalCall{}, true
		}
		if choice == 3 {
			if paused && !same {
				// A withdrawal is also a changed table. Remember passage
				// through the gate while waiting for another contribution.
				batch.paused = ''
				batch.table = ''
				view.put_removal(batch)
				d.publish(view, ctx)!
				return RemovalCall{}, true
			}
			continue
		}
		if interrupted { batch.crashes++ }
		batch.running = host.identity
		batch.paused = ''
		batch.table = ''
		view.put_removal(batch)
		d.publish(view, ctx)!
		lease := rand.uuid_v4()
		r.active[key] = lease
		mut names := r.steps.keys()
		names.sort()
		return RemovalCall{key, lease, batch.people, names}, true
	}
	return RemovalCall{}, false
}

// Resolve the current contribution immediately before each call. A
// withdrawn contributor is skipped. A newly added one joins the next run.
fn (j RemovedJobs) find(call RemovalCall, name string, ctx context.Context) ![]RemovedStep {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.removals.active[call.key] != call.lease {
		return error(unavailable)
	}
	if step := d.removals.steps[name] { return [step] }
	return []
}

fn (j RemovedJobs) finish(call RemovalCall, approved bool, failed bool, ctx context.Context) ! {
	d := j.d
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut r := d.removals
	if d.registry.closed || r.active[call.key] != call.lease { return error(unavailable) }
	defer { r.active.delete(call.key) }
	mut view := d.load(false)!
	mut batch := view.removal_row(call.key)!
	if batch.running != host.identity || batch.people != call.people { return error(unavailable) }
	action := contracts.removal_outcome(d.delivery_live(ctx), r.active[call.key] == call.lease,
		approved, failed, !failed)
	if action == 1 {
		view.docs.delete(call.key)
		d.publish(view, ctx)!
		r.delays.delete(call.key)
		return
	}
	batch.running = ''
	batch.crashes = 0
	if action == 0 {
		// Cancellation is not a crash. Release our own reservation only.
		view.put_removal(batch)
		d.publish(view, context.background())!
		return error(unavailable)
	}
	if batch.attempts == max_int { return error(unavailable) }
	batch.attempts++
	delay := contracts.thing_retry_delay(r.delays[call.key].millis)
	due := contracts.thing_retry_time(r.now, delay)
	if delay <= 0 || due < 0 { return error(unavailable) }
	view.put_removal(batch)
	d.publish(view, ctx)!
	r.delays[call.key] = RemovalDelay{delay, due}
	r.report('pi.things.sign-out', batch)
}

// One attempt per step. Never hold a directory lock or a server lease
// while a synthetic plugin runs. Every callback must be safe to repeat.
pub fn (j RemovedJobs) step(ctx context.Context) !bool {
	d := j.d
	if !d.host.allows_hooks('pi.things') { return error(unavailable) }
	call, changed := j.claim(ctx)!
	if call.lease == '' { return changed }
	mut approved := true
	mut failed := false
	for name in call.contributors {
		owner := name.all_before(' ')
		entry := j.find(call, name, ctx) or {
			approved = false
			break
		}
		if entry.len == 0 { continue }
		if !d.host.allows_hooks(owner) {
			approved = false
			break
		}
		current := j.find(call, name, ctx) or {
			approved = false
			break
		}
		if current.len == 0 { continue }
		current[0].run(call.people.clone(), ctx) or { failed = true }
		approved = d.host.allows_hooks(owner)
		if failed || !approved { break }
	}
	j.finish(call, approved && d.host.allows_hooks('pi.things'), failed, ctx)!
	return true
}
