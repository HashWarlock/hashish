module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// Read a sheet from one committed revision. Each request is reauthorized,
// including a repeated read after the dialog was already opened.
pub struct ShareDetails {
pub:
	list      string
	workspace string
	invite    string
	person    string
	agents_on string
}

pub fn (t TestThings) share_details(header string, q ShareDetails, ctx context.Context) ![]string {
	roles := q.list == 'personRoles'
	if q.list !in ['personRoles', 'agents', 'linkPeople', 'links']
		|| (roles && !directory_id(q.person)) || (!roles && q.person != '')
		|| (q.list == 'linkPeople' && !directory_id(q.invite)) || (q.list != 'linkPeople' && q.invite != '')
		|| (q.list == 'agents' && !make_kind_name(q.agents_on)) || (q.list != 'agents' && q.agents_on != '') {
		return error(unavailable)
	}
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(ctx)!
	p := v.group_projection(actor)!
	at := if q.workspace == '' { t.pi } else { q.workspace }
	owner := actor.kind == 'person' && v.owner_flag(actor.id)
	manager := !roles && v.live_place(at) && v.workspace_admin(p, at)!
	if !contracts.detail_allowed(roles, owner, manager) { return error(unavailable) }
	mut items := map[string]string{}
	if roles {
		items = v.person_assignments(q.person)!
	} else {
		r := v.sharing_scope(actor, p, v.walk(at)!, at, '', manager)
		items = match q.list {
			'agents' { v.agent_items(r, d.available_makers(), q.agents_on)! }
			'links' { v.visible_invitations(r)! }
			else { v.invited_people(r, q.invite)! }
		}
	}
	mut out := []string{}
	for key in sorted_keys(items.keys()) { out << items[key] }
	d.check_observer(v, p, actor, ctx)!
	return out
}

fn (v &PeopleView) person_assignments(person string) !map[string]string {
	mut items := map[string]string{}
	if 'person/' + person !in v.docs { return items }
	for key, doc in v.docs {
		if !key.starts_with('role/') || !key.ends_with('/person/' + person) { continue }
		row := doc.as_map()
		at := str_field(row, 'at')
		home := v.item_home(at)
		place := if home == '' { at } else { home }
		if !v.live_place(place) { continue }
		if v.walk(place)!.any(!v.live_place(it.at)) { continue }
		items[at] = encode({
			'at':        json2.Any(at)
			'workspace': place
			'place':     v.workspace_name(place)
			'thing':     v.named_target(if home == '' { '' } else { at })!
			'role':      field(row, 'role')
			'extras':    field(row, 'extras')
		})
	}
	return items
}

fn (v &PeopleView) named_target(id string) !json2.Any {
	if id == '' { return json2.Any(json2.null) }
	return json2.Any({
		'thing': json2.Any(id)
		'name':  field(v.row('thing/' + id)!, 'name')
	})
}

fn (v &PeopleView) agent_items(r ReadShare, catalog MakeCatalog, face string) !map[string]string {
	mut result := map[string]string{}
	agent := 'agent/' + r.at
	own := role_key(r.at, agent) in v.docs
	if !own { return result }
	for key, doc in v.docs {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		kind := str_field(doc.as_map(), 'kind')
		matched := catalog.accepts({
			'category': json2.Any('interface')
			'kind':     face
		}, kind)
		if !matched || !v.available_item(r.at, id) { continue }
		viewer := v.on_item(r.reader, r.at, id)!
		worker := roomroles.decide_item(agent, [], r.walk, r.reader.grants, id, v.item_home(id))!
		seen, _ := v.policy_ticks(kind, roomroles.ranks.index(viewer.role), r.actor.kind == 'worker')
		acts, _ := v.policy_ticks(kind, roomroles.ranks.index(worker.role), true)
		if contracts.detail_agent(r.manager, own, matched, seen.len > 0, acts.len > 0) {
			result[id] = encode({
				'thing': json2.Any(id)
			})
		}
	}
	return result
}

// Include both kinds of grants and people the link created even after
// their grant is removed. Exclude parties who no longer have an account.
fn (v &PeopleView) brought_people() !map[string]map[string]bool {
	mut brought := map[string]map[string]bool{}
	for key, doc in v.docs {
		if key.all_before('/') !in ['role', 'member', 'person'] { continue }
		row := doc.as_map()
		source := field(row, if key.starts_with('person/') { 'madeBy' } else { 'source' }).as_map()
		if str_field(source, 'kind') != 'invite' { continue }
		mut person := str_field(row, 'person')
		if key.starts_with('role/') {
			at := str_field(row, 'at')
			if !v.live_place(at) && !v.live_place(v.item_home(at)) { continue }
			person = str_field(field(row, 'party').as_map(), 'person')
		}
		if person != '' && 'person/' + person in v.docs {
			brought[str_field(source, 'invite')][person] = true
		}
	}
	return brought
}

fn (v &PeopleView) invited_people(r ReadShare, invite string) !map[string]string {
	mut people := map[string]string{}
	source := 'invite/' + invite
	link := v.docs[source] or { return people }
	row := link.as_map()
	target := str_field(row, 'target')
	same := str_field(row, 'workspace') == r.at
	if !contracts.detail_visible(same, target == '' || v.available_item(r.at, target), true, false, false) {
		return people
	}
	brought := v.brought_people()!
	owned, retained := v.retained_people({
		source: true
	})!
	for person, _ in brought[invite] {
		key := 'person/' + person
		goes := contracts.link_forget(person in owned, person == v.machine || v.owner_flag(person), person in retained)
		people[person] = encode({
			'person': json2.Any(person)
			'name':   field(v.row(key)!, 'name')
			'opens':  v.share_route(r, key, true)!
			'goes':   goes
		})
	}
	return people
}

// Whitelist the visible columns. Neither a verifier nor a redeemable
// credential, pending identity or key-store flag is part of these rows.
fn (v &PeopleView) visible_invitations(r ReadShare) !map[string]string {
	mut links := map[string]string{}
	brought := v.brought_people()!
	for key, doc in v.docs {
		if !key.starts_with('invite/') { continue }
		row := doc.as_map()
		id := str_field(row, 'invite')
		if str_field(row, 'workspace') != r.at { continue }
		target := str_field(row, 'target')
		limit := people_time(field(row, 'limit'))!
		used := people_time(field(row, 'used'))!
		expiry := people_time(field(row, 'expires'))!
		open := expiry > v.now && (limit == 0 || used < limit)
		if !contracts.detail_visible(true, target == '' || v.available_item(r.at, target), false, open, id in brought) {
			continue
		}
		group := str_field(row, 'group')
		mut named := json2.Any(json2.null)
		if label := v.docs['group/' + group] {
			named = json2.Any({
				'group': json2.Any(group)
				'name':  field(label.as_map(), 'name')
			})
		}
		links[id] = encode({
			'invite':    json2.Any(id)
			'note':      field(row, 'note')
			'role':      field(row, 'role')
			'target':    v.named_target(target)!
			'uses':      if limit == 0 { json2.Any('unlimited') } else { json2.Any(limit) }
			'used':      used
			'group':     named
			'expiresAt': expiry
			'by':        v.share_by(r.reader, field(row, 'by'))!
		})
	}
	return links
}
