module testing

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, str_field }
import json2

@[heap]
struct Retirement {
	work         durable.JobInvocation @[required]
	owner        string
	kind         string
	thing        string
	key          string
	owners       []string
	origin       string
	chained_here bool
mut:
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

fn (mut q ThingQueue) remember(work durable.JobInvocation) ! {
	args := work.args.as_map()
	state := work.state.as_map()
	owner := str_field(args, 'owner')
	kind := str_field(args, 'kind')
	thing := str_field(args, 'thing')
	key := owner + '/' + kind
	owners := field(args, 'owners').as_array().map(it.str())
	if !record_list(owners) { return error(unavailable) }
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
		owners:       owners
		origin:       q.contributions(key, owners)
		chained_here: str_field(args, 'crashedIn') == q.host.identity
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
	next := contracts.thing_retire_step(p.index, p.owners.len, decision == 1)
	if next < 0 { return error(unavailable) }
	match decision {
		1 {
			if next <= p.owners.len {
				p.index = next
				return
			}
			p.work.succeed('true')!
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
