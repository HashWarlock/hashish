module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct AuthorityCorpus {
	revision string
	cases    []AuthorityCase
}

struct AuthorityCase {
	line   int
	title  string
	minted []string
	steps  []AuthorityStep
}

struct AuthorityStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

struct AuthorityReplay {
	host  Host
	store TestThings
mut:
	held    map[int]HeldWorkspace
	headers map[int]string
	ids     map[string]string
}

fn authority_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			now:        fn () i64 { return 1700000000000 }
			invite_key: fn () ![]u8 { return []u8{len: 32, init: u8(18)} }
		})!]
	})!
}

fn authority_rev(host Host) !int {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!.revision
}

fn (r &AuthorityReplay) bind(raw string) string {
	mut s := raw
	for ref, id in r.ids { s = s.replace(ref, id) }
	return s
}

fn (r &AuthorityReplay) header(args map[string]json2.Any) !string {
	role := if 'worker' in args { 'worker' } else { 'person' }
	return 'Bearer ' + r.host.token(role, str_field(args, role))!
}

fn (r &AuthorityReplay) rows(method string, raw string, ctx context.Context) !string {
	t := r.store
	args := thing_args(raw)!
	mut data := []json2.Any{}
	match method {
		'rolesAt', 'rolesFor' {
			mut query := raw
			if method == 'rolesFor' {
				key := str_field(args, 'partyKey')
				kind := key.all_before('/')
				query = encode({
					'party': json2.Any({
						'kind': json2.Any(kind)
						kind:   key.all_after('/')
					})
				})
			}
			for text in t.read(if method == 'rolesAt' { 'rolesAt' } else { 'rolesOf' }, query, ctx)! {
				mut row := thing_args(text)!
				row.delete('extras')
				data << json2.Any(row)
			}
		}
		'thingIds' {
			for text in t.read('thing', raw, ctx)! {
				data << json2.Any({
					'thing': field(thing_args(text)!, 'thing')
				})
			}
		}
		'workspace' {
			for text in t.read('workspace', raw, ctx)! {
				mut row := thing_args(text)!
				for k in ['workspace', 'madeAt', 'madeBy'] { row.delete(k) }
				if 'showsThings' !in row { row['showsThings'] = true }
				data << json2.Any(row)
			}
		}
		'group' { return '[' + t.read('group', raw, ctx)!.join(',') + ']' }
		'items', 'places' {
			mut keys := r.ids.values()
			keys.sort()
			for id in keys {
				query := encode({
					'thing': json2.Any(id)
				})
				for text in t.read(if method == 'items' { 'thing' } else { 'placeOf' }, query, ctx)! {
					mut row := thing_args(text)!
					for k in ['kind', 'madeBy', 'madeAt', 'kept'] { row.delete(k) }
					if method == 'places' { row.delete('name') }
					data << json2.Any(row)
				}
			}
		}
		'switches' {
			for workspace in field(args, 'workspaces').as_array() {
				for text in t.read('switchesIn', encode({
					'workspace': workspace
				}), ctx)! {
					row := thing_args(text)!
					data << json2.Any({
						'workspace': workspace
						'thing':     field(field(row, 'item').as_map(), 'thing')
						'shown':     int(field(row, 'shown') == json2.Any(true))
					})
				}
			}
		}
		else { return error('unhandled read') }
	}
	return encode(json2.Any(data))
}

fn (mut r AuthorityReplay) run_step(method string, raw string, ctx context.Context) !string {
	t := r.store
	args := thing_args(raw)!
	at := str_field(args, 'workspace')
	id := field(args, 'id').int()
	match method {
		'hold' {
			h := r.header(args)!
			r.held[id] = r.host.hold_workspace(h, at, ctx)!
			r.headers[id] = h
			return 'true'
		}
		'rights', 'info', 'edit' {
			h := r.held[id] or { return error('no hold') }
			if method == 'rights' { return json2.encode(h.rights(ctx)!) }
			if method == 'info' { return t.workspace_info(r.headers[id], h.at, ctx)! }
			name := str_field(args, 'name')
			input := field(args, 'args').as_map()
			if name == 'invite' {
				result := h.invite(InviteOffer{
					target:    str_field(field(input, 'target').as_map(), 'thing')
					unlimited: str_field(input, 'uses') == 'unlimited'
					role:      str_field(input, 'role')
				}, ctx)!
				return encode({
					'invite':   json2.Any(result.invite)
					'fragment': result.url.starts_with(invite_path) && result.url.len > invite_path.len
				})
			}
			if name == 'revokeInvite' {
				t.revoke_invite(r.headers[id], h.at, str_field(input, 'invite'), field(input, 'removePeople') == json2.Any(true), ctx)!
				return 'null'
			}
			return h.edit(name, encode(json2.Any(input)), ctx)!
		}
		'list', 'needs' {
			h := r.host.hold_workspace(r.header(args)!, at, ctx)!
			kind := str_field(args, 'kind')
			if method == 'list' { return json2.encode(h.managed_items(kind, ctx)!) }
			needed := h.place_needs(kind, ctx)!
			return if needed == '' { 'null' } else { json2.encode(needed) }
		}
		'answer' {
			key := field(args, 'callerKey').as_map()
			h := r.host.hold_workspace(r.header(key)!, at, ctx)!
			mut tags := []string{}
			if at == str_field(args, 'thing') {
				rights := h.rights(ctx)!
				if rights.present { tags << 'present' }
				if rights.rename { tags << 'rename' }
				if rights.share { tags << 'share' }
				if rights.request { tags << 'request' }
				if rights.move { tags << 'move' }
				if rights.hide { tags << 'hide' }
			} else {
				items := h.managed_items('test.renamer', ctx)!
				if items.any(it.thing == str_field(args, 'thing') && it.let_in) { tags << 'rename' }
			}
			tags.sort()
			return json2.encode(tags)
		}
		'children' { return json2.encode(t.workspace_children(r.header(args)!, at, ctx)!) }
		'navigate' { return t.workspace_info(r.header(args)!, at, ctx)! }
		'navigateState' {
			t.workspace_info(r.header(args)!, at, ctx)!
			return 'true'
		}
		'navigationTicks' {
			header := r.header(args)!
			info := thing_args(t.workspace_info(header, at, ctx)!)!
			if field(info, 'present') != json2.Any(false) {
				return error('expected inert navigation')
			}
			if _ := r.host.hold_workspace(header, at, ctx) { return error('unexpected writer') }
			return '[]'
		}
		'extra' {
			t.extra_workspace_kind(field(args, 'live') == json2.Any(true), ctx)!
			return 'null'
		}
		'catalog' {
			t.board_kinds(field(args, 'live') == json2.Any(true), ctx)!
			return 'null'
		}
		'items', 'places', 'thingIds', 'switches', 'group', 'workspace', 'rolesAt', 'rolesFor' {
			return r.rows(method, raw, ctx)!
		}
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		else { return t.call(method, raw, ctx)! }
	}
}

fn replay_authority(c AuthorityCase) ! {
	ctx := context.background()
	host := authority_host()!
	defer { host.close() or {} }
	store := host.things_store(ctx)!
	mut r := AuthorityReplay{
		host:  host
		store: store
		ids:   {
			c.minted[0]: store.owner(ctx)!.person
		}
	}
	for i, step in c.steps {
		label := 'workspace ' + c.line.str() + ' #' + i.str() + ' ' + step.method
		raw := r.bind(step.args)
		version := authority_rev(host)!
		answer := r.run_step(step.method, raw, ctx) or {
			assert step.refused, label + ' ' + err.msg() + ' ' + raw
			if step.method == 'edit' && str_field(thing_args(raw)!, 'name') != 'invite' {
				assert err.msg() == thing_json(step.answer)!.str(), label + ' ' + err.msg() + ' expected ' + step.answer
			} else {
				assert err.msg() == unavailable, label + ' ' + err.msg()
			}
			assert step.minted == r.ids.len && authority_rev(host)! == version, label
			continue
		}
		assert !step.refused, label + ' accepted ' + raw
		if step.minted > r.ids.len {
			assert step.minted == r.ids.len + 1, label
			id := if step.method == 'edit' && str_field(thing_args(raw)!, 'name') == 'invite' {
				str_field(thing_args(answer)!, 'invite')
			} else {
				thing_json(answer)!.str()
			}
			assert directory_id(id) && id !in r.ids.values(), label
			r.ids[c.minted[r.ids.len]] = id
		}
		expected := r.bind(step.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + answer + ' expected ' + expected
		if step.method in ['hold', 'rights', 'info', 'list', 'answer', 'needs', 'catalog', 'items',
			'navigate', 'navigateState', 'navigationTicks', 'children', 'extra', 'places', 'thingIds',
			'switches', 'group', 'workspace', 'rolesAt', 'rolesFor', 'machineOwner'] {
			assert authority_rev(host)! == version, label
		}
	}
	assert r.ids.len == c.minted.len
}

fn test_original_workspace_authority_cases() ! {
	data := json2.decode[AuthorityCorpus]($embed_file('testdata/workspace_authority.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 38
	mut steps := 0
	mut refused := 0
	for c in data.cases {
		replay_authority(c)!
		steps += c.steps.len
		refused += c.steps.filter(it.refused).len
	}
	assert steps == 606 && refused == 34
	println('Workspace permissions | 38 original callbacks, ' + steps.str() + ' steps, ' + refused.str() + ' refusals')
}

fn authority_space(t TestThings, parent string, name string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + parent + '","name":"' + name + '","input":{},"by":{"kind":"manual"}}', context.background())!)!.str()
}

fn authority_board(t TestThings, at string, kind string) !string {
	return thing_json(t.call('make', '{"kind":"test.' + kind + '","workspace":"' + at + '","name":"Plan","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', context.background())!)!.str()
}

fn test_workspace_catalog_restart_and_inherited_defaults() ! {
	ctx := context.background()
	host := authority_host()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	team := authority_space(t, 'pi', 'Team')!
	inner := authority_space(t, team, 'Inner')!
	root := authority_board(t, 'pi', 'defaults')!
	near := authority_board(t, team, 'defaults')!
	guard := authority_board(t, 'pi', 'guard')!
	editor := t.person('Ada', [inner], 'editor', ctx)!.person
	signed := 'Bearer ' + host.token('person', editor)!
	w := host.hold_workspace(signed, inner, ctx)!
	assert w.managed_items('test.defaults', ctx)!.len == 2
	w.edit('hideThing', '{"thing":"' + near + '","shown":false}', ctx)!
	quiet := w.managed_items('test.defaults', ctx)!
	assert quiet.len == 2 && quiet.all(it.hidden && !it.let_in)
	w.edit('hideThing', '{"thing":"' + root + '","shown":true}', ctx)!
	picked := w.managed_items('test.defaults', ctx)!
	assert picked.len == 2 && picked.any(it.thing == root && !it.hidden && it.let_in)
	assert picked.any(it.thing == near && it.hidden)
	t.board_kinds(false, ctx)!
	before := authority_rev(host)!
	if _ := authority_board(t, team, 'defaults') {
		assert false
	} else {
		// The server fixture masks internal validation errors.
		assert err.msg() == unavailable
	}
	if _ := authority_board(t, inner, 'guard') {
		assert false
	}
	if _ := w.edit('hideThing', '{"thing":"' + guard + '","shown":false}', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/needsAdmin'
	}
	assert authority_rev(host)! == before
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	fresh := next.things_store(ctx)!
	fresh.board_kinds(false, ctx)!
	again := next.hold_workspace('Bearer ' + next.token('person', editor)!, inner, ctx)!
	assert again.managed_items('test.defaults', ctx)! == picked
	assert again.place_needs('test.guard', ctx)! == 'admin'
	if _ := again.edit('hideThing', '{"thing":"' + guard + '","shown":false}', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/needsAdmin'
	}
	assert authority_rev(next)! == before
	fresh.board_kinds(true, ctx)!
	assert authority_board(fresh, inner, 'guard')! != guard
	println('Workspace recovery | inherited defaults, explicit show, duplicate refusal and guard after reload passed')
}

struct WorkspaceClock {
mut:
	now  i64 = 100
	step i64
}

fn test_actor_binding_and_writer_recheck() ! {
	mut clock := &WorkspaceClock{}
	ctx := context.background()
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'Ann'
			now:  fn [mut clock] () i64 {
				at := clock.now
				clock.now += clock.step
				return at
			}
		})!]
	})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	team := authority_space(t, 'pi', 'Team')!
	person := t.person('Alex', [team], 'viewer', ctx)!.person
	owner := host.hold_workspace('Bearer ' + host.token('person', t.owner(ctx)!.person)!, team, ctx)!
	w := host.hold_workspace('Bearer ' + host.token('person', person)!, team, ctx)!
	who := encode(directory_party(person))
	t.call('elevate', '{"workspace":"' + team + '","party":' + who + ',"until":200,"by":{"kind":"manual"}}', ctx)!
	assert w.rights(ctx)!.share
	before := authority_rev(host)!
	for extra in ['"source":{"kind":"manual"}', '"workspace":"pi"', '"by":' + who, '"actor":"owner"'] {
		if _ := w.edit('setRole', '{"party":' + who + ',"role":"admin",' + extra + '}', ctx) {
			assert false
		}
	}
	clock.now = 199
	clock.step = 1
	if _ := w.edit('setRole', '{"party":' + who + ',"role":"admin"}', ctx) {
		assert false
	}
	clock.step = 0
	assert clock.now == 201 && authority_rev(host)! == before
	assert w.rights(ctx)!.role == 'viewer'
	owner.set_role(person, 'editor', '', ctx)!
	host.reload_people(ctx)!
	assert w.rights(ctx)!.rename
	w.edit('setName', '{"name":"Accounts"}', ctx)!
	owner.set_role(person, 'none', '', ctx)!
	after := authority_rev(host)!
	if _ := w.rights(ctx) {
		assert false
	}
	if _ := w.edit('setName', '{"name":"Hidden"}', ctx) {
		assert false
	}
	if _ := w.managed_items('', ctx) {
		assert false
	}
	assert authority_rev(host)! == after
	println('Workspace writer | forged fields, expiry at commit, rebinding and withdrawal passed')
}

fn test_workspace_samples() ! {
	ctx := context.background()
	host := authority_host()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	team := authority_space(t, 'pi', 'Team')!
	w := host.hold_workspace('Bearer ' + host.token('person', t.owner(ctx)!.person)!, team, ctx)!
	for n in [16, 32] {
		for _ in 0 .. 16 { authority_board(t, team, 'board')! }
		mut checks := []i64{}
		mut lists := []i64{}
		for i in 0 .. 35 {
			mut watch := time.new_stopwatch()
			rights := w.rights(ctx)!
			duration := watch.elapsed().microseconds()
			assert rights.share
			watch.restart()
			rows := w.managed_items('', ctx)!
			elapsed := watch.elapsed().microseconds()
			assert rows.len == n && rows.all(it.let_in && it.places && !it.hidden)
			if i >= 5 {
				checks << duration
				lists << elapsed
			}
		}
		println(n.str() + ' boards | rights us ' + checks.str())
		println(n.str() + ' boards | managed us ' + lists.str())
	}
}

fn test_item_path_and_workspace_catalog_changes() ! {
	ctx := context.background()
	host := authority_host()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	team := authority_space(t, 'pi', 'Team')!
	inner := authority_space(t, team, 'Inner')!
	other := authority_space(t, team, 'Other')!
	item := authority_board(t, inner, 'board')!
	signed := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	owner := host.hold_workspace(signed, inner, ctx)!
	user := t.person('Rae', [], '', ctx)!.person
	header := 'Bearer ' + host.token('person', user)!
	if _ := t.workspace_children(header, team, ctx) {
		assert false
	}
	owner.set_role(user, 'viewer', item, ctx)!
	assert t.role_on(header, inner, item, ctx)!.role == 'viewer'
	assert !t.scope_access(header, inner, ctx)!.present
	children := t.workspace_children(header, team, ctx)!
	assert children.len == 1 && children[0].workspace == inner
	assert encode(children[0].presence) == '{"kind":"inert"}'
	if _ := host.hold_workspace(header, inner, ctx) {
		assert false
	}
	if _ := t.workspace_info(header, other, ctx) {
		assert false
	}
	owner.set_role(user, 'none', item, ctx)!
	if _ := t.workspace_children(header, team, ctx) {
		assert false
	}
	if _ := t.workspace_info(header, inner, ctx) {
		assert false
	}
	extra := thing_json(t.call('makeWorkspace', '{"workspace":"pi","kind":"test.extra","name":"Extra","input":{},"by":{"kind":"manual"}}', ctx)!)!.str()
	t.extra_workspace_kind(false, ctx)!
	before := authority_rev(host)!
	assert t.workspace_children(signed, '', ctx)!.any(it.workspace == extra && it.leaf)
	if _ := authority_space(t, extra, 'Denied') {
		assert false
	}
	if _ := t.call('moveWorkspace', '{"parent":"' + team + '","workspace":"' + other + '","to":"' + extra + '"}', ctx) {
		assert false
	}
	assert authority_rev(host)! == before
	t.extra_workspace_kind(true, ctx)!
	assert t.workspace_children(signed, 'pi', ctx)!.any(it.workspace == extra && !it.leaf)
	assert authority_space(t, extra, 'Allowed')! != ''
	println('Workspace navigation | item-only path, sibling privacy, withdrawal and unloaded catalog gates passed')
}
