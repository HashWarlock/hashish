module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, str_field }
import json2

// A synthetic Share sheet. The test transport authorizes each write
// against its current state. This row only describes what the user saw.
pub struct ShareRow {
pub:
	party  string
	extras []string
}

pub struct ShareChoice {
pub:
	kind  string
	role  string
	thing string
}

pub struct ShareLabel {
pub:
	name  string
	label string
}

pub fn share_labels(people []ShareLabel, agents []ShareLabel) []ShareLabel {
	mut labels := people.clone()
	labels << agents
	return labels
}

pub fn (row ShareRow) role_parts(roles []ShareLabel, rung string) []string {
	mut parts := [rung]
	for name in row.extras {
		mut title := name
		for role in roles {
			if name == role.name {
				title = role.label
				break
			}
		}
		parts << title
	}
	return parts
}

// Agent identities have no corresponding person or group page.
pub fn (row ShareRow) target(workspace string) !string {
	party := thing_args(row.party)!
	thing_key(party, true)!
	if !thing_text(workspace) { return error(unavailable) }
	if str_field(party, 'kind') == 'agent' { return '' }
	mut page := party.clone()
	page['workspace'] = workspace
	return encode(page)
}

pub fn (t TestThings) share(header string, row ShareRow, choice ShareChoice, ctx context.Context) !string {
	mut s := t.instance
	s.enter()!
	defer { s.work.done() }
	host := Host{ instance: s }
	actor := host.authenticate(header) or { return error(unavailable) }
	party := thing_args(row.party)!
	thing_key(party, true)!
	code := match choice.kind {
		'rung' { 1 }
		'extra' { 2 }
		'inherit' { 3 }
		'remove' { 4 }
		else { 0 }
	}
	valid := (choice.thing == '' || thing_text(choice.thing)) && row.extras.len <= 128
		&& match code {
		1 { choice.role in ['viewer', 'participant', 'editor', 'admin'] }
		2 { thing_text(choice.role) }
		else { choice.role == '' }
	}
	step := contracts.fixture_share_action(s.live() && !thing_cancelled(ctx), actor.kind == 'person',
		t.service.share != none, valid, code, choice.role in row.extras)
	mut args := { 'party': json2.Any(party) }
	if choice.thing != '' { args['thing'] = choice.thing }
	mut method := 'setRole'
	match step {
		1 { args['role'] = choice.role }
		2, 3 {
			method = 'setRoleExtra'
			args['extra'] = choice.role
			args['on'] = step == 2
		}
		4 { method = 'unsetRole' }
		5 { args['role'] = 'none' }
		else { return error(unavailable) }
	}
	write := t.service.share or { return error(unavailable) }
	reply := write(actor, ThingRequest{ method: method, args: encode(args) }, ctx)!
	if !s.live() || thing_cancelled(ctx) { return error(unavailable) }
	return encode(thing_json(reply)!)
}
