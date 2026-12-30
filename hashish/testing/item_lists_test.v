module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct ItemTraceCorpus {
	revision string
	cases    []ItemTraceCase
	labels   []ItemSourceLabel
}

struct ItemSourceLabel {
	from   string
	marker string
	text   string
}

struct ItemTraceCase {
	file   string
	line   int
	title  string
	minted []string
	steps  []ItemTraceStep
}

struct ItemTraceStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn trace_item_corpus() !ItemTraceCorpus {
	return json2.decode[ItemTraceCorpus]($embed_file('testdata/item_lists.json').to_string(),
		strict: true
	)!
}

fn trace_item_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'

			now: fn () i64 { return 1700000000000 }
		})!]
	})!
}

fn trace_item_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn trace_item_header(h Host, principal json2.Any) !string {
	key := thing_key(principal, true)!
	kind := if key.starts_with('person/') { 'person' } else { 'worker' }
	return 'Bearer ' + h.token(kind, key.all_after('/'))!
}

fn trace_item_bind_parts(t TestThings, space string, part WorkspacePart, ctx context.Context) ! {
	t.bind_make_kinds([MakeKind{
		name:               part.kind
		single:             part.kind == 'test.preset'
		applies_only_below: part.kind == 'test.preset'
		making:             fn (_ MakePreparation, _ context.Context) ! {}
		deleted:            fn (_ string, _ context.Context) ! {}
	}], [], ctx)!
	t.bind_pending_workspaces([PendingWorkspace{
		name:  space
		leaf:  space == 'test.room'
		hook:  PendingHook{ run: fn (_ PendingCall, _ context.Context) ! {} }
		setup: WorkspaceSetup{
			prepare: fn [part] (_ MakePreparation, _ context.Context) ![]WorkspacePart {
				return [part]
			}
			deleted: fn (_ string, _ context.Context) ! {}
		}
	}], ctx)!
}

fn item_trace_replace(text string, ids map[string]string) string {
	mut result := text
	for key, id in ids { result = result.replace(key, id) }
	return result
}

struct ItemTraceRun {
	host  Host
	store TestThings
mut:
	held map[int]ItemSubscription
}

fn inspect_item_listing(sub ItemSubscription, location bool, route bool, ctx context.Context) !string {
	entry := sub.d.observers.items[sub.id] or { return error('missing subscription') }
	full, patch, reads := entry.full, entry.patch, entry.reads
	current := sub.read(ctx)!
	mut row := thing_args(json2.encode(current))!
	if !location {
		row.delete('placement')
		row.delete('path')
	}
	if route {
		if entry.full != full {
			assert entry.full == full + 1
			row['route'] = 'full'
		} else if entry.patch != patch {
			assert entry.patch == patch + 1 && entry.reads == reads + 1
			row['route'] = 'patch'
		} else {
			assert entry.reads == reads
			row['route'] = 'cached'
		}
	}
	return encode(json2.Any(row))
}

fn (mut r ItemTraceRun) step(method string, raw string, ctx context.Context) !string {
	h := r.host
	t := r.store
	mut args := thing_args(raw)!
	at := str_field(args, 'workspace')
	id := field(args, 'id').int()
	kind := str_field(args, 'kind')
	match method {
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		'watchItems' {
			header := trace_item_header(h, field(args, 'caller'))!
			sub := t.watch_items(header, at, ItemFilter{kind, str_field(args, 'from'), field(args, 'management').bool()}, ctx)!
			r.held[id] = sub
			return inspect_item_listing(sub, false, true, ctx)!
		}
		'locate', 'watchLocation' {
			header := trace_item_header(h, field(args, 'asker'))!
			sub := t.watch_location(header, at, str_field(args, 'thing'), str_field(args, 'under'), ctx)!
			if method == 'locate' {
				defer { sub.close() }
				return inspect_item_listing(sub, true, false, ctx)!
			}
			r.held[id] = sub
			return inspect_item_listing(sub, true, false, ctx)!
		}
		'readItems', 'readLocation', 'release' {
			sub := r.held[id] or { return error('missing handle') }
			if method == 'release' {
				sub.close()
				r.held.delete(id)
				return 'null'
			}
			return inspect_item_listing(sub, method == 'readLocation', true, ctx)!
		}
		'move', 'remove', 'setRole' {
			if 'caller' !in args { return t.call(method, raw, ctx)! }
			w := h.hold_workspace(trace_item_header(h, field(args, 'caller'))!, at, ctx)!
			for key in ['caller', 'workspace', 'source', 'by'] { args.delete(key) }
			return w.edit(if method == 'setRole' { method } else { method + 'Thing' }, encode(json2.Any(args)), ctx)!
		}
		'makeWorkspace' {
			if 'parts' in args {
				parts := field(args, 'parts').as_array()
				assert parts.len == 1
				part := parts[0].as_map()
				trace_item_bind_parts(t, kind, WorkspacePart{ kind: str_field(part, 'kind'), name: str_field(part, 'name'), fixed: field(part, 'fixed').bool() }, ctx)!
				args.delete('parts')
			}
			return t.call(method, encode(json2.Any(args)), ctx)!
		}
		else { return t.call(method, raw, ctx)! }
	}
}

fn replay_items(c ItemTraceCase) ! {
	ctx := context.background()
	h := trace_item_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	mut run := ItemTraceRun{ host: h, store: t }
	mut ids := {
		c.minted[0]: t.owner(ctx)!.person
	}
	for i, s in c.steps {
		label := 'line ' + c.line.str() + ' step ' + i.str() + ' ' + s.method
		before := trace_item_snapshot(h)!.revision
		actual := run.step(s.method, item_trace_replace(s.args, ids), ctx) or {
			assert s.refused, label + ' ' + err.msg()
			if s.method == 'watchItems' {
				assert err.msg() == unavailable && s.answer == '"denied"'
			} else {
				assert json2.encode(err.msg()) == s.answer, label + err.msg()
			}
			assert trace_item_snapshot(h)!.revision == before
			continue
		}
		assert !s.refused, label
		if s.minted > ids.len {
			id := thing_json(actual)!.str()
			assert directory_id(id) && id !in ids.values(), label
			ids[c.minted[ids.len]] = id
			if s.minted > ids.len {
				assert s.method == 'makeWorkspace' && s.minted == ids.len + 1
				parts := t.read('placesIn', encode({
					'workspace': json2.Any(id)
				}), ctx)!
				assert parts.len == 1
				child := str_field(thing_args(parts[0])!, 'thing')
				assert directory_id(child) && child !in ids.values()
				ids[c.minted[ids.len]] = child
			}
		}
		assert ids.len == s.minted
		expected := item_trace_replace(s.answer, ids)
		assert render(thing_json(actual)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + actual + ' expected ' + expected
		if s.method in ['watchItems', 'watchLocation', 'locate', 'readLocation', 'readItems', 'release'] {
			assert trace_item_snapshot(h)!.revision == before
		}
	}
	assert ids.len == c.minted.len && run.held.len == 0
	println('PASS list-objects ' + c.line.str() + ' in ' + c.steps.len.str() + ' steps')
}

fn test_pinned_item_lists_and_labels() ! {
	corpus := trace_item_corpus()!
	assert corpus.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert corpus.cases.len == 22 && corpus.labels.len == 4
	for c in corpus.cases { replay_items(c)! }
	s := ItemListing{
		path: [ItemPath{'pi', 'pi.things.pi', 'Root', true},
			ItemPath{'team', 'pi.test-places.place', 'Team', true}]
	}
	for item in corpus.labels {
		assert s.from_label(item.from) == ItemOrigin{item.marker, item.text}
	}
	println('PASS 22 original workspace item callbacks, 4 FromLabel cases')
}

fn trace_list_team(t TestThings, parent string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + parent + '","name":"Team","input":{},"by":{"kind":"manual"}}', context.background())!)!.str()
}

fn trace_list_board(t TestThings, at string, kind string) !string {
	return thing_json(t.call('make', '{"kind":"test.' + kind + '","workspace":"' + at + '","name":"Plan","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', context.background())!)!.str()
}

struct ItemAccessClock {
mut:
	now  i64 = 100
	step i64
}

fn test_list_cache_and_expiration() ! {
	ctx := context.background()
	mut clock := &ItemAccessClock{}
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'Ann'
			now:  fn [mut clock] () i64 {
				now := clock.now
				clock.now += clock.step
				return now
			}
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	team := trace_list_team(t, 'pi')!
	sibling := trace_list_team(t, 'pi')!
	account := t.person('Alex', [team], 'viewer', ctx)!.person
	header := 'Bearer ' + h.token('person', account)!
	item := trace_list_board(t, team, 'board')!
	tool := trace_list_board(t, team, 'tools')!
	trace_list_board(t, team, 'sealed')!
	before := t.watch_items(header, team, ItemFilter{ management: true }, ctx)!
	here := h.hold_workspace(header, team, ctx)!
	assert before.read(ctx)!.rows.map(it.thing) == [item]
	who := encode(directory_party(account))
	t.call('elevate', '{"workspace":"' + team + '","party":' + who + ',"until":200,"by":{"kind":"manual"}}', ctx)!
	raised := before.read(ctx)!
	assert raised.rows.len == 2 && raised.rows[0].shares && !raised.rows[1].let_in && raised.rows[1].ticks.len == 0
	assert raised.from_label(sibling).text == 'inherited'
	assert here.managed_items('', ctx)!.filter(it.thing == tool && !it.let_in).len == 1
	clock.now = 199
	clock.step = 1
	if _ := before.read(ctx) {
		assert false
	}
	clock.step = 0
	expired := before.read(ctx)!
	assert expired.rows.len == 1 && !expired.rows[0].shares && expired.rows[0].ticks == [
		'look',
		'read',
	]
	if _ := t.watch_items(header, team, ItemFilter{ from: 'untrusted' }, ctx) {
		assert false
	}
	scope := t.watch_location(header, team, item, sibling, ctx)!
	assert scope.read(ctx)!.placement == 'denied' && scope.read(ctx)!.path.len == 0
	scope.close()
	t.call('unsetRole', '{"workspace":"' + team + '","party":' + who + '}', ctx)!
	if _ := before.read(ctx) {
		assert false
	}
	before.close()
	before.close()
	if _ := before.read(ctx) {
		assert false
	}
	println('PASS metadata only, inert labels, access expiry during read, invalid scope, withdrawal and detach')
}

fn test_signed_list_recovery_and_location() ! {
	ctx := context.background()
	h := trace_item_host()!
	t := h.things_store(ctx)!
	team := trace_list_team(t, 'pi')!
	child := trace_list_team(t, team)!
	item := trace_list_board(t, team, 'board')!
	person := t.person('Guest', [], '', ctx)!.person
	party := encode(directory_party(person))
	header := 'Bearer ' + h.token('person', person)!
	grant := '{"workspace":"' + team + '","thing":"' + item + '","party":' + party
	sub := t.watch_location(header, team, item, '', ctx)!
	assert sub.read(ctx)!.placement == 'denied'
	t.call('setRole', grant + ',"role":"viewer","source":{"kind":"plugin","plugin":"test"},"by":{"kind":"manual"}}', ctx)!
	snapshot := sub.read(ctx)!
	assert snapshot.placement == 'here' && snapshot.path.all(!it.present) && !snapshot.rows[0].shares
	under := t.watch_location(header, team, item, team, ctx)!
	assert under.read(ctx)!.placement == 'denied'
	under.close()
	if _ := t.watch_items(header, team, ItemFilter{}, ctx) {
		assert false
	}
	other := t.watch_location(header, child, item, '', ctx)!
	assert other.read(ctx)!.placement == 'denied'
	t.board_kinds(false, ctx)!
	assert !sub.read(ctx)!.rows[0].available
	t.board_kinds(true, ctx)!
	assert sub.read(ctx)!.rows[0].available
	h.crash()!
	if _ := sub.read(ctx) {
		assert false
	}
	next := h.restart()!
	defer { next.close() or {} }
	restore := next.things_store(ctx)!
	active := 'Bearer ' + next.token('person', person)!
	live := restore.watch_location(active, team, item, '', ctx)!
	assert live.read(ctx)! == snapshot
	restore.call('unsetRole', grant + '}', ctx)!
	denied := live.read(ctx)!
	assert denied.placement == 'denied' && denied.rows.len == 0 && denied.path.len == 0
	next.reload_people(ctx)!
	if _ := live.read(ctx) {
		assert false
	}
	println('PASS grant only at home, catalog change, crash, persisted grant, revocation and reload')
}

fn test_list_samples() ! {
	ctx := context.background()
	h := trace_item_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	team := trace_list_team(t, 'pi')!
	header := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	mut ids := []string{}
	for size in [16, 32] {
		for _ in 0 .. 16 { ids << trace_list_board(t, team, 'board')! }
		sub := t.watch_items(header, team, ItemFilter{}, ctx)!
		assert sub.read(ctx)!.rows.len == size
		mut full := []i64{}
		mut cached := []i64{}
		mut patch := []i64{}
		for i in 0 .. 35 {
			mut sw := time.new_stopwatch()
			one := t.watch_items(header, team, ItemFilter{}, ctx)!
			fresh := one.read(ctx)!
			one.close()
			a := sw.elapsed().microseconds()
			sw.restart()
			same := sub.read(ctx)!
			b := sw.elapsed().microseconds()
			assert same == fresh
			name := 'Update ' + i.str()
			t.call('rename', '{"thing":"' + ids[0] + '","name":"' + name + '"}', ctx)!
			sw.restart()
			current := sub.read(ctx)!
			c := sw.elapsed().microseconds()
			assert current.rows[0].name == name && current.rows.len == size
			if i >= 5 {
				full << a
				cached << b
				patch << c
			}
		}
		stats := sub.d.observers.items[sub.id] or { return error('missing reader') }
		assert stats.full == 1 && stats.patch == 35 && stats.reads == size + 35
		sub.close()
		println('List ' + size.str() + ' | open us ' + full.str() + ' | cached us ' + cached.str() + ' | patch us ' + patch.str())
	}
}

fn test_item_worker_ticks_are_distinct_from_management() ! {
	ctx := context.background()
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'Ann'
			workspaces: ['billing', 'desk']
			parents:    {
				'desk': 'billing'
			}
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	tool := trace_list_board(t, 'billing', 'tools')!
	trace_list_board(t, 'billing', 'sealed')!
	trace_list_board(t, 'billing', 'board')!
	t.call('setRole', '{"workspace":"billing","party":{"kind":"agent","session":"desk"},"role":"admin","source":{"kind":"plugin","plugin":"test.author"},"by":{"kind":"manual"}}', ctx)!
	agent := 'Bearer ' + h.token('worker', 'desk')!
	person := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	worker := t.watch_items(agent, 'billing', ItemFilter{}, ctx)!
	user := t.watch_items(person, 'billing', ItemFilter{}, ctx)!
	for_agents := worker.read(ctx)!
	entry := worker.d.observers.items[worker.id] or { return error('missing observer') }
	initial := entry.reads
	// The full pass checks the sealed item before omitting it.
	assert initial == 3 && entry.full == 1 && entry.patch == 0
	assert for_agents.rows.len == 2 && for_agents.rows[0].thing == tool && for_agents.rows[0].ticks == ['run']
	assert 'bash' in for_agents.rows[1].ticks && 'look' !in for_agents.rows[1].ticks
	for_people := user.read(ctx)!
	assert for_people.rows.len == 1 && 'bash' !in for_people.rows[0].ticks && 'look' in for_people.rows[0].ticks
	t.call('rename', '{"thing":"' + tool + '","name":"One"}', ctx)!
	t.call('rename', '{"thing":"' + tool + '","name":"Two"}', ctx)!
	assert worker.read(ctx)!.rows[0].name == 'Two'
	assert user.read(ctx)! == for_people
	assert entry.full == 1 && entry.patch == 1 && entry.reads == initial + 1
	user.close()
	worker.close()
	println('PASS worker and person ticks, owner omission, two unread renames coalesced')
}
