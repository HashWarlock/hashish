module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// The keys follow Pi's partyKey and sourceKey. Plugin source names may
// themselves contain a slash. Only the plugin must be a single component.
fn thing_key(item json2.Any, party bool) !string {
	if item !is map[string]json2.Any { return error(unavailable) }
	row := item.as_map()
	kind := str_field(row, 'kind')
	if party {
		if kind !in ['person', 'agent', 'group'] { return error(unavailable) }
	} else if kind !in ['person', 'agent', 'thing', 'plugin', 'invite', 'system', 'manual'] {
		return error(unavailable)
	}
	if kind == 'manual' && row.len == 1 { return 'manual' }
	key := match kind {
		'agent' { 'session' }
		'system' { 'as' }
		else { kind }
	}
	id := str_field(row, key)
	if !thing_text(id) || (kind == 'plugin' && id.contains('/')) { return error(unavailable) }
	if kind == 'plugin' && 'name' in row {
		name := str_field(row, 'name')
		if row.len != 3 || !thing_text(name) { return error(unavailable) }
		return kind + '/' + id + '/' + name
	}
	if row.len != 2 || kind == 'manual' { return error(unavailable) }
	return kind + '/' + id
}

fn thing_query(name string, raw string) !ThingRequest {
	args := thing_args(raw)!
	method, key := match name {
		'thing' { 'things.one', 'thing' }
		'workspace' { 'workspaces.one', 'workspace' }
		'placeOf' { 'places.one', 'thing' }
		'person' { 'persons.one', 'person' }
		'group' { 'groups.one', 'group' }
		'madeBy' { 'things.ofMaker', 'by' }
		'children' { 'workspaces.children', 'parent' }
		'placesIn' { 'places.here', 'workspace' }
		'rolesAt' { 'roles.at', 'at' }
		'rolesOf' { 'roles.ofParty', 'party' }
		'elevationsAt' { 'elevations.at', 'at' }
		'elevationsOf' { 'elevations.ofParty', 'party' }
		'switchesIn' { 'switches.here', 'workspace' }
		'persons' { 'persons.all', '' }
		'groupsOf' { 'groupMembers.ofPerson', 'person' }
		'membersOf' { 'groupMembersNamed.ofGroup', 'group' }
		else { return error(unavailable) }
	}
	mut filter := map[string]json2.Any{}
	match key {
		'' {
			if args.len > 0 { return error(unavailable) }
		}
		'party' {
			if args.len != 1 { return error(unavailable) }
			filter['partyKey'] = thing_key(field(args, key), true)!
		}
		'by' {
			kind := str_field(args, 'kind')
			if args.len != 2 || !thing_text(kind) { return error(unavailable) }
			filter['kind'] = kind
			filter['sourceKey'] = thing_key(field(args, key), false)!
		}
		else {
			value := str_field(args, key)
			if args.len != 1 || !thing_text(value) { return error(unavailable) }
			filter[key] = value
		}
	}
	return ThingRequest{ method: method, args: encode(filter), limit: if method.ends_with('.one') {
		1
	} else {
		100
	} }
}

// Single reads return zero or one row. A paged read never hands the caller
// a partial collection, including after revocation or an adapter failure.
pub fn (t TestThings) read(name string, keys string, ctx context.Context) ![]string {
	query := thing_query(name, keys)!
	mut s := t.instance
	s.enter()!
	defer { s.work.done() }
	mut after := ''
	mut seen := map[string]bool{}
	mut rows := []string{}
	mut size := 0
	for page in 1 .. 129 {
		if !s.live() || thing_cancelled(ctx) { return error(unavailable) }
		raw := t.service.invoke(ThingRequest{ ...query, after: after }, ctx)!
		reply := thing_args(raw)!
		size += raw.len
		batch := field(reply, 'items')
		more := 'next' in reply
		cursor := str_field(reply, 'next')
		if reply.len != 1 + int(more) || batch !is []json2.Any || (more && !thing_text(cursor)) {
			return error(unavailable)
		}
		items := batch.as_array()
		step := contracts.fixture_thing_page(s.live(), thing_cancelled(ctx), query.limit == 1,
			items.len, page, size, more, cursor in seen)
		if step == 0 { return error(unavailable) }
		for item in items {
			if item !is map[string]json2.Any { return error(unavailable) }
			rows << encode(item)
		}
		if step == 1 { return rows }
		seen[cursor] = true
		after = cursor
	}
	return error(unavailable)
}
