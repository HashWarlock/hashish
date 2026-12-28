module roomservice

import hashish.internal.contracts
import hashish.internal.model { strings_any }
import json2
import time

// The only payload the controller sends is the response to its immediately
// preceding probe. Paths, executable choices and credentials never travel
// through this channel. A new probe invalidates a late request.
@[noinit]
pub struct Ticket {
	dir       Directory
	instance  string
	challenge string
	request   string
}

pub fn (t Ticket) current() bool {
	if t.dir.read('intent') or { return false } != t.instance { return false }
	if t.dir.read('ask') or { return false } != t.challenge { return false }
	if t.dir.read('apply') or { return false } != t.request { return false }
	return t.dir.busy(true) or { false }
}

pub struct Applied {
pub:
	policy   int
	required bool
	deny     bool
	base     bool
	compared bool
	reloaded bool
	rejected int
}

fn (a Applied) valid() bool {
	return contracts.apply_reply(a.policy, a.required, a.deny, a.compared, a.reloaded, a.rejected)
}

fn (a Applied) report(r Report) json2.Any {
	mut answer := r.result()
	mut restart := []string{}
	mut fields := []string{}
	if a.required { fields << 'required' }
	if a.deny { fields << 'deny' }
	if a.base { restart << 'hashish' }
	if a.policy == 1 { restart << 'devicePolicy' }
	answer['restartNeeded'] = strings_any(restart)
	answer['policy'] = {
		'kind':   json2.Any(['same', 'changed', 'invalid'][a.policy])
		'fields': strings_any(fields)
	}
	answer['comparison'] = {
		'kind': json2.Any(if a.compared { 'compared' } else { 'not_compared' })
	}
	answer['reloaded'] = a.reloaded
	answer['rejected'] = a.rejected
	answer['stopped'] = if a.compared { json2.Any(json2.null) } else { json2.Any('settings') }
	return answer
}

fn decode_apply(text string) !Applied {
	item := json2.decode[Applied](text, strict: true) or { return error(unsafe_state) }
	if !item.valid() || json2.encode(item) != text { return error(unsafe_state) }
	return item
}

fn (d Directory) apply(r Report, plan Plan, serialized bool) !json2.Any {
	if !contracts.apply_admit(r.state, valid_id(plan.binding) && r.binding == plan.binding,
		d.read('intent')! == r.instance, serialized, valid_id(r.challenge)) {
		return error(unavailable)
	}
	request := [r.challenge, r.instance, r.binding].join('\n')
	d.set('apply', request)!
	defer { d.set('apply', '') or {} }
	t := time.new_stopwatch()
	for contracts.service_wait(t.elapsed().milliseconds(), 15000, false) {
		raw := d.read('applied')!
		if !d.busy(false)! || d.read('intent')! != r.instance || d.read('ask')! != r.challenge {
			return error(unavailable)
		}
		if raw.starts_with(request + '\n') {
			payload := raw[request.len + 1..]
			if payload == 'refused' { return error(unavailable) }
			return decode_apply(payload)!.report(r)
		}
		time.sleep(20 * time.millisecond)
	}
	return error(unresponsive)
}

// Run on the owning listener. A bad command cannot bring down the server,
// and the same probe cannot commit twice, even if its reply is lost.
pub fn (mut host Host) poll_changes(reload fn (Ticket) !Applied) !bool {
	if !host.poll()! { return false }
	if host.last == '' || host.last == host.handled { return true }
	request := [host.last, host.instance, host.binding].join('\n')
	if host.dir.read('apply') or { return true } != request { return true }
	ticket := Ticket{host.dir, host.instance, host.last, request}
	if !contracts.apply_admit(1, true, host.attached, ticket.current(), host.last != host.handled) {
		return true
	}
	host.handled = host.last
	mut payload := 'refused'
	if result := reload(ticket) {
		if result.valid() { payload = json2.encode(result) }
	}
	if ticket.current() { host.dir.set('applied', request + '\n' + payload) or {} }
	return true
}
