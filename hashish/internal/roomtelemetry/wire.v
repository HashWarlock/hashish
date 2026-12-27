module roomtelemetry

// Dedicated Chord protocol 5 text channel, one remote object and call
// slot per connection. Both endpoints are bound by the authenticated
// host before accepting bytes. No channel message can select a principal.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, valid_principal, valid_uuid }
import hashish.internal.security { outcome_matches }
import hashish.internal.telemetry
import json2
import rand

const unavailable = 'Telemetry link unavailable'
const page_type = 'chord.telemetry.page'
const worker_type = 'chord.telemetry.worker'

// Incarnation is the page or worker's host-issued UUID. The authorization
// callback must check the same host, subject, policy and product every time.
// It runs under the endpoint mutex and must not reenter it.
pub struct Binding {
pub:
	role        string @[required]
	principal   string @[required]
	incarnation string @[required]
	worker_host string
	capacity    int = 1024
	authorize   fn (string, string) bool @[required]
}

fn (b Binding) valid() bool {
	return b.role in ['page', 'worker'] && valid_principal(b.principal) && valid_uuid(b.incarnation)
		&& b.capacity > 0 && b.capacity <= 4096 && b.worker_host.len <= 128
		&& b.worker_host.bytes().all(it.is_alnum() || it in [45, 46, 58, 95, 124])
		&& (b.role == 'worker') == (b.worker_host != '')
}

fn (b Binding) allowed(op string) bool {
	return b.authorize('telemetry.' + b.role + '.' + op, b.principal)
}

fn (b Binding) object() string {
	return if b.role == 'worker' { worker_type } else { page_type }
}

fn (b Binding) hold() []json2.Any {
	// These version fingerprints are read from the pinned PageTelemetry
	// and WorkerTelemetry contracts. They are compatibility markers only.
	stamp := if b.role == 'worker' { 'db6ca40d57839d72' } else { '76a09fe5055ae1a6' }
	empty := json2.Any(map[string]json2.Any{})
	return [json2.Any('H'), 0, b.object(), 1, stamp, json2.Any([json2.Any(0), empty]),
		json2.Any([json2.Any('server'), empty])]
}

fn (b Binding) bound() []json2.Any {
	grants := if b.role == 'worker' { [json2.Any(0), json2.Any(1)] } else { []json2.Any{} }
	record := [json2.Any(0), json2.Any(grants), json2.Any([]json2.Any{})]
	return [json2.Any('b'), json2.Any([json2.Any(record)])]
}

fn wire(fields []json2.Any) ![]u8 {
	return chord.encode_text(chord.LinkFrame{ tuple: fields }) or { return error(unavailable) }
}

fn tuple(data []u8) ![]json2.Any {
	frame := chord.decode_text(data) or { return error(unavailable) }
	if frame.segments.len != 0 { return error(unavailable) }
	return frame.tuple
}

fn same_shape(actual []json2.Any, expected []json2.Any) bool {
	a := wire(actual) or { return false }
	b := wire(expected) or { return false }
	return a == b
}

fn payload(part json2.Any) !json2.Any {
	raw := chord.open_part(part, false, chord.LinkPartLimits{}) or { return error(unavailable) }
	return raw
}

fn clean(batch json2.Any) bool {
	return outcome_matches('noCredentials', json2.Any(json2.null), batch)
}

pub struct Greeting {
pub:
	epoch i64
	data  []u8
}

struct Connection {
	collector bool
	binding   Binding
mut:
	epoch i64
	stage int
	call  i64
}

fn (mut c Connection) start() !Greeting {
	if c.stage != 0 || c.epoch == max_i64 || !c.binding.allowed('bind') {
		return error(unavailable)
	}
	id := if c.collector { rand.uuid_v4() } else { c.binding.incarnation }
	data := wire([json2.Any('h'), chord.link_protocol, id, 1])!
	c.epoch++
	c.stage = 1
	c.call = 0
	return Greeting{c.epoch, data}
}

fn (c &Connection) current(epoch i64) bool {
	return contracts.ingest_current(c.epoch, epoch, c.stage)
}

// A hello is a statement about this already authenticated transport.
// Protocol 5 permits omitting the call window. This sender uses one slot.
fn (mut c Connection) advance(f []json2.Any, granted bool) !int {
	mut peer := true
	mut role := true
	action := match f[0].str() {
		'h' {
			peer = f[1].i64() == chord.link_protocol && (!c.collector || f[2].str() == c.binding.incarnation)
			1
		}
		'H' {
			role = same_shape(f, c.binding.hold())
			2
		}
		'b' {
			role = same_shape(f, c.binding.bound())
			3
		}
		'a' {
			if f.len == 1 { 4 } else { 0 }
		}
		'c' {
			if f.len == 5 { 5 } else { 0 }
		}
		'r', 'e' {
			if f.len == 3 { 6 } else { 0 }
		}
		else { 0 }
	}
	allowed := contracts.ingest_admit(c.binding.role == 'worker', c.binding.worker_host != '', peer,
		role, granted)
	stage := contracts.ingest_transition(c.collector, c.stage, action, allowed)
	if stage == 0 { return error(unavailable) }
	c.stage = stage
	return action
}

fn (b Binding) validate(batch json2.Any) ! {
	if b.role == 'worker' {
		telemetry.validate_worker_batch(batch) or { return error(unavailable) }
	} else {
		telemetry.validate_page_batch(batch) or { return error(unavailable) }
	}
	if !clean(batch) { return error(unavailable) }
}

fn span_count(batch json2.Any) int {
	return field(batch.as_map(), 'spans').as_array().len
}
