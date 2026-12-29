module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// Resolve each grant site once per snapshot. A direct item grant can
// put its home on the path without giving any role on the home itself.
fn (v &PeopleView) presence_paths(p PeopleRoles) !map[string]bool {
	mut paths := map[string]bool{}
	mut looked := map[string]bool{}
	for grant in p.grants {
		if grant.party != p.own && grant.party !in p.groups { continue }
		if grant.at in looked || (grant.role == 'none' && !grant.elevated) { continue }
		looked[grant.at] = true
		mut site := grant.at
		if v.live_place(site) {
			if roomroles.decide(p.own, p.groups, v.walk(site)!, p.grants)!.role == 'none' {
				continue
			}
		} else {
			home := v.item_home(site)
			if !v.live_place(home) || v.on_item(p, home, site)!.role == 'none' { continue }
			site = home
		}
		for step in v.walk(site)! {
			if step.at in paths { break }
			paths[step.at] = true
		}
	}
	return paths
}

// A path through a workspace is never a grant to see its access summary.
pub struct WorkspaceChild {
pub:
	workspace string
	kind      string
	name      string
	leaf      bool
	presence  json2.Any
}

fn (v &PeopleView) child_presence(at string, viewer PeopleRoles, present bool) !json2.Any {
	if !present {
		return json2.Any({
			'kind': json2.Any('inert')
		})
	}
	mut count := 0
	mut elevated := 0
	for key, doc in v.docs {
		if key.starts_with('elevation/') && key.ends_with('/agent/' + at) {
			elevated++
		}
		if !key.starts_with('role/' + at + '/') { continue }
		party := thing_key(field(doc.as_map(), 'party'), true)!
		if str_field(doc.as_map(), 'role') == 'none' || party == viewer.own { continue }
		if party.starts_with('group/') || (party.starts_with('person/') && !v.owner_flag(party.all_after('/'))) {
			count++
		}
	}
	return json2.Any({
		'kind':   json2.Any('present')
		'access': json2.Any({
			'private':  json2.Any('private/' + at in v.docs)
			'count':    count
			'elevated': elevated
		})
	})
}

fn (v &PeopleView) holds_children(kind string) bool {
	return kind !in ['test.session', 'test.leaf', 'test.chat'] && !(kind == 'test.extra' && v.extra_absent)
}

// A synchronous navigation snapshot. Facts, marks and item lists have
// their own admission checks. Never upgrade an inert row to a writer.
pub fn (t TestThings) workspace_children(header string, workspace string, ctx context.Context) ![]WorkspaceChild {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, now: d.config.clock()!, docs: d.settings.cache, extra_absent: d.settings.extra_absent }
	at := if workspace == '' { v.config.pi } else { workspace }
	p := v.group_projection(actor)!
	paths := v.presence_paths(p)!
	present := roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!.role != 'none'
	if contracts.session_visibility(v.live_place(at), present, at in paths) == 0 {
		return error(unavailable)
	}
	mut out := []WorkspaceChild{}
	for id in sorted_keys(v.workspace_ids()) {
		if v.parent_of(id) != at || !v.live_place(id) { continue }
		seen := roomroles.decide(p.own, p.groups, v.walk(id)!, p.grants)!.role != 'none'
		status := contracts.session_visibility(true, seen, id in paths)
		if status == 0 { continue }
		kind := v.row_kind(id)
		out << WorkspaceChild{id, kind, v.workspace_name(id), !v.holds_children(kind), v.child_presence(id, p, status == 2)!}
	}
	now := d.config.clock()!
	if !contracts.workspace_turn(d.host.signed_action(actor, 'scopeAccess'), !thing_cancelled(ctx), v.now, now) {
		return error(unavailable)
	}
	if now != v.now {
		later := PeopleView{ config: d.config, now: now, docs: v.docs }
		if later.group_projection(actor)! != p { return error(unavailable) }
	}
	return out
}

// The removable workspace plugin changes the catalog in memory. Losing a
// declaration does not delete existing rows, but prevents new children.
pub fn (t TestThings) extra_workspace_kind(installed bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut settings := d.settings
	if settings.extra_absent != installed { return }
	settings.extra_absent = !installed
	settings.generation++
}
