module roomservice

import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.nativefs
import hashish.internal.nativeprocess
import os
import time

// A single CLI server owns this handle. The browser can neither request a
// stop nor choose the product, port, principal, or command directory.
@[noinit]
pub struct Host {
	dir      Directory
	guard    nativefs.ServiceLock
	instance string
	binding  string
mut:
	published bool
	attached  bool
	metadata  string
	last      string
	handled   string
}

pub fn acquire(root string) !&Host {
	instance := os.getenv('HASHISH_SERVICE_INSTANCE')
	binding := os.getenv('HASHISH_SERVICE_BINDING')
	if !valid_id(instance) || !valid_id(binding) { return error('Use hashish vroom start.') }
	nativeprocess.detach_service()!
	d := directory(root)!
	guard := d.claim(false)!
	if !guard.held { return error(unavailable) }
	return &Host{ dir: d, guard: guard, instance: instance, binding: binding }
}

pub fn (host Host) close() {
	defer { host.guard.release() }
	if host.published { keystore.erase_service(host.dir.scope) or {} }
	if host.last == '' { host.dir.set('failed', host.instance) or {} }
}

pub fn (mut host Host) ready(binding string, port int, key string) ! {
	if host.attached || !contracts.service_boot(host.dir.busy(true)!, host.guard.held,
		host.dir.read('intent')! == host.instance, binding == host.binding) {
		return error(unavailable)
	}
	pid, started := os.getpid(), time.now().unix_milli()
	if !contracts.service_metadata(pid, port, started) { return error(unavailable) }
	host.published = true
	keystore.store_service(host.dir.scope, host.instance, key)!
	host.metadata = [host.instance, binding, pid.str(), port.str(), started.str()].join('\n')
	host.attached = true
}

// Called from the actual accept loop, including while idle. A hung
// listener cannot pass by merely having a surviving watchdog thread.
pub fn (mut host Host) poll() !bool {
	challenge := host.dir.read('ask')!
	current := host.dir.read('intent')! == host.instance
	match contracts.service_poll(host.attached, current, challenge != host.last, valid_id(challenge)) {
		0 { return false }
		2 {
			host.dir.set('reply', challenge + '\n' + host.metadata)!
			host.last = challenge
		}
		else {}
	}
	return true
}
