module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// All three reads use a fresh directory revision and the held identity.
// They never accept a list of roles, a reader or a path from the client.
pub fn (w HeldWorkspace) share_rows(ctx context.Context) ![]string {
	t := w.host.things_store(ctx)!
	data := t.people_as(w.actor, 'shareRows', encode({
		'workspace': json2.Any(w.at)
	}), ctx)!
	return thing_json(data)!.as_array().map(encode(it))
}

pub fn (w HeldWorkspace) locate_person(person string, ctx context.Context) !string {
	t := w.host.things_store(ctx)!
	return t.people_as(w.actor, 'locatePerson', encode({
		'workspace': json2.Any(w.at)
		'person':    person
	}), ctx)!
}

pub fn (w HeldWorkspace) child_elevations(ctx context.Context) !map[string]int {
	t := w.host.things_store(ctx)!
	data := t.people_as(w.actor, 'childCounts', encode({
		'workspace': json2.Any(w.at)
	}), ctx)!
	return json2.decode[map[string]int](data, strict: true)!
}

struct ReadShare {
	at             string
	reader         PeopleRoles
	walk           []roomroles.Step
	stored         map[string][]roomroles.Grant
	indexed        map[string][]roomroles.Grant
	actor          Actor
	on             string
	home           string
	manager        bool
	members        map[string][]string
	observe_person ?fn (string)
}

fn (v &PeopleView) workspace_share(actor Actor, method string, args map[string]json2.Any) !string {
	if actor.kind != 'person' || args.len != 1 + int(method == 'locatePerson') {
		return error(unavailable)
	}
	at := str_field(args, 'workspace')
	p := v.projection(actor)!
	walk := v.walk(at)!
	if roomroles.decide(p.own, p.groups, walk, p.grants)!.role == 'none' {
		return error(unavailable)
	}
	if method == 'childCounts' {
		mut counts := map[string]int{}
		for id in v.workspace_ids() {
			if !v.live_place(id) || v.parent_of(id) != at { continue }
			if roomroles.decide(p.own, p.groups, v.walk(id)!, p.grants)!.role != 'none' {
				counts[id] = 0
			}
		}
		for key, doc in v.docs {
			if !key.starts_with('elevation/') { continue }
			row := doc.as_map()
			session := str_field(field(row, 'party').as_map(), 'session')
			if session in counts && v.elevation_phase(row)! == 2 { counts[session]++ }
		}
		return json2.encode(counts)
	}
	read := v.sharing_scope(actor, p, walk, at, '', false)
	if method == 'locatePerson' { return v.locate_row(actor, read, str_field(args, 'person'))! }
	mut rows := []json2.Any{}
	for party in read.keys() {
		row := v.share_row(read, party)!
		if row.len != 0 { rows << json2.Any(row) }
	}
	return encode(json2.Any(rows))
}

fn (v &PeopleView) share_label(p PeopleRoles, key string) !string {
	if key.starts_with('agent/') {
		session := key.all_after('/')
		live := v.live_place(session)
		visible := live && roomroles.decide(p.own, p.groups, v.walk(session)!, p.grants)!.role != 'none'
		if contracts.sharing_session(live, visible) != 2 {
			return ''
		}
		return v.workspace_name(session)
	}
	return str_field(v.row(key)!, 'name')
}

fn (v &PeopleView) share_by(p PeopleRoles, by json2.Any) !json2.Any {
	row := by.as_map()
	kind := str_field(row, 'kind')
	id := str_field(row, kind)
	missing := json2.Any({
		'kind': json2.Any('removed')
	})
	match kind {
		'person' {
			if 'person/' + id !in v.docs { return missing }
			return json2.Any({
				'kind':   json2.Any('person')
				'person': id
				'name':   v.share_label(p, 'person/' + id)!
			})
		}
		'agent' {
			s := str_field(row, 'session')
			if !v.live_place(s) { return missing }
			display := v.share_label(p, 'agent/' + s)!
			return json2.Any({
				'kind':    json2.Any('agent')
				'session': s
				'name':    display
				'unnamed': display == ''
			})
		}
		'system' { return by }
		'plugin' {
			return json2.Any({
				'kind':   json2.Any('plugin')
				'plugin': id
			})
		}
		else { return missing }
	}
}

fn relative_site(at string, here string) json2.Any {
	if at == here { return json2.Any(json2.null) }
	return json2.Any(at)
}

fn (v &PeopleView) share_row(r ReadShare, key string) !map[string]json2.Any {
	return v.share_entry(r, key)!.row
}

struct ShareEntry {
	row   map[string]json2.Any
	named []string
}

fn (v &PeopleView) share_entry(r ReadShare, key string) !ShareEntry {
	answer := r.role(key, r.rows_for(key, r.indexed))!
	if answer.role == 'none' { return ShareEntry{} }
	id := key.all_after('/')
	agent := key.starts_with('agent/')
	if agent && !v.live_place(id) { return ShareEntry{} }
	// Owner status and name come from a single keyed lookup.
	person := if key.starts_with('person/') {
		if note := r.observe_person { note(key) }
		v.row(key) or { return ShareEntry{} }
	} else {
		map[string]json2.Any{}
	}
	owner := field(person, 'owner') == json2.Any(true)
	at := if owner { v.config.pi } else { answer.at }
	winner := if owner { key } else { answer.party }
	ordinary := v.docs[role_key(at, winner)] or { json2.Any(map[string]json2.Any{}) }
	here := ordinary.as_map()
	grant := v.docs[elevation_key(at, winner)] or { json2.Any(map[string]json2.Any{}) }
	decides := !owner && str_field(here, 'role') != 'admin' && grant.as_map().len != 0 && v.elevation_phase(grant.as_map())! == 2
	mut elevated := map[string]json2.Any{}
	if decides {
		elevated = grant.as_map().clone()
	} else {
		for step in r.walk {
			doc := v.docs[elevation_key(step.at, key)] or { continue }
			if v.elevation_phase(doc.as_map())! == 2 {
				elevated = doc.as_map().clone()
				break
			}
		}
	}
	mut detail := json2.Any(json2.null)
	if elevated.len != 0 {
		plain := r.role(key, r.rows_for(key, r.stored))!
		detail = json2.Any({
			'from':    relative_site(str_field(elevated, 'at'), r.at)
			'by':      v.share_by(r.reader, field(elevated, 'by'))!
			'until':   field(elevated, 'until')
			'decides': decides
			'under':   plain.role
		})
	}
	mut by := v.share_by(r.reader, if decides { field(elevated, 'by') } else { field(here, 'by') })!
	if !decides && str_field(field(here, 'source').as_map(), 'kind') == 'invite' {
		by = json2.Any({
			'kind':  json2.Any('link')
			'maker': by
		})
	}
	name := if person.len > 0 { str_field(person, 'name') } else { v.share_label(r.reader, key)! }
	mut named := []string{}
	if !decides { share_setter(field(here, 'by'), mut named) }
	if elevated.len != 0 { share_setter(field(elevated, 'by'), mut named) }
	if decides && winner != key { named << winner }
	set := contracts.sharing_set(decides, roomroles.ranks.index(str_field(here, 'role')), roomroles.ranks.index(answer.role))
	site := r.target()
	kind := key.all_before('/')
	mut target := {
		'kind': json2.Any(kind)
	}
	target[if agent { 'session' } else { kind }] = json2.Any(id)
	row := {
		'partyKey':   json2.Any(key)
		'party':      target
		'name':       name
		'unnamed':    agent && name == ''
		'role':       answer.role
		'extras':     []json2.Any{}
		'from':       relative_site(at, site)
		'by':         by
		'set':        roomroles.ranks[set]
		'rowHere':    role_key(site, key) in v.docs
		'opens':      v.share_opens(r, key)!
		'extrasHere': []json2.Any{}
		'owner':      owner
		'elevation':  detail
	}
	return ShareEntry{row, named}
}

// A person with no row of their own must be both present and visible
// through a group. Pick the nearest visible group with a stable key tie.
fn (v &PeopleView) locate_row(actor Actor, r ReadShare, id string) !string {
	key := 'person/' + id
	if key !in v.docs { return error(unavailable) }
	p := PeopleRoles{ own: key, groups: r.members[key] }
	if r.role(key, r.rows_for(key, r.indexed))!.role == 'none' {
		return error(unavailable)
	}
	if p.own in r.stored {
		row := v.share_row(r, p.own)!
		if row.len == 0 { return error(unavailable) }
		return encode({
			'row':     json2.Any(row)
			'through': json2.null
		})
	}
	mut best := map[string]json2.Any{}
	mut level := r.walk.len
	mut through := ''
	for group in p.groups {
		gid := group.all_after('/')
		row := v.share_row(r, group)!
		if row.len == 0 || v.access(actor, gid)! == 'none' { continue }
		from := str_field(row, 'from')
		depth := if from == '' { 0 } else { r.walk.map(it.at).index(from) }
		if !contracts.sharing_nearer(true, depth, level, gid < through) { continue }
		level = depth
		best = row.clone()
		through = gid
	}
	if through == '' { return error(unavailable) }
	best['partyKey'] = json2.Any(p.own)
	best['party'] = directory_party(id)
	best['name'] = field(v.row(p.own)!, 'name')
	best['rowHere'] = json2.Any(false)
	best['owner'] = json2.Any(false)
	best['opens'] = json2.Any(true)
	best['extrasHere'] = json2.Any([]json2.Any{})
	return encode({
		'row':     json2.Any(best)
		'through': through
	})
}
