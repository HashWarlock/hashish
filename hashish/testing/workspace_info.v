module testing

import context
import hashish.internal.model { encode, field, str_field }
import json2

pub struct ArchiveStatus {
pub:
	workspace string
	archived  bool
}

// A trusted store lookup. Each archive stamps the affected descendants in
// the same publication. A cut removes those keys before any delayed sweep.
// Never turn possession of a workspace ID into a signed access decision.
pub fn (t TestThings) archived_of(ids []string, ctx context.Context) ![]ArchiveStatus {
	d := t.service.directory or { return error(unavailable) }
	if ids.len > 4096 { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, docs: d.settings.cache }
	mut out := []ArchiveStatus{}
	mut seen := map[string]bool{}
	for at in ids {
		if !label(at) { return error(unavailable) }
		if at in seen || !v.known(at) { continue }
		seen[at] = true
		out << ArchiveStatus{at, !v.live_place(at)}
	}
	return out
}

fn (v &PeopleView) line_info(at string, present bool) json2.Any {
	row := v.workspace_row(at)
	mut info := {
		'workspace': json2.Any(at)
		'present':   present
		'parent':    field(row, 'parent')
		'kind':      field(row, 'kind')
		'name':      field(row, 'name')
		'opensWith': v.opens_with(at)
	}
	if at == v.config.pi {
		info['parent'] = json2.null
		info['kind'] = 'pi.things.pi'
		info['name'] = 'Root'
	}
	if present {
		info['private'] = json2.Any('private/' + at in v.docs)
		info['showsThings'] = json2.Any('hidden/' + at !in v.docs && str_field(row, 'kind') !in [
			'test.session',
			'test.chat',
		])
	}
	return json2.Any(info)
}

// Inert ancestors on the path to an authorized child expose only the
// navigation fields. Activity and child visibility have independent gates.
pub fn (t TestThings) workspace_info(header string, workspace string, ctx context.Context) !string {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, now: d.config.clock()!, docs: d.settings.cache }
	at := if workspace == '' { v.config.pi } else { workspace }
	scope := v.scope_access(actor, at)!
	value := encode(v.line_info(at, scope.present))
	if !d.host.signed_action(actor, 'scopeAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	return value
}
