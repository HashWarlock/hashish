module testing

import context
import hashish.internal.contracts
import rand
import time

@[heap]
struct SweepQueue {
	wake chan bool = chan bool{cap: 1}
mut:
	active  map[string]string
	delays  map[string]RemovalDelay
	reports []ThingJobReport
	cancel  ?context.CancelFn
}

fn (q &SweepQueue) signal() {
	select {
		q.wake <- true {
		}
		else {
		}
	}
}

fn (mut q SweepQueue) stop() {
	if cancel := q.cancel { cancel() }
	q.active.clear()
	q.signal()
}

fn (mut q SweepQueue) report(name string, job WorkspaceJob) {
	if q.reports.len < 256 { q.reports << ThingJobReport{name, job.id, job.attempts} }
}

@[noinit]
pub struct WorkspaceJobs {
	d &PeopleDirectory
}

pub struct WorkspaceRuns {
pub mut:
	remove int
	gone   int
	retire int
}

pub fn (t TestThings) workspace_jobs() !WorkspaceJobs {
	d := t.service.directory or { return error(unavailable) }
	if !d.host.allows_hooks('pi.things') { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	return WorkspaceJobs{d}
}

pub fn (j WorkspaceJobs) runs(ctx context.Context) !WorkspaceRuns {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	v := d.question_snapshot()!
	mut result := WorkspaceRuns{}
	for key, _ in v.docs {
		if key.starts_with(sweep_prefix) { result.remove++ }
		if key.starts_with(gone_prefix) { result.gone++ }
		if key.starts_with(retire_space_prefix) { result.retire++ }
	}
	return result
}

pub fn (j WorkspaceJobs) reports() ![]ThingJobReport {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	mut q := d.sweeps
	reports := q.reports.clone()
	q.reports.clear()
	return reports
}

struct SweepClaim {
	key    string
	lease  string
	id     string
	kind   string
	target string
}

fn (j WorkspaceJobs) claim(ctx context.Context) !(SweepClaim, bool, int) {
	d := j.d
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut q := d.sweeps
	mut v := d.question_snapshot()!
	mut wait := 60000
	mut keys := v.docs.keys().filter(workspace_job(it))
	keys.sort()
	for prefix in [sweep_prefix, gone_prefix, retire_space_prefix] {
		for key in keys {
			if !key.starts_with(prefix) || key in q.active { continue }
			mut job := v.workspace_job_row(key)!
			if delay := q.delays[key] {
				if delay.due > v.now {
					if delay.due - v.now < wait { wait = int(delay.due - v.now) }
					continue
				}
			}
			sweep := prefix == sweep_prefix
			interrupted := job.running != '' && job.running != host.identity
			changed := job.paused != '' && job.table != d.sweep_signature(job)
			blocked := contracts.workspace_job_blocked(job.paused == host.identity, sweep, changed)
			ready := prefix != retire_space_prefix || d.workspace_binding(job.kind, false).bound
			offer := contracts.removal_offer(false, interrupted, job.crashes, true, ready, blocked)
			if offer == 0 { continue }
			if offer == 1 {
				job.running = ''
				job.paused = host.identity
				job.table = d.sweep_signature(job)
				job.crashes = 0
				job.attempts = 0
				v.put_workspace_job(job)
				d.publish(v, ctx)!
				q.report('job_interrupted', job)
				return SweepClaim{}, true, 0
			}
			if offer == 3 { continue }
			target := if sweep { job.leaf()! } else { job.id }
			kind := if sweep { job.nodes[target].kind } else { job.kind }
			// Claim the sweep once. Each subsequent commit consumes
			// exactly one leaf and leaves the same job running.
			if job.running != host.identity {
				if interrupted { job.crashes++ }
				job.running = host.identity
				job.paused = ''
				job.table = ''
				v.put_workspace_job(job)
				d.publish(v, ctx)!
			}
			lease := rand.uuid_v4()
			q.active[key] = lease
			return SweepClaim{key, lease, job.id, kind, target}, true, 0
		}
	}
	return SweepClaim{}, false, wait
}

fn (j WorkspaceJobs) finish(call SweepClaim, approved bool, failed bool, ctx context.Context) ! {
	d := j.d
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut q := d.sweeps
	if d.registry.closed || q.active[call.key] != call.lease { return error(unavailable) }
	defer {
		q.active.delete(call.key)
		q.signal()
	}
	mut v := d.question_snapshot()!
	mut job := v.workspace_job_row(call.key)!
	if job.running != host.identity || job.id != call.id { return error(unavailable) }
	sweep := call.key.starts_with(sweep_prefix)
	if sweep {
		if job.nodes[call.target].kind != call.kind { return error(unavailable) }
	} else if job.kind != call.kind {
		return error(unavailable)
	}
	action := contracts.removal_outcome(d.delivery_live(ctx), q.active[call.key] == call.lease, approved, failed, !failed)
	if action == 1 {
		mut notify := false
		if sweep {
			notify = v.consume_leaf(mut job, call.target)!
		} else {
			v.docs.delete(call.key)
		}
		v.validate()!
		d.publish(v, ctx)!
		if notify {
			host.count('pi.things.archived-swept')
			for _, reader in d.observers.readers {
				if reader.source == 'move' { reader.signal() }
			}
		}
		if call.key !in v.docs { q.delays.delete(call.key) }
		return
	}
	job.running = ''
	job.crashes = 0
	if action == 0 {
		// A denied owner must not keep re-claiming the first ready key
		// in a tight loop. This wait is local to automatic delivery.
		if q.cancel != none && !thing_cancelled(ctx) {
			q.delays[call.key] = RemovalDelay{0, v.now + 1000}
		}
		v.put_workspace_job(job)
		d.publish(v, context.background())!
		return error(unavailable)
	}
	if job.attempts >= max_int { return error(unavailable) }
	job.attempts++
	delay := contracts.thing_retry_delay(q.delays[call.key].millis)
	due := contracts.thing_retry_time(v.now, delay)
	if delay <= 0 || due < 0 { return error(unavailable) }
	v.put_workspace_job(job)
	d.publish(v, ctx)!
	q.delays[call.key] = RemovalDelay{delay, due}
	job_type := if sweep {
		'remove'
	} else if call.key.starts_with(gone_prefix) {
		'gone'
	} else {
		'retire'
	}
	q.report('pi.things.' + job_type, job)
}

// Drive one ready job. The optional checkpoint is local to a test step,
// outside all locks and after the durable claim, before the leaf commit.
pub fn (j WorkspaceJobs) step(ctx context.Context) !bool {
	return j.step_before_clear(ctx, none)!
}

pub fn (j WorkspaceJobs) step_before_clear(ctx context.Context, before ?fn (string, string) !) !bool {
	if !j.d.host.allows_hooks('pi.things') { return error(unavailable) }
	call, changed, _ := j.claim(ctx)!
	if call.lease != '' { j.deliver(call, ctx, before)! }
	return changed
}

// Start after binding plugins, including after reopening the store.
// Independent keys can make progress while an unrelated hook is blocked.
pub fn (j WorkspaceJobs) start(ctx context.Context) ! {
	d := j.d
	if !d.host.allows_hooks('pi.things') { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	d.launch_sweeps()
}

// Called with the directory locked. Existing plugin fixtures acquire
// durable delivery as soon as a cleanup hook is bound. Explicitly held
// jobs wait until all the fixture's declarations have been restored.
fn (d &PeopleDirectory) activate_sweeps(cleanup bool) {
	if cleanup && !d.config.workspace_jobs { d.launch_sweeps() }
	d.sweeps.signal()
}

fn (d &PeopleDirectory) launch_sweeps() {
	mut q := d.sweeps
	if q.cancel != none {
		q.signal()
		return
	}
	mut base := context.background()
	scope, cancel := context.with_cancel(mut base)
	q.cancel = cancel
	j := WorkspaceJobs{d}
	spawn j.run(scope)
}

fn (j WorkspaceJobs) worker(call SweepClaim, ctx context.Context) {
	j.deliver(call, ctx, none) or {}
}

fn (j WorkspaceJobs) run(ctx context.Context) {
	d := j.d
	mut current := ctx
	stop := current.done()
	for {
		d.gate.lock()
		live := d.delivery_live(ctx)
		room := d.sweeps.active.len < 4
		d.gate.unlock()
		if !live { return }
		mut wait := 1000
		if room && d.host.allows_hooks('pi.things') {
			call, changed, delay := j.claim(ctx) or {
				if thing_cancelled(ctx) { return }
				time.sleep(100 * time.millisecond)
				continue
			}
			if call.lease != '' { spawn j.worker(call, ctx) }
			if changed { continue }
			wait = delay
		}
		select {
			_ := <-stop {
				return
			}
			_ := <-d.sweeps.wake {
			}
			wait * time.millisecond {
			}
		}
	}
}
