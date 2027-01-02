module testing

import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// Bootstrap settings are immutable across restarts. Chord rows provide
// names, new places and changes of parent without rewriting those settings.
fn (v &PeopleView) workspace_ids() []string {
	mut ids := v.config.workspaces.clone()
	for key, _ in v.docs {
		if key.starts_with('workspace/') && key.all_after('/') !in v.config.workspaces {
			ids << key.all_after('/')
		}
	}
	return ids
}

fn (v &PeopleView) parent_of(at string) string {
	if at == v.config.pi { return '' }
	if line := v.docs['workspace/' + at] { return str_field(line.as_map(), 'parent') }
	return v.config.parents[at] or { v.config.pi }
}

fn (v &PeopleView) workspace_name(at string) string {
	if line := v.docs['workspace/' + at] { return str_field(line.as_map(), 'name') }
	return at
}

fn (v &PeopleView) workspace_row(at string) map[string]json2.Any {
	if line := v.docs['workspace/' + at] { return line.as_map().clone() }
	return {
		'workspace': json2.Any(at)
		'parent':    v.parent_of(at)
		'name':      at
		'kind':      'test.area'
		'madeAt':    i64(0)
		'madeBy':    json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'pi.things'
		})
	}
}

fn (mut v PeopleView) validate_workspace(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'workspace')
	registered := 'registered' in row
	deferred_row := directory_id(id) && 'removed/' + id in v.docs && id !in v.config.workspaces
	maker := thing_key(field(row, 'madeBy'), false)!
	if row.len != 6 + int(registered) + int('leaf' in row) + int('agents' in row)
		|| ('agents' in row && (!registered || field(row, 'agents') != json2.Any(true)))
		|| ('leaf' in row && (!registered || field(row, 'leaf') != json2.Any(true))) || key != 'workspace/' + id || id == v.config.pi || (!deferred_row && !v.known(id))
		|| (deferred_row && ('made/' + id in v.docs || !label(str_field(row, 'parent')))) || (!deferred_row && !v.known(str_field(row, 'parent'))) || !directory_name(str_field(row, 'name'))
		|| (registered && (field(row, 'registered') != json2.Any(true) || !make_kind_name(str_field(row, 'kind'))
			|| (workspace_maker(str_field(row, 'kind')) && !(str_field(row, 'kind') == 'test.session' && 'agents' in row && 'leaf' in row)) || (!maker.starts_with('plugin/') && !maker.starts_with('person/'))))
		|| (!registered && str_field(row, 'kind') !in ['test.area', 'test.session', 'test.chat',
			'test.leaf', 'test.extra', 'pi.test-places.place'])
		|| (id !in v.config.workspaces && !directory_id(id)) || 'thing/' + id in v.docs
		|| 'person/' + id in v.docs || 'group/' + id in v.docs || 'invite/' + id in v.docs {
		return error(unavailable)
	}
	people_time(field(row, 'madeAt'))!
	if directory_id(id) && id > v.last { v.last = id }
}

struct PrivateParent {
	workspace string
	session   string
}

// A trusted server can make on behalf of a session. It still cannot
// create a private child that the session cannot reach.
fn (v &PeopleView) confirm_private(parent PrivateParent) ! {
	if !v.live_place(parent.session) || parent.session == v.config.pi {
		return error(unavailable)
	}
	party := v.project_party('agent/' + parent.session)!
	decision := roomroles.decide(party.own, party.groups, v.walk(parent.workspace)!, party.grants)!
	if !contracts.creation_private(true, true, roomroles.ranks.index(decision.role)) {
		return error('forbidden/makePrivateNeedsAdmin')
	}
}

fn (mut v PeopleView) make_workspace(args map[string]json2.Any) !json2.Any {
	at := str_field(args, 'workspace')
	kind := str_field(args, 'kind')
	input := field(args, 'input')
	if v.live_place(at) && !v.can_hold(at) {
		return error('invalid/leafHoldsNoWorkspaces')
	}
	if args.len != 5 || !v.live_place(at)
		|| (v.extra_absent && kind == 'test.extra') || (v.session_absent && kind == 'test.session')
		|| (kind == 'pi.test-places.place' && !v.config.places)
		|| kind !in ['test.area', 'test.session', 'test.chat', 'test.leaf', 'test.extra',
			'pi.test-places.place']
		|| !directory_name(str_field(args, 'name')) || input !is map[string]json2.Any
		|| v.workspace_ids().len >= 128 {
		return error(unavailable)
	}
	options := input.as_map()
	if options.len != 0 && (options.len != 1 || kind !in ['test.session', 'test.area',
		'pi.test-places.place'] || (kind != 'test.session' && field(options, 'private') !is bool) || (kind == 'test.session' && field(options, 'shared') !is bool)) {
		return error(unavailable)
	}
	by := field(args, 'by')
	maker := thing_key(by, false)!
	if maker.starts_with('system/') { return error(unavailable) }
	closed := field(options, 'private') == json2.Any(true) || (kind == 'test.session' && field(options, 'shared') == json2.Any(false))
	if closed && maker.starts_with('agent/') {
		parent := PrivateParent{at, maker.all_after('/')}
		v.confirm_private(parent)!
		v.private_parent = parent
	}
	id := v.new_id()!
	if v.known(id) { return error(unavailable) }
	v.docs['workspace/' + id] = json2.Any({
		'workspace': json2.Any(id)
		'parent':    at
		'name':      field(args, 'name')
		'kind':      kind
		'madeAt':    v.now
		'madeBy':    by
	})
	if kind == 'test.session' {
		if v.config.session_agents { v.install_session_agent(id)! }
		agent := json2.Any({
			'kind':    json2.Any('agent')
			'session': id
		})
		v.system_grant(id, 'agent/' + id, agent, 'editor', 'own-agents')
	}
	if closed {
		v.set_private({
			'workspace': json2.Any(id)
			'private':   true
		})!
	}
	if maker.starts_with('person/') {
		v.system_grant(id, maker, by, 'admin', 'maker')
	}
	return json2.Any(id)
}

fn (mut v PeopleView) rename_workspace(args map[string]json2.Any) ! {
	id := str_field(args, 'workspace')
	if args.len != 2 || !v.live_place(id) || id == v.config.pi || !directory_name(str_field(args, 'name')) {
		return error(unavailable)
	}
	mut doc := v.workspace_row(id)
	doc['name'] = field(args, 'name')
	v.docs['workspace/' + id] = json2.Any(doc)
}

// A move may carry assignments outside the subtree of their manager.
// Remove only the affected references. A preview uses a separate view.
fn (mut v PeopleView) prune_workspace(root string) !json2.Any {
	mut roles := 0
	mut invites := 0
	for key in v.docs.keys() {
		invite := key.starts_with('invite/')
		if !invite && !key.starts_with('role/') && !key.starts_with('elevation/') { continue }
		row := v.row(key)!
		group := if invite {
			str_field(row, 'group')
		} else {
			str_field(field(row, 'party').as_map(), 'group')
		}
		if group == '' || 'group/' + group !in v.docs { continue }
		location := if invite { str_field(row, 'workspace') } else { str_field(row, 'at') }
		at := if v.known(location) { location } else { v.item_home(location) }
		manager := field(v.row('group/' + group)!, 'managedBy').as_map()
		if contracts.session_prune(v.below(at, root), str_field(manager, 'kind') == 'workspace',
			v.below(at, str_field(manager, 'workspace'))) {
			if invite {
				if str_field(row, 'pending') != '' { return error(unavailable) }
				invites++
			} else {
				roles++
			}
			v.docs.delete(key)
		}
	}
	return json2.Any({
		'roles':   json2.Any(roles)
		'invites': invites
	})
}

fn (mut v PeopleView) move_workspace(args map[string]json2.Any, report bool) !json2.Any {
	at := str_field(args, 'workspace')
	parent := str_field(args, 'parent')
	to := str_field(args, 'to')
	// A retry at the current parent has no losses and writes no row.
	if args.len == 3 && at != v.config.pi && v.live_place(at) && v.live_place(parent)
		&& parent == to && v.parent_of(at) == parent {
		empty := json2.Any({
			'roles':   json2.Any(0)
			'invites': 0
		})
		if report { return v.workspace_losses(at, v, empty)! }
		return empty
	}
	if args.len != 3 || !contracts.session_move(at != v.config.pi && v.live_place(at), v.live_place(parent),
		v.live_place(to) && v.can_hold(to), v.parent_of(at) != parent, v.below(to, at), to == parent) {
		return error(unavailable)
	}
	mut proposed, uses := v.propose_relocation(at, to)!
	if !report {
		v.docs = proposed.docs.move()
		return uses
	}
	return v.workspace_losses(at, proposed, uses)!
}

// Run the same parent change and group pruning on a separate document
// map for both previews and writes. The original edge remains readable.
fn (v &PeopleView) propose_relocation(at string, to string) !(PeopleView, json2.Any) {
	mut proposed := PeopleView{ ...v, docs: v.docs.clone() }
	mut row := v.workspace_row(at)
	row['parent'] = json2.Any(to)
	proposed.docs['workspace/' + at] = json2.Any(row)
	uses := proposed.prune_workspace(at)!
	return proposed, uses
}

fn (v &PeopleView) workspace_losses(at string, proposed &PeopleView, uses json2.Any) !json2.Any {
	prior_walk := v.walk(at)!
	after := proposed.walk(at)!
	mut candidates := map[string]bool{}
	mut lost := []json2.Any{}
	mut things := []json2.Any{}
	for key in sorted_keys(v.docs.keys()) {
		row := v.row(key)!
		if key.starts_with('thing/') {
			id := str_field(row, 'thing')
			if v.available_item(at, id) && !proposed.available_item(at, id) {
				things << json2.Any({
					'thing': json2.Any(id)
					'name':  field(row, 'name')
					'kind':  field(row, 'kind')
				})
			}
		} else if (key.starts_with('role/') || key.starts_with('elevation/')) && prior_walk.any(it.at == str_field(row, 'at')) {
			candidates[thing_key(field(row, 'party'), true)!] = true
		}
	}
	for party in sorted_keys(candidates.keys()) {
		old := v.project_party(party)!
		now := proposed.project_party(party)!
		role := roomroles.decide(old.own, old.groups, prior_walk, old.grants)!.role
		if role != 'none' && roomroles.decide(now.own, now.groups, after, now.grants)!.role == 'none' {
			lost << json2.Any({
				'partyKey': json2.Any(party)
				'role':     role
			})
		}
	}
	return json2.Any({
		'parties':         json2.Any(lost)
		'things':          things
		'unseenThings':    0
		'unseenParties':   0
		'groupUses':       uses
		'choices':         []json2.Any{}
		'archivedLeftOut': v.parent_of(at) != proposed.parent_of(at) && v.workspace_ids().any(!v.live_place(it) && v.below(it, at))
	})
}

fn (v &PeopleView) workspace_list(method string, args map[string]json2.Any) ![]json2.Any {
	mut rows := []json2.Any{}
	mut ids := v.workspace_ids()
	ids << v.config.pi
	for id in sorted_keys(ids) {
		if !v.live_place(id) { continue }
		if method == 'workspaces.one' && id != str_field(args, 'workspace') { continue }
		if method == 'workspaces.children' && v.parent_of(id) != str_field(args, 'parent') {
			continue
		}
		mut row := v.workspace_row(id)
		row['private'] = json2.Any('private/' + id in v.docs)
		if 'hidden/' + id in v.docs || str_field(row, 'kind') in ['test.session', 'test.chat'] {
			row['showsThings'] = json2.Any(false)
		}
		row['opensWith'] = v.opens_with(id)
		rows << json2.Any(row)
	}
	return rows
}
