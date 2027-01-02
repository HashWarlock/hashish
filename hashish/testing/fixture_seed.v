module testing

import context
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, valid_digest }
import json2

fn (v &PeopleView) validate_seed(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'thing')
	name := str_field(row, 'name')
	if !label(name) || key != 'seed/' + name || row.len != 3 || !valid_digest(str_field(row, 'input')) || 'thing/' + id !in v.docs {
		return error(unavailable)
	}
}

fn (d &PeopleDirectory) reserve_seed(name string, args map[string]json2.Any, hash string, ctx context.Context) !string {
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := d.load(false)!
	mut settings := d.settings
	previous := if doc := v.docs['seed/' + name] { doc.as_map() } else { map[string]json2.Any{} }
	owner := thing_key(field(args, 'by'), false)!
	valid := args.len == 5 && label(name) && directory_name(str_field(args, 'name')) && str_field(args, 'kind') in [
		'test.board',
		'test.noted',
		'test.one-waiting',
		'test.seeded',
	] && owner.starts_with('plugin/') && field(args, 'input') == json2.Any(map[string]json2.Any{})
	match contracts.seed_action(v.live_place(str_field(args, 'workspace')), valid, name in settings.busy, previous.len > 0, str_field(previous, 'input') == hash) {
		1 { return str_field(previous, 'thing') }
		2 {
			if settings.busy.len >= 32 { return error(unavailable) }
			settings.busy[name] = true
			return ''
		}
		else { return error(unavailable) }
	}
}

// Run a trusted plugin's creation hook without a directory lock or a host
// lease. A blocked seed allows new registrations and shutdown to proceed.
// A crash before the commit can repeat the hook. Make its side effects
// idempotent. The item and the identity of its seed commit together.
pub fn (t TestThings) seed_item(name string, raw string, making fn (context.Context) !, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	args := thing_args(raw)!
	hash := digest(json2.Any(args))
	previous := d.reserve_seed(name, args, hash, ctx)!
	if previous != '' { return previous }
	defer {
		d.gate.lock()
		mut settings := d.settings
		settings.busy.delete(name)
		d.gate.unlock()
	}
	making(ctx)!
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut v := d.load(false)!
	if 'seed/' + name in v.docs { return error(unavailable) }
	id := v.make_item(args)!
	v.docs['seed/' + name] = json2.Any({
		'thing': id
		'name':  name
		'input': hash
	})
	v.validate()!
	d.publish(v, ctx)!
	return id.str()
}
