module testing

import context
import hashish.internal.contracts
import hashish.internal.model { digest, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// A workspace can lose its declaration. A recorded leaf remains a leaf,
// including while restoring a host with a different set of plugins.
fn (v &PeopleView) can_hold(at string) bool {
	row := v.workspace_row(at)
	return contracts.making_container(v.known(at), v.holds_children(str_field(row, 'kind')), 'leaf' in row)
}

fn (v &PeopleView) single_kind(name string) bool {
	return name in ['test.defaults', 'test.kit'] || (v.config.making_rules && name in [
		'test.switches',
		'test.preset',
	])
}

fn (v &PeopleView) only_below(row map[string]json2.Any) bool {
	return 'belowOnly' in row || (v.config.making_rules && str_field(row, 'kind') == 'test.preset')
}

const making_seed_key = 'seed/test.switches'

// Bootstrap the test-making facet in the owner's transaction. An ordinary
// create cannot request a fixed flag or become the root seed.
fn (mut v PeopleView) install_making_seed() ! {
	args := {
		'workspace': json2.Any(v.config.pi)
		'kind':      'test.switches'
		'name':      'Switches'
		'input':     json2.Any(map[string]json2.Any{})
		'by':        json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'test.maker'
		})
	}
	id := v.make_item(args)!.str()
	mut row := v.row('thing/' + id)!.clone()
	row['fixed'] = true
	v.docs['thing/' + id] = json2.Any(row)
	v.docs[making_seed_key] = json2.Any({
		'thing': json2.Any(id)
		'name':  'test.switches'
		'input': digest(json2.Any(args))
	})
}

fn (v &PeopleView) check_item_rules(row map[string]json2.Any, maker string) ! {
	at := str_field(row, 'workspace')
	id := str_field(row, 'thing')
	registered := 'retire' in row
	if 'belowOnly' in row && ((!registered && 'makeRequest' !in row) || field(row, 'belowOnly') != json2.Any(true)) {
		return error(unavailable)
	}
	if v.only_below(row) && contracts.making_location(false, true, v.can_hold(at), false, false) == 2 {
		return error('invalid/appliesOnlyBelow')
	}
	fixed := 'fixed' in row
	mut seed := false
	if v.config.making_rules {
		seed = str_field(v.row(making_seed_key)!, 'thing') == id
		if seed && (str_field(row, 'kind') != 'test.switches' || maker != 'plugin/test.maker') {
			return error(unavailable)
		}
	}
	if v.config.radius && str_field(row, 'kind') == radius_account {
		if maker != 'plugin/pi.radius' || at != v.config.pi || field(row, 'fixed') != json2.Any(true)
			|| str_field(v.row(radius_key)!, 'account') != id || !directory_id(id) || registered {
			return error(unavailable)
		}
		return
	}
	if str_field(row, 'kind') == session_agent_kind {
		if maker != 'plugin/pi.sessions' || v.row_kind(at) != 'test.session'
			|| field(row, 'fixed') != json2.Any(true) || row.len != 7 {
			return error(unavailable)
		}
		return
	}
	if !fixed && !seed { return }
	part := v.known(at) && field(v.workspace_row(at), 'registered') == json2.Any(true)
	if !contracts.making_fixed(fixed, seed, registered, part, at == v.config.pi) || field(row, 'fixed') != json2.Any(true) {
		return error(unavailable)
	}
}

fn (v &PeopleView) check_item_destination(row map[string]json2.Any, dest string) ! {
	id := str_field(row, 'thing')
	kind := str_field(row, 'kind')
	single := v.single_kind(kind) || 'single' in row
	mut outside := false
	mut duplicate := false
	prefix := 'role/' + id + '/'
	for key, data in v.docs {
		if key.starts_with(prefix + 'group/') && !v.permitted_party(dest, key[prefix.len..]) {
			outside = true
		}
		if key.starts_with('thing/') && str_field(data.as_map(), 'workspace') == dest && str_field(data.as_map(), 'kind') == kind && (single || 'single' in data.as_map()) {
			duplicate = true
		}
	}
	match contracts.making_location('fixed' in row, v.only_below(row), v.can_hold(dest), duplicate, outside) {
		1 { return error('invalid/fixedStays') }
		2 { return error('invalid/appliesOnlyBelow') }
		3 { return error('invalid/oneHere') }
		4 { return error('invalid/groupOutsideSubtree') }
		else {}
	}
}

// A list of usable rows differs from a management list. For example, a
// person can remove an agents-only tool without being able to use it.
pub struct ListedItem {
pub:
	thing  string
	kind   string
	hidden bool
}

// Nearest last, with hidden candidates from the parent only. A hidden
// candidate needs both Hide here and a usable role if the row were shown.
pub fn (w HeldWorkspace) listed_items(kind string, ctx context.Context) ![]ListedItem {
	v, r, snapshot, origin := w.read_workspace(ctx)!
	steps := v.walk(w.at)!
	mut homes := map[string][]string{}
	for key in sorted_keys(v.docs.keys()) {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		name := v.row_kind(id)
		if kind != '' && name != kind { continue }
		if name in ['test.board', 'test.guard'] && v.boards_absent { continue }
		homes[v.item_home(id)] << id
	}
	mut shown := []ListedItem{}
	mut hidden := []ListedItem{}
	for step in steps.reverse() {
		for id in homes[step.at] {
			available := v.available_item(w.at, id)
			if !available && (!r.right(5) || steps.len < 2 || !v.available_item(steps[1].at, id)) {
				continue
			}
			a := roomroles.decide_item(r.viewer.own, r.viewer.groups, steps, r.viewer.grants, id, step.at)!
			name := v.row_kind(id)
			ticks, _ := v.policy_ticks(name, roomroles.ranks.index(a.role), r.worker)
			if ticks.len == 0 { continue }
			entry := ListedItem{id, name, !available}
			if available { shown << entry } else { hidden << entry }
		}
	}
	_, access, now, active := w.read_workspace(ctx)!
	if origin != active || snapshot.serial != now.serial || snapshot.generation != now.generation || now.opened < snapshot.opened || access != r {
		return error(unavailable)
	}
	shown << hidden
	return shown
}
