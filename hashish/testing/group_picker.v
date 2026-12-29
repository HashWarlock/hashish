module testing

import context
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2

pub struct GroupChoice {
pub:
	group         string
	name          string
	roster_plugin string
	members       int
}

// Request the group section of Share as a signed-in workspace Admin.
// Include a distinct member count only for groups visible to the caller.
pub fn (t TestThings) share_groups(header string, workspace string, ctx context.Context) ![]GroupChoice {
	args := encode({
		'workspace': json2.Any(workspace)
	})
	raw := t.people_call(header, 'shareGroups', args, ctx)!
	return json2.decode[[]GroupChoice](raw, strict: true)!
}

fn (v &PeopleView) share_groups(actor Actor, at string) ![]GroupChoice {
	p := v.projection(actor)!
	if !v.workspace_admin(p, at)! { return error(unavailable) }
	owner := v.owner_flag(actor.id)
	mut counts := map[string]int{}
	mut seen := map[string]bool{}
	for key, doc in v.docs {
		if !key.starts_with('member/') { continue }
		group := str_field(doc.as_map(), 'group')
		pair := group + '/' + str_field(doc.as_map(), 'person')
		if pair in seen { continue }
		seen[pair] = true
		counts[group]++
	}
	mut choices := []GroupChoice{}
	for key in sorted_keys(v.docs.keys()) {
		if !key.starts_with('group/') || !v.permitted_party(at, key) { continue }
		row := v.row(key)!
		manager := field(row, 'managedBy')
		scope := synced_manager(manager)
		if scope != '' && !v.sources[scope].verified { continue }
		here := str_field(manager.as_map(), 'workspace') == at
		if !owner && !here && !v.meets(p, key)! { continue }
		id := str_field(row, 'group')
		plugin := if scope != '' { scope.all_after('/').all_before('/') } else { '' }
		choices << GroupChoice{id, str_field(row, 'name'), plugin, counts[id]}
	}
	return choices
}
