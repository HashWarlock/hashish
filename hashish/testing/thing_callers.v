module testing

import hashish.internal.model { encode, str_field }
import json2

// A caller describes an operation in a fixture or a history record.
// It carries no sign-in, cannot be passed as an Actor and never grants
// access. Actions still authenticate the header against the running host.
@[noinit]
pub struct ThingCaller {
pub:
	kind string
	id   string
}

// Only use this for the server's stored keys. Preserve the ID suffix
// verbatim, as in Pi. Never interpret a party key as a caller key.
pub fn thing_caller_of_key(key string) !ThingCaller {
	if key == 'server' { return ThingCaller{'server', ''} }
	if key.starts_with('person:') { return ThingCaller{'person', key['person:'.len..]} }
	if key.starts_with('worker:') { return ThingCaller{'agent', key['worker:'.len..]} }
	return error(unavailable)
}

// A workspace can also ask about a new session's agents before a specific
// session exists. That special request is never a caller.
@[noinit]
pub struct ThingAsker {
pub:
	caller ?ThingCaller
}

pub fn thing_asker_of_key(key string) !ThingAsker {
	if key == 'agents' { return ThingAsker{ caller: none } }
	return ThingAsker{ caller: thing_caller_of_key(key)! }
}

pub fn (c ThingCaller) key() string {
	return match c.kind {
		'person' { 'person:' + c.id }
		'agent' { 'worker:' + c.id }
		'server' { 'server' }
		else { '' }
	}
}

pub fn (principal Actor) thing_caller() !ThingCaller {
	if principal.kind == 'server' && principal.id == '' && principal.sign_in == '' {
		return ThingCaller{'server', ''}
	}
	if !thing_text(principal.id) { return error(unavailable) }
	return match principal.kind {
		'person' { ThingCaller{'person', principal.id} }
		'worker' { ThingCaller{'agent', principal.id} }
		else { return error(unavailable) }
	}
}

// A person's or session's authorship is preserved in madeBy. The server
// records the Things plugin. No token is part of this representation.
pub fn (principal Actor) thing_author() !string {
	c := principal.thing_caller()!
	if c.kind == 'server' { return '{"kind":"plugin","plugin":"pi.things"}' }
	key := if c.kind == 'agent' { 'session' } else { 'person' }
	return encode({
		'kind': json2.Any(c.kind)
		key:    c.id
	})
}

fn checked_thing_source(source string) !json2.Any {
	row := thing_json(source)!
	thing_key(row, false)!
	if str_field(row.as_map(), 'kind') == 'system' && str_field(row.as_map(), 'as') !in [
		'owner',
		'maker',
		'own-agents',
	] {
		return error(unavailable)
	}
	return row
}

// Historical authors and the sources of revocable rows are distinct.
// Manual additions survive the departure of the person or agent.
pub fn thing_acts_as(source string) !string {
	row := checked_thing_source(source)!
	if str_field(row.as_map(), 'kind') in ['person', 'agent'] { return '{"kind":"manual"}' }
	return encode(row)
}

pub fn (principal Actor) thing_source() !string {
	return thing_acts_as(principal.thing_author()!)!
}

// The server performs automated writes, retaining the original source on
// the row. Reject unknown sources before selecting the descriptive caller.
pub fn thing_caller_of(source string) !ThingCaller {
	row := checked_thing_source(source)!
	data := row.as_map()
	return match str_field(data, 'kind') {
		'person' { ThingCaller{'person', str_field(data, 'person')} }
		'agent' { ThingCaller{'agent', str_field(data, 'session')} }
		'thing', 'plugin', 'invite', 'system', 'manual' { ThingCaller{'server', ''} }
		else { return error(unavailable) }
	}
}
