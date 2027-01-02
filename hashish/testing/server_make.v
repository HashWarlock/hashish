module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// Only the local test server has this typed capability. A key is the
// identity of a thing across moves and deletion. It is never persisted.
pub struct ServerMake {
pub:
	workspace string
	kind      string
	name      string
	plugin    string
	input     string = '{}'
	key       ?string
	prepared  string
}

struct ServerTurn {
	ticket     MakeClaim
	kind       MakeKind
	generation u64
	prep       MakePreparation
	plugin     string
	runs       string
	permit     CreatorPermit
}

fn (d &PeopleDirectory) server_plan(ticket MakeClaim, args ServerMake, permit CreatorPermit, ctx context.Context) !(int, ServerTurn) {
	d.gate.lock()
	defer { d.gate.unlock() }
	owner := d.make_position(ticket, ctx)
	if owner == 0 { return error(unavailable) }
	if owner == 2 { return 3, ServerTurn{} }
	mut v := d.question_snapshot()!
	id := ticket.id
	home := v.item_home(id)
	pending := make_pending_prefix + id
	busy := pending in d.settings.delivering || id in d.settings.delivering || 'made/' + id in v.docs
	action := contracts.keyed_action(owner == 1, home != '', home != '' && !v.live_place(home), pending in v.docs, busy)
	match action {
		1 {
			if v.row_kind(id) != args.kind || !derived_thing(id) { return error(unavailable) }
			return 1, ServerTurn{}
		}
		2 { return error('invalid/keptArchived') }
		3 {
			mut settings := d.settings
			settings.claims.waits++
			return 3, ServerTurn{}
		}
		4 {}
		5 { return error('unavailable/cleanupPending') }
		else { return error(unavailable) }
	}
	if !v.live_place(args.workspace) || !directory_name(args.name) || v.known(id) {
		return error('invalid/args')
	}
	entry := v.make_catalog.kinds[args.kind] or { return error('invalid/makeKind') }
	if permit.version != 0 && (!entry.kind.people || entry.registration != permit.version) {
		return error('invalid/makeRefused')
	}
	input := thing_args(args.input)!
	entry.full.validate('input', json2.Any(input)) or { return error('invalid/makeInput') }
	person := permit.intent.actor.id
	if permit.version != 0 { d.check_creator(mut v, permit, directory_party(person), false)! }
	p := MakePreparation{ thing: id, workspace: args.workspace, kind: args.kind, name: args.name, input: encode(json2.Any(input)), person: person }
	return 4, ServerTurn{ticket, entry.kind, entry.registration, p, args.plugin, '', permit}
}

fn (turn ServerTurn) prepare(given string, ctx context.Context) !ServerTurn {
	prepared, runs := prepare_run(turn.kind, turn.prep, given, true, ctx)!
	return ServerTurn{ ...turn, prep: MakePreparation{ ...turn.prep, prepared: prepared }, runs: runs }
}

fn (d &PeopleDirectory) server_write(turn ServerTurn, final bool, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut v := d.question_snapshot()!
	p := turn.prep
	id := p.thing
	key := make_pending_prefix + id
	mut settings := d.settings
	journals := contracts.composite_phase(false, turn.kind.making != none, turn.kind.deleted != none) == 2
	current := contracts.composite_binding(turn.generation, v.make_catalog.kinds[p.kind].registration, p.kind in v.make_catalog.kinds)
	owned := if final && journals {
		key in settings.delivering && key in v.docs && str_field(v.row(key)!, 'kind') == p.kind
	} else {
		key !in settings.delivering && key !in v.docs
	}
	if !contracts.keyed_commit(d.make_position(turn.ticket, ctx) == 1, d.delivery_live(ctx),
		current,
		turn.ticket.epoch == settings.restore_epoch && settings.request_restore == '',
		v.live_place(p.workspace), 'thing/' + id !in v.docs && !v.known(id), owned, thing_cancelled(ctx)) {
		if !current {
			return error('invalid/makeRefused')
		}
		if !v.live_place(p.workspace) { return error('invalid/args') }
		return error(unavailable)
	}
	by := if turn.permit.version == 0 {
		json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': turn.plugin
		})
	} else {
		directory_party(p.person)
	}
	d.check_creator(mut v, turn.permit, by, final)!
	if final && turn.permit.version != 0 { d.confirm_offer(v, turn.permit.intent)! }
	v.allow_run(p.kind, turn.runs, turn.permit.version == 0)!
	if !final {
		if !journals { return }
		mut journal := make_journal(id, p.kind).as_map().clone()
		if turn.kind.deleted == none { journal['noCleanup'] = true }
		v.docs[key] = json2.Any(journal)
		v.validate()!
		d.publish(v, ctx)!
		settings.delivering[key] = true
		if derived_thing(id) { settings.claims.preparing[id] = true }
		return
	}
	if journals { v.docs.delete(key) }
	mut row := {
		'thing':     json2.Any(id)
		'workspace': p.workspace
		'kind':      p.kind
		'name':      p.name
		'by':        by
		'madeAt':    v.now
		'retire':    turn.kind.deleted != none
	}
	if p.kind == 'test.guard' { row['placeAtLeast'] = 'admin' }
	if turn.kind.applies_only_below { row['belowOnly'] = true }
	if turn.kind.single { row['single'] = true }
	if turn.runs != '' { row['runs'] = turn.runs }
	v.docs['thing/' + id] = json2.Any(row)
	if turn.permit.version != 0 { v.system_grant(id, 'person/' + p.person, by, 'admin', 'maker') }
	if turn.kind.pending != none {
		v.put_pending(id, p.workspace, '', p.kind, p.input)!
	} else if turn.kind.made != none {
		v.docs['made/' + id] = json2.Any({
			'thing':     json2.Any(id)
			'workspace': p.workspace
			'attempts':  0
		})
	}
	v.validate()!
	d.publish(v, ctx)!
}

fn (t TestThings) execute_server_turn(turn ServerTurn, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.server_write(turn, false, ctx)!
	mut committed := false
	defer {
		if turn.kind.making != none {
			if !committed {
				if cleanup := turn.kind.deleted {
					d.retire_make(turn.prep.thing, turn.prep.kind, cleanup, context.background()) or {}
				} else {
					d.retire_make(turn.prep.thing, turn.prep.kind, fn (_ string, _ context.Context) ! {}, context.background()) or {}
				}
			}
			d.release_server_make(turn.prep.thing, committed)
		}
	}
	if run := turn.kind.making { run(turn.prep, ctx)! }
	d.server_write(turn, true, ctx)!
	committed = true
}

// The FIFO is per identity. Other keys and directory writes can make
// progress while a plugin or an earlier retirement is suspended.
pub fn (t TestThings) make_registered(args ServerMake, ctx context.Context) !string {
	if !make_kind_name(args.kind) || !label(args.plugin) { return error('invalid/args') }
	return t.run_registered(args, CreatorPermit{}, ctx)!
}

fn (t TestThings) run_registered(args ServerMake, permit CreatorPermit, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	ticket := d.join_make(args, ctx)!
	mut released := false
	defer {
		if !released { d.drop_make(ticket) }
	}
	for {
		action, turn := d.server_plan(ticket, args, permit, ctx)!
		if action == 1 { return ticket.id }
		if action == 3 {
			ticket.wait(ctx)!
			continue
		}
		ready := turn.prepare(args.prepared, ctx)!
		t.execute_server_turn(ready, ctx)!
		if notify := turn.kind.made {
			// Reserve this notification before handing off the ID. Other
			// callers may read a live row while the hook is still running.
			// Removal waits for the reservation before reusing the ID.
			task := d.claim_made(ticket.id, ctx) or { return ticket.id }
			d.drop_make(ticket)
			released = true
			d.run_made(task, notify, ctx) or {}
		}
		return ticket.id
	}
	return error(unavailable)
}

fn make_journal(id string, kind string) json2.Any {
	return json2.Any({
		'thing': json2.Any(id)
		'kind':  kind
	})
}

fn (mut v PeopleView) retire_registered(id string) ! {
	row := v.row('thing/' + id)!
	if field(row, 'retire') != json2.Any(true) { return }
	key := make_pending_prefix + id
	if key in v.docs { return error(unavailable) }
	v.docs[key] = make_journal(id, str_field(row, 'kind'))
}

// Decode the privileged store shape separately from the signed workspace
// protocol. A supplied key or prepared value never falls back to an
// unregistered maker or to a different principal.
fn (t TestThings) registered_args(args map[string]json2.Any, ctx context.Context) !string {
	by := field(args, 'by').as_map()
	if args.len != 5 + int('key' in args) + int('prepared' in args)
		|| !['kind', 'workspace', 'name', 'input', 'by'].all(it in args)
		|| by.len != 2 || str_field(by, 'kind') != 'plugin'
		|| field(args, 'name') !is string || field(args, 'workspace') !is string
		|| ('key' in args && field(args, 'key') !is string) {
		return error('invalid/args')
	}
	server := ServerMake{
		kind:      str_field(args, 'kind')
		workspace: str_field(args, 'workspace')
		plugin:    str_field(by, 'plugin')
		name:      str_field(args, 'name')
		input:     encode(field(args, 'input'))
		key:       if 'key' in args { ?string(str_field(args, 'key')) } else { none }
		prepared:  if 'prepared' in args { encode(field(args, 'prepared')) } else { '' }
	}
	return json2.encode(t.make_registered(server, ctx)!)
}

fn (d &PeopleDirectory) registered_kind(args map[string]json2.Any) bool {
	if 'key' in args || 'prepared' in args { return true }
	d.gate.lock()
	defer { d.gate.unlock() }
	return str_field(args, 'kind') in d.settings.make_catalog.kinds
}
