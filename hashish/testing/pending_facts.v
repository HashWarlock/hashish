module testing

import context
import hashish.internal.model { encode, field, str_field }
import json2

// Only for a plugin/server transaction. The captured registration belongs
// to this directory. A rebind of a different kind cannot invalidate it.
@[noinit]
pub struct PendingFacts {
	store TestThings
	wire  string
}

pub fn (t TestThings) stage_facts(raw string, ctx context.Context) !PendingFacts {
	args := thing_args(raw)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || thing_cancelled(ctx) { return error(unavailable) }
	return PendingFacts{t, encode({
		'args':         json2.Any(args)
		'registration': d.settings.observed(args)
	})}
}

fn (s &RowSettings) observed(args map[string]json2.Any) string {
	if 'summary' !in args { return '' }
	return s.epochs[str_field(args, 'kind')].str()
}

pub fn (pending PendingFacts) commit(ctx context.Context) ! {
	pending.store.request('commitFacts', pending.wire, ctx)!
}

fn (d &PeopleDirectory) commit_facts(mut view PeopleView, request map[string]json2.Any) !json2.Any {
	wire := field(request, 'args')
	if request.len != 2 || wire !is map[string]json2.Any || field(request, 'registration') !is string {
		return error(unavailable)
	}
	args := wire.as_map()
	if str_field(request, 'registration') != d.settings.observed(args) { return error(unavailable) }
	return d.set_facts(mut view, args)!
}
