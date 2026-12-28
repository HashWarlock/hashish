module roomservice

import crypto.rand
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.storage
import json2
import os
import time

const unavailable = 'Vroom service unavailable. Check the local session and product permissions.'
const unsafe_state = 'Cannot validate private Vroom service state.'
const unresponsive = 'The Vroom service did not answer. No process was signalled.'

// The private directory belongs to the launcher account. It contains no
// browser key, bearer, product path or executable path. Only these fixed
// filenames cross the boundary. Commands serialize separately from the
// lifetime lock, which the OS releases automatically on process death.
struct Directory {
	path  string
	scope string
}

fn directory(root string) !Directory {
	home := os.user_home_dir()!
	if !os.is_abs_path(home) || !os.is_dir(home) || !os.is_dir(root) { return error(unsafe_state) }
	mut canonical := os.real_path(root)
	if !os.is_abs_path(canonical) { return error(unsafe_state) }
	$if windows {
		canonical = canonical.to_lower()
	}
	scope := model.sha(canonical)[7..]
	path := storage.local(home, '.hashish-vroom-' + scope)!
	os.mkdir(path, mode: 0o700) or {
		if !os.is_dir(path) { return error(unsafe_state) }
	}
	nativefs.check_service_dir(path)!
	return Directory{path, scope}
}

fn (d Directory) claim(command bool) !nativefs.ServiceLock {
	name := if command { 'command.lock' } else { 'owner.lock' }
	return nativefs.try_service_lock(storage.local(d.path, name)!)!
}

fn (d Directory) busy(command bool) !bool {
	guard := d.claim(command)!
	defer { guard.release() }
	return !guard.held
}

fn (d Directory) exclusive() !nativefs.ServiceLock {
	t := time.new_stopwatch()
	for contracts.service_wait(t.elapsed().milliseconds(), 30000, false) {
		guard := d.claim(true)!
		if guard.held { return guard }
		time.sleep(25 * time.millisecond)
	}
	return error('A Vroom service command is still in progress.')
}

fn (d Directory) read(name string) !string {
	path := storage.local(d.path, name)!
	if !os.exists(path) { return '' }
	snapshot := nativefs.snapshot_under(d.path, [name], 512, none) or { return error(unsafe_state) }
	return snapshot.data.bytestr()
}

fn (d Directory) set(name string, value string) ! {
	path := storage.local(d.path, name)!
	if value.len > 512 { return error(unsafe_state) }
	// A Windows reader can briefly hold the old file against replacement.
	for _ in 0 .. 10 {
		storage.replace_text(path, value) or {
			time.sleep(5 * time.millisecond)
			continue
		}
		return
	}
	return error(unsafe_state)
}

fn fresh_id() !string {
	return rand.bytes(32)!.hex()
}

fn valid_id(value string) bool {
	return contracts.service_id(value.len, value.bytes().all(it.is_digit() || (it >= `a` && it <= `f`)))
}

struct Report {
	challenge string
	state    int
	instance string
	binding  string
	pid      i64
	port     i64
	started  i64
}

fn (r Report) result() map[string]json2.Any {
	if r.state != 1 {
		label := match r.state {
			0 { 'stopped' }
			2 { 'notAnswering' }
			else { 'unproven' }
		}
		return {
			'state': json2.Any(label)
		}
	}
	return {
		'state':     json2.Any('running')
		'host':      json2.Any('127.0.0.1')
		'port':      json2.Any(r.port)
		'pid':       json2.Any(r.pid)
		'startedAt': json2.Any(r.started)
	}
}

// Fields are canonical decimal integers and lower-case hex. A reply to
// another challenge is only historical data, never evidence of a live PID.
fn decode(raw string, challenge string, intent string, held bool) Report {
	parts := raw.split('\n')
	if parts.len != 6 || parts[0] != challenge || !valid_id(challenge) {
		return Report{ state: contracts.service_state(held, false, false, false) }
	}
	pid, port, started := parts[3].i64(), parts[4].i64(), parts[5].i64()
	valid := valid_id(parts[1]) && valid_id(parts[2]) && parts[3] == pid.str()
		&& parts[4] == port.str() && parts[5] == started.str() && contracts.service_metadata(pid, port, started)
	state := contracts.service_state(held, true, parts[1] == intent, valid)
	if state != 1 { return Report{ state: state } }
	return Report{challenge, state, parts[1], parts[2], pid, port, started}
}

fn (d Directory) probe(launch string) !Report {
	if launch == '' && !d.busy(false)! { return Report{} }
	id := fresh_id()!
	d.set('ask', id)!
	budget := if launch == '' { 1500 } else { 30000 }
	t := time.new_stopwatch()
	for {
		raw := d.read('reply')!
		if raw.starts_with(id + '\n') {
			return decode(raw, id, d.read('intent')!, d.busy(false)!)
		}
		if launch == '' && !d.busy(false)! { return Report{} }
		failed := launch != '' && d.read('failed')! == launch
		if !contracts.service_wait(t.elapsed().milliseconds(), budget, failed) {
			if failed { return error(unavailable) }
			return Report{ state: 2 }
		}
		time.sleep(20 * time.millisecond)
	}
}
