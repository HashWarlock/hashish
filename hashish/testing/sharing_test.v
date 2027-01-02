module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.roomroles
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct ShareTraceCorpus {
	revision string
	cases    []ShareTraceCase
}

struct ShareTraceCase {
	file   string
	line   int
	title  string
	minted []string
	steps  []ShareTraceStep
}

struct ShareTraceStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn trace_share_corpus() !ShareTraceCorpus {
	return json2.decode[ShareTraceCorpus]($embed_file('testdata/sharing.json').to_string(),
		strict: true
	)!
}

fn trace_share_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'

			now: fn () i64 { return 1700000000000 }
		})!]
	})!
}

fn trace_share_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn trace_share_header(h Host, principal json2.Any) !string {
	key := thing_key(principal, true)!
	kind := if key.starts_with('person/') { 'person' } else { 'worker' }
	return 'Bearer ' + h.token(kind, key.all_after('/'))!
}

fn share_trace_replace(text string, ids map[string]string) string {
	mut result := text
	for key, id in ids { result = result.replace(key, id) }
	return result
}

struct ShareTraceRun {
	host  Host
	store TestThings
mut:
	held        map[int]ShareSubscription
	groups      []GroupWatch
	group_reads int
	links       map[string]string
	kept        []ItemSubscription
	probes      map[int]&ShareProbe
}

// Raw upstream cache probes are intentionally isolated from the signed
// server. Pi writes incomplete records, including a dangling person role.
@[heap]
struct ShareProbe {
mut:
	watch ShareWatch
	prior map[string]json2.Any
}

@[heap]
struct ShareLookups {
mut:
	keys []string
}

fn (mut r ShareTraceRun) projection(method string, args map[string]json2.Any) !string {
	id := field(args, 'id').int()
	source := field(args, 'source').as_map()
	at := if method == 'probeRow' {
		str_field(args, 'workspace')
	} else {
		str_field(source, 'workspace')
	}
	asker := field(source, 'asker').as_map()
	mut state := r.probes[id] or { &ShareProbe{ watch: ShareWatch{ q: ShareQuery{ at: at } } } }
	docs := field(args, 'docs').as_map()
	v := PeopleView{ config: PeopleConfig{}, docs: docs, before: chord.Snapshot{ docs: state.prior } }
	server := str_field(asker, 'kind') == 'server'
	own := if server { 'agent/probe' } else { 'person/' + str_field(asker, 'person') }
	p := v.project_party(own)!
	mut grants := p.grants.clone()
	// A raw World test server has unconditional presence. Its synthetic
	// reader is not a listed party and has no session label.
	if server { grants << roomroles.Grant{ at: 'pi', party: own, role: 'admin' } }
	viewer := PeopleRoles{ ...p, grants: grants }
	base := v.sharing_scope(Actor{}, viewer, v.walk(at)!, at, '', server)
	if method == 'probeRow' {
		mut reads := &ShareLookups{}
		q := ReadShare{ ...base, observe_person: fn [mut reads] (key string) { reads.keys << key } }
		key := str_field(args, 'key')
		row := v.share_row(q, key)!
		assert reads.keys == [key]
		return encode(json2.Any(row))
	}
	mut w := &state.watch
	for key, doc in docs {
		old := state.prior[key] or { json2.Any(json2.null) }
		if encode(doc) != encode(old) { w.route_share(v, key) }
	}
	for key, _ in state.prior {
		if key !in docs { w.route_share(v, key) }
	}
	mode := contracts.sharing_refresh(true, 2, w.reset, false, w.dirty.len > 0)
	if field(args, 'patch') == json2.Any(true) {
		assert mode == 3
	}
	if mode >= 3 { w.apply_share(v, base, mode)! }
	state.prior = docs.clone()
	w.dirty.clear()
	w.reset = false
	r.probes[id] = state
	return '[' + w.share_snapshot().rows.join(',') + ']'
}

fn inspect_share(sub ShareSubscription, ctx context.Context) !string {
	w := sub.d.observers.shares[sub.id] or { return error('missing subscription') }
	full, patch, reads := w.full, w.patch, w.reads
	current := sub.read(ctx)!
	mut rows := []json2.Any{}
	for row in current.rows { rows << thing_json(row)! }
	route := if w.full > full {
		'full'
	} else if w.patch > patch {
		'patch'
	} else {
		'cached'
	}
	assert w.full - full <= 1 && w.patch - patch <= 1
	return encode({
		'rows':  json2.Any(rows)
		'page':  current.page.map(json2.Any(it))
		'value': thing_json(current.value)!
		'route': route
		'reads': if route == 'full' { -1 } else { w.reads - reads }
	})
}

fn (mut r ShareTraceRun) step(method string, raw string, ctx context.Context) !string {
	h := r.host
	t := r.store
	args := thing_args(raw)!
	at := str_field(args, 'workspace')
	id := field(args, 'id').int()
	match method {
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		'probeList', 'probeRow' { return r.projection(method, args)! }
		'keepItems' {
			sub := t.watch_items(trace_share_header(h, field(args, 'asker'))!, at, ItemFilter{}, ctx)!
			sub.read(ctx)!
			r.kept << sub
			return 'null'
		}
		'dropItems' {
			sub := r.kept.pop()
			assert sub.d.observers.shares.len == 0
			sub.close()
			return 'null'
		}
		'watchShare' {
			header := trace_share_header(h, field(args, 'caller'))!
			thing := str_field(args, 'thing')
			party := str_field(args, 'party')
			sub := if field(args, 'leaving').bool() {
				t.watch_private(header, at, ctx)!
			} else if party != '' {
				t.watch_inherited(header, at, thing, party, ctx)!
			} else {
				t.watch_share(header, at, thing, ctx)!
			}
			r.held[id] = sub
			return inspect_share(sub, ctx)!
		}
		'readShare', 'release', 'absent' {
			sub := r.held[id] or { return error('missing watch') }
			if method == 'release' {
				sub.close()
				r.held.delete(id)
				return 'null'
			}
			if method == 'absent' {
				mut w := sub.d.observers.shares[sub.id] or { return error('missing cache') }
				v := sub.d.observer_view(ctx)!
				p := v.group_projection(w.actor)!
				scope := v.sharing_scope(w.actor, p, v.walk(w.q.at)!, w.q.at, '', true)
				count := w.cache.len
				for key in field(args, 'keys').as_array() {
					w.update_share(v, scope, key.str())!
					assert key.str() !in w.cache
				}
				assert w.cache.len == count && w.dirty.len == 0
				return 'null'
			}
			return inspect_share(sub, ctx)!
		}
		'locatePerson' {
			w := h.hold_workspace(trace_share_header(h, field(args, 'asker'))!, at, ctx)!
			return w.locate_person(str_field(args, 'person'), ctx)!
		}
		'shareDetails' {
			header := trace_share_header(h, field(args, 'asker'))!
			query := ShareDetails{str_field(args, 'list'), at, str_field(args, 'invite'), str_field(args, 'person'), str_field(args, 'agentsOn')}
			res := t.share_details(header, query, ctx)!
			return '[' + res.join(',') + ']'
		}
		'createInvite' {
			result := thing_args(t.call(method, raw, ctx)!)!
			invite := str_field(result, 'invite')
			r.links[invite] = str_field(result, 'link')
			return json2.encode(invite)
		}
		'redeemInvite' {
			mut a := args.clone()
			a['link'] = r.links[str_field(args, 'link')] or { return error('missing invite') }
			return t.call(method, encode(json2.Any(a)), ctx)!
		}
		'afterRevoke' {
			if str_field(args, 'table') == 'persons' {
				mut persons := []string{}
				for row in t.read('persons', '{}', ctx)! {
					persons << str_field(thing_args(row)!, 'person')
				}
				persons.sort()
				return json2.encode(persons)
			}
			assert str_field(args, 'table') == 'group-members'
			snapshot := trace_share_snapshot(h)!
			assert snapshot.docs.keys().all(!it.starts_with('member/'))
			return '[]'
		}
		'groupView' {
			group := t.watch_group(trace_share_header(h, field(args, 'caller'))!, str_field(args, 'group'), ctx)!
			r.groups << group
			state := group.poll(ctx)!
			r.group_reads = state.workspace_reads
			return json2.encode(state.access)
		}
		'dropGroup' {
			group := r.groups.pop()
			state := group.poll(ctx)!
			assert state.workspace_reads == r.group_reads && state.changes.len == 0
			group.close()
			return 'null'
		}
		else { return t.call(method, raw, ctx)! }
	}
}

fn replay_share(c ShareTraceCase) ! {
	ctx := context.background()
	h := trace_share_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	mut run := ShareTraceRun{ host: h, store: t }
	mut ids := {
		c.minted[0]: t.owner(ctx)!.person
	}
	for i, s in c.steps {
		label := 'line ' + c.line.str() + ' step ' + i.str() + ' ' + s.method
		prior := trace_share_snapshot(h)!.revision
		actual := run.step(s.method, share_trace_replace(s.args, ids), ctx) or {
			if !s.refused { return error(label + ' ' + err.msg()) }
			assert s.method in ['watchShare', 'shareDetails'] && err.msg() == unavailable && s.answer == '"denied"'
			assert trace_share_snapshot(h)!.revision == prior
			continue
		}
		assert !s.refused, label
		if s.minted > ids.len {
			id := if s.method == 'redeemInvite' {
				str_field(thing_args(actual)!, 'person')
			} else {
				thing_json(actual)!.str()
			}
			assert directory_id(id) && id !in ids.values(), label
			ids[c.minted[ids.len]] = id
		}
		assert ids.len == s.minted
		expected := share_trace_replace(s.answer, ids)
		a := render(thing_json(actual)!, .canonical)
		b := render(thing_json(expected)!, .canonical)
		if a != b {
			mut pos := 0
			for pos < a.len && pos < b.len && a[pos] == b[pos] { pos++ }
			start := if pos > 42 { pos - 42 } else { 0 }
			return error(label + ' got ' + a[start..int_min(pos + 90, a.len)] + ' expected ' + b[start..int_min(pos + 90, b.len)])
		}
		if s.method in ['watchShare', 'readShare', 'release', 'absent', 'locatePerson', 'groupView',
			'dropGroup', 'shareDetails', 'afterRevoke'] {
			assert trace_share_snapshot(h)!.revision == prior
		}
	}
	assert ids.len == c.minted.len && run.held.len == 0 && run.groups.len == 0 && run.kept.len == 0
	println('PASS list-objects ' + c.line.str() + ' in ' + c.steps.len.str() + ' steps')
}

fn test_pinned_sharing() ! {
	corpus := trace_share_corpus()!
	assert corpus.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert corpus.cases.len == 46
	mut failures := []string{}
	for c in corpus.cases {
		replay_share(c) or { failures << err.msg() }
	}
	for message in failures { eprintln(message) }
	assert failures.len == 0
}

struct ShareClock {
mut:
	now  i64 = 100
	step i64
}

fn test_share_revocation_during_read() ! {
	ctx := context.background()
	mut clock := &ShareClock{}
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'Owner'
			workspaces: ['team']
			now:        fn [mut clock] () i64 {
				now := clock.now
				clock.now += clock.step
				return now
			}
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	person := t.person('Rae', ['team'], 'viewer', ctx)!.person
	header := 'Bearer ' + h.token('person', person)!
	who := encode(directory_party(person))
	t.call('elevate', '{"workspace":"team","party":' + who + ',"until":200,"by":{"kind":"manual"}}', ctx)!
	inherited := t.watch_inherited(header, 'team', '', 'person/' + person, ctx)!
	private_list := t.watch_private(header, 'team', ctx)!
	people := t.watch_share(header, 'team', '', ctx)!
	assert private_list.read(ctx)!.rows.len == 0
	assert inherited.read(ctx)!.value.contains('admin')
	assert people.read(ctx)!.rows.len == 2
	clock.now = 199
	clock.step = 1
	if _ := private_list.read(ctx) {
		assert false
	}
	clock.step = 0
	if _ := inherited.read(ctx) {
		assert false
	}
	if _ := t.share_details(header, ShareDetails{ list: 'links', workspace: 'team' }, ctx) {
		assert false
	}
	assert people.read(ctx)!.rows.any(it.contains('viewer'))
	t.call('unsetRole', '{"workspace":"team","party":' + who + '}', ctx)!
	if _ := people.read(ctx) {
		assert false
	}
	people.close()
	people.close()
	inherited.close()
	private_list.close()
	assert people.d.observers.shares.len == 0
	if _ := people.read(ctx) {
		assert false
	}
	println('PASS held previews and share list reject mid-read expiry, revoked rights and closed handles')
}

fn test_share_agent_invitation_and_details() ! {
	ctx := context.background()
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'Owner'
			workspaces: ['team', 'desk']
			now:        fn () i64 { return 100 }
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	reader := t.person('Ann', ['team'], 'admin', ctx)!.person
	header := 'Bearer ' + h.token('person', reader)!
	agent := '{"kind":"agent","session":"desk"}'
	t.call('setRole', '{"workspace":"team","party":' + agent + ',"role":"admin","source":{"kind":"plugin","plugin":"test.author"},"by":{"kind":"manual"}}', ctx)!
	link := thing_args(t.call('createInvite', '{"workspace":"team","role":"viewer","by":' + agent + '}', ctx)!)!
	key := str_field(link, 'invite')
	secret := str_field(link, 'link')
	query := ShareDetails{ list: 'links', workspace: 'team' }
	rows := t.share_details(header, query, ctx)!
	assert rows.len == 1 && rows[0].contains(key)
	assert !rows[0].contains(secret) && !rows[0].contains('hash') && !rows[0].contains('copyable')
	assert field(field(thing_args(rows[0])!, 'by').as_map(), 'unnamed') == json2.Any(true)
	if _ := t.share_details(header, ShareDetails{ list: 'personRoles', person: reader }, ctx) {
		assert false
	}
	t.call('unsetRole', '{"workspace":"team","party":' + agent + '}', ctx)!
	prior := trace_share_snapshot(h)!.revision
	result := thing_args(t.call('redeemInvite', encode({
		'link': json2.Any(secret)
		'name': 'Mia'
	}), ctx)!)!
	assert str_field(result, 'kind') == 'refused' && str_field(result, 'reason') == 'inviter'
	assert trace_share_snapshot(h)!.revision == prior
	assert t.share_details(header, ShareDetails{ list: 'linkPeople', workspace: 'team', invite: key }, ctx)!.len == 0
	println('PASS agent invitation checks maker authority again and discloses no credential')
}

fn test_share_samples() ! {
	ctx := context.background()
	h := trace_share_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	header := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	mut ids := []string{}
	for size in [16, 32] {
		for ids.len < size - 1 {
			ids << t.person('Reviewer ' + ids.len.str(), ['pi'], 'viewer', ctx)!.person
		}
		sub := t.watch_share(header, 'pi', '', ctx)!
		assert sub.read(ctx)!.rows.len == size
		mut full := []i64{}
		mut cached := []i64{}
		mut patch := []i64{}
		for i in 0 .. 35 {
			mut sw := time.new_stopwatch()
			one := t.watch_share(header, 'pi', '', ctx)!
			fresh := one.read(ctx)!
			one.close()
			a := sw.elapsed().microseconds()
			sw.restart()
			same := sub.read(ctx)!
			b := sw.elapsed().microseconds()
			assert same == fresh
			name := 'Changed ' + i.str()
			t.call('renamePerson', encode({
				'person': json2.Any(ids[0])
				'name':   name
			}), ctx)!
			sw.restart()
			current := sub.read(ctx)!
			c := sw.elapsed().microseconds()
			assert current.rows.len == size && current.rows.any(it.contains(name))
			if i >= 5 {
				full << a
				cached << b
				patch << c
			}
		}
		stats := sub.d.observers.shares[sub.id] or { return error('missing reader') }
		assert stats.full == 1 && stats.patch == 35 && stats.reads == size + 35
		sub.close()
		println('Share ' + size.str() + ' | open us ' + full.str() + ' | cached us ' + cached.str() + ' | patch us ' + patch.str())
	}
}

fn test_share_agent_preview_requires_matching_interface_and_ticks() ! {
	ctx := context.background()
	plugin := people_plugin(PeopleConfig{
		user:       'Owner'
		workspaces: ['desk']
		now:        fn () i64 { return 100 }
	})!
	h := test_server(Options{ plugins: [plugin] })!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	header := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	board := thing_json(t.call('make', '{"kind":"test.board","workspace":"desk","name":"Plan","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	agent := '{"kind":"agent","session":"desk"}'
	t.call('setRole', '{"workspace":"desk","party":' + agent + ',"role":"editor","source":{"kind":"plugin","plugin":"test.author"},"by":{"kind":"manual"}}', ctx)!
	face := 'test.canvas'
	query := ShareDetails{ list: 'agents', workspace: 'desk', agents_on: face }
	kinds := [MakeKind{ name: 'test.board', implements_name: face, fingerprint: 'v1' }]
	t.bind_make_kinds(kinds, [MakeInterface{
		name:     face
		versions: {
			1: 'other'
		}
	}], ctx)!
	assert t.share_details(header, query, ctx)!.len == 0
	t.bind_make_kinds(kinds, [MakeInterface{
		name:     face
		versions: {
			1: 'v1'
		}
	}], ctx)!
	items := t.share_details(header, query, ctx)!
	assert items.len == 1 && str_field(thing_args(items[0])!, 'thing') == board
	t.call('setRole', '{"workspace":"desk","thing":"' + board + '","party":' + agent + ',"role":"none","source":{"kind":"plugin","plugin":"test.author"},"by":{"kind":"manual"}}', ctx)!
	assert t.share_details(header, query, ctx)!.len == 0
	println('PASS agent item preview requires matching registered interface and a live tick for both audiences')
}
