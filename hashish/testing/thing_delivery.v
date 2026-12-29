module testing

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, str_field }
import json2

struct CleanupWindow {
	watch ThingWatch    @[required]
	mark  ThingCallMark @[required]
}

@[heap]
struct Retirement {
	work         durable.JobInvocation @[required]
	owner        string
	kind         string
	thing        string
	key          string
	declared     []string
	origin       string
	chained_here bool
mut:
	owners   []string
	window   ?CleanupWindow
	again    bool
	index    int
	passed   bool
	attempts int
	delay    int
	due      i64
	busy     bool
}

struct ThingAction {
	pending &Retirement @[required]
	hook    ThingHook   @[required]
	epoch   int
	owner   string
	key     string
}

fn (q &ThingQueue) registration(key string) string {
	item := q.hooks[key] or { return '' }
	return item.id
}

fn (q &ThingQueue) contributions(key string, owners []string) string {
	mut ids := [q.registration(key)]
	for name in owners { ids << q.registration(name + '/') }
	return ids.join('|')
}

fn (p &Retirement) target() (string, string) {
	if p.index == 0 { return p.owner, p.key }
	owner := p.owners[p.index - 1]
	return owner, owner + '/'
}

// Kind code can add or remove records. Discover the live set after it
// returns, and again on each retry. Explicit fixture owners run first.
fn (q &ThingQueue) cleanup_owners(thing string, declared []string) ![]string {
	mut result := declared.clone()
	view := q.read_records()!
	for owner in view.owners(thing) {
		if owner !in result { result << owner }
	}
	if result.len > 64 { return error(unavailable) }
	return result
}

fn (mut q ThingQueue) remember(work durable.JobInvocation) ! {
	args := work.args.as_map()
	state := work.state.as_map()
	owner := str_field(args, 'owner')
	kind := str_field(args, 'kind')
	thing := str_field(args, 'thing')
	key := owner + '/' + kind
	declared := field(args, 'owners').as_array().map(it.str())
	if !record_list(declared) { return error(unavailable) }
	chained := str_field(args, 'crashedIn') == q.host.identity
	owners := if chained { q.cleanup_owners(thing, declared)! } else { declared.clone() }
	attempts := field(state, 'attempts').i64()
	if !label(owner) || !label(kind) || !thing_text(thing) || attempts < 0 || attempts > 2147483647 {
		return error(unavailable)
	}
	q.waiting << &Retirement{
		work:         work
		owner:        owner
		kind:         kind
		thing:        thing
		key:          key
		declared:     declared
		owners:       owners
		origin:       q.contributions(key, owners)
		chained_here: chained
		attempts:     int(attempts)
		passed:       field(state, 'passed').bool()
	}
}

fn (mut p Retirement) checkpoint(attempts int, passed bool) ! {
	p.work.progress(encode(json2.Any({
		'attempts': json2.Any(attempts)
		'passed':   passed
	})))!
	p.passed = passed
	p.attempts = attempts
}

// Observe the entire deletion and owner sequence. Each repeat waits for
// the last overlapping call, without blocking dispatch to other targets.
fn (mut p Retirement) observe_calls(s &Instance) !bool {
	if p.window != none { return true }
	mut book := s.thing_activity
	watch := book.observe(p.thing)!
	sample := watch.mark() or {
		watch.release()
		return error(unavailable)
	}
	if !contracts.thing_call_ready(true, false, p.again, sample.running) {
		watch.release()
		return false
	}
	p.window = CleanupWindow{watch, sample}
	return true
}

fn (mut p Retirement) stop_observing() {
	if window := p.window { window.watch.release() }
	p.window = none
}

fn (mut q ThingQueue) clear_pending() {
	for mut p in q.waiting { p.stop_observing() }
	q.waiting.clear()
}

// Read at most the store's 64 rows and one replacement per exhausted
// row. A waiting, busy or delayed job does not hold back another target.
fn (mut q ThingQueue) select_action() !([]ThingAction, bool) {
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() { return error(unavailable) }
	mut changed := false
	mut i := 0
	for _ in 0 .. 129 {
		for i < q.waiting.len {
			mut pending := q.waiting[i]
			i++
			if pending.busy || q.now < pending.due { continue }
			owner, key := pending.target()
			identity := q.registration(key)
			modified := q.contributions(pending.key, pending.owners) != pending.origin
			if contracts.thing_hook_gate(pending.chained_here, pending.passed,
				modified, identity != '') == 0 {
				continue
			}
			hook := q.hooks[key] or { return error(unavailable) }
			if !pending.observe_calls(q.host)! { continue }
			pending.busy = true
			return [ThingAction{pending, hook, q.epoch, owner, key}], true
		}
		work := q.ledger.claim()!
		if work.len == 0 { return []ThingAction{}, changed }
		item := work[0]
		if item.phase == 'running' {
			q.remember(item)!
			continue
		}
		// The only failed outcome this trusted queue produces is the
		// restart limit. The durable layer rechecks it before writing.
		if str_field(item.outcome.as_map(), 'kind') == 'failed' {
			durable.chain_interrupted_job(item, q.host.identity)!
		} else {
			item.finish()!
		}
		changed = true
	}
	return error(unavailable)
}

fn (mut q ThingQueue) ready(action ThingAction, allowed bool) !ThingTask {
	q.gate.lock()
	defer { q.gate.unlock() }
	mut p := action.pending
	current := q.registration(action.key)
	modified := q.contributions(p.key, p.owners) != p.origin
	gate := contracts.thing_hook_gate(p.chained_here, p.passed, modified, current != '')
	if !allowed || !q.live() || action.epoch != q.epoch || current != action.hook.id || gate == 0 {
		p.busy = false
		return error(unavailable)
	}
	// Persist passage before invoking user code. If the store reloads
	// mid-hook, this process has already seen a changed contribution.
	if gate == 2 {
		p.checkpoint(p.attempts, true) or {
			p.busy = false
			return error(unavailable)
		}
	}
	if p.again {
		mut host := q.host
		host.count('pi.things.cleanup-reruns')
		p.again = false
	}
	return ThingTask{p.work.id, action.owner, p.kind, p.thing, p.attempts, p.index > 0}
}

fn (mut q ThingQueue) complete(action ThingAction, allowed bool, ok bool) ! {
	q.gate.lock()
	defer { q.gate.unlock() }
	mut p := action.pending
	defer { p.busy = false }
	current := q.registration(action.key) == action.hook.id
	decision := contracts.thing_hook_result(q.live(), q.epoch == action.epoch, current, allowed, ok)
	if decision == 0 { return error(unavailable) }
	if decision == 1 && p.index == 0 {
		p.owners = q.cleanup_owners(p.thing, p.declared)!
	}
	next := contracts.thing_retire_step(p.index, p.owners.len, decision == 1)
	if next < 0 { return error(unavailable) }
	match decision {
		1 {
			if next <= p.owners.len {
				p.index = next
				return
			}
			window := p.window or { return error(unavailable) }
			if !window.watch.quiet_since(window.mark)! {
				p.stop_observing()
				p.index = 0
				p.again = true
				return
			}
			p.work.succeed('true')!
			p.stop_observing()
			for i, item in q.waiting {
				if item.work.id == p.work.id {
					q.waiting.delete(i)
					break
				}
			}
		}
		2 {
			delay := contracts.thing_retry_delay(p.delay)
			due := contracts.thing_retry_time(q.now, delay)
			if delay <= 0 || due < 0 || p.attempts == 2147483647 { return error(unavailable) }
			p.checkpoint(p.attempts + 1, p.passed)!
			p.index = next
			p.stop_observing()
			p.delay = delay
			p.due = due
			q.report('hook_failed', p.work.id, p.attempts)
		}
		else { return error(unavailable) }
	}
}

// Advance saved outcomes and call at most one hook. A false result means
// there is no ready work, including while an owner is absent. A callback
// can edit or crash its host. No queue or host lock crosses that boundary.
pub fn (j ThingJobs) step() !bool {
	mut q := j.state
	actions, changed := q.select_action()!
	if actions.len == 0 { return changed }
	action := actions[0]
	owner := action.owner
	task := q.ready(action, q.host.allows_hooks(owner))!
	mut host := q.host
	if !task.cleanup { host.count('pi.things.retire.attempts') }
	mut ok := true
	action.hook.run(task) or { ok = false }
	q.complete(action, q.host.allows_hooks(owner), ok)!
	return true
}
