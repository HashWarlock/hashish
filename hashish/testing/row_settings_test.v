module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import os
import sync
import time

struct SettingCorpus {
	revision string
	start    i64
	cases    []SettingCase
}

struct SettingCase {
	title  string
	suite  string
	minted []string
	steps  []SettingStep
}

struct SettingStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

struct SettingReplay {
mut:
	facts    ?PendingFacts
	seed     ?BusySeed
	views    map[string]SummaryView
	activity map[string]ActivityWatch
	scopes   []ScopeWatch
	groups   []GroupWatch
	passes   i64
	homes    map[string]HeldHome
	staged   map[int]PendingMark
	marks    map[int]MarkDefinition
}

fn settings_host(start i64) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			publishers: {
				'test.chat': 'test.notes'
			}
			now:        fn [start] () i64 { return start }
		})!]
	})!
}

fn settings_revision(h Host) !int {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!.revision
}

fn bind_row_ids(data string, ids map[string]string) string {
	mut wire := data
	for ref, id in ids { wire = wire.replace(ref, id) }
	return wire
}

fn title_upgrade(old string, version int) !string {
	if version != 1 { return error(unavailable) }
	title := str_field(thing_args(old)!, 'title')
	return encode({
		'title': json2.Any(if title == 'bad' {
			''
		} else if title == '' {
			'untitled'
		} else {
			title
		})
	})
}

fn selective_upgrade(old string, version int) !string {
	row := thing_args(old)!
	if version != 1 || str_field(row, 'title') == 'boom' || field(row, 'turns').int() == 13 {
		return error(unavailable)
	}
	return old
}

fn replay_mark(args map[string]json2.Any) !MarkDefinition {
	mut minimum := ?i64(none)
	if 'min' in args { minimum = people_time(field(args, 'min'))! }
	return define_mark(MarkSpec{
		name:     str_field(args, 'name')
		scalar:   str_field(args, 'scalar')
		fallback: encode(field(args, 'fallback'))
		rises:    field(args, 'rises') == json2.Any(true)
		minimum:  minimum
	})!
}

fn (mut replay SettingReplay) step(host Host, t TestThings, method string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	actor := str_field(args, 'actor')
	at := str_field(args, 'workspace')
	id := field(args, 'id').int()
	header := match actor {
		'worker' { 'Bearer ' + host.token('worker', 's1')! }
		'server', '' { '' }
		else { 'Bearer ' + host.token('person', actor)! }
	}
	match method {
		'pi' { return encode(json2.Any(t.pi)) }
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		'holdHome' {
			home := host.hold_default_app(header, ctx)!
			replay.homes[actor] = home
			return home.read(ctx)!.can_set.str()
		}
		'readHome', 'setDefaultApp' {
			home := replay.homes[actor] or { return error('missing home') }
			if method == 'setDefaultApp' {
				home.set_app(str_field(args, 'app'), ctx)!
			} else {
				value := home.read(ctx)!.app
				return if value == '' { 'null' } else { encode(json2.Any(value)) }
			}
		}
		'offerDefaultApp' { t.offer_default_app(str_field(args, 'app'), ctx)! }
		'reload' { host.reload_people(ctx)! }
		'info' { return t.workspace_info(header, at, ctx)! }
		'archivedOf' {
			snapshot := t.fact_delivery()!
			result := t.archived_of(field(args, 'workspaces').as_array().map(it.str()), ctx)!
			assert t.fact_delivery()! == snapshot
			return json2.encode(result)
		}
		'cutWorkspace' { t.cut_workspace(at, ctx)! }
		'setOpensWith' {
			host.hold_workspace(header, at, ctx)!.set_opening(encode(field(args, 'opensWith')), ctx)!
		}
		'renameWorkspace' {
			return t.call(method, encode({
				'workspace': json2.Any(at)
				'name':      field(args, 'name')
			}), ctx)!
		}
		'invalidMark' { replay_mark(args)! }
		'marks' {
			mut definitions := []MarkDefinition{}
			for value in field(args, 'list').as_array() {
				key := field(value.as_map(), 'id').int()
				def := replay.marks[key] or { replay_mark(value.as_map())! }
				replay.marks[key] = def
				definitions << def
			}
			t.register_marks(definitions, ctx)!
		}
		'stage' {
			replay.staged[id] = t.stage_mark(header, at, str_field(args, 'row'), str_field(args, 'mark'), encode(field(args, 'value')), ctx)!
		}
		'commit' {
			pending := replay.staged[id] or { return error('missing stage') }
			replay.staged.delete(id)
			pending.commit(ctx)!
		}
		'storedMarks' { return '[' + t.stored_marks(ctx)!.join(',') + ']' }
		'form' { t.register_summary(trace_summary(args)!, ctx)! }
		'strictFacts' {
			mut props := []SummaryProperty{}
			for item in field(args, 'properties').as_array() {
				prop := item.as_map()
				if field(prop, 'getter') == json2.Any(true) {
					props << SummaryProperty{ name: str_field(prop, 'name'), get: never_read }
				} else {
					props << SummaryProperty{ name: str_field(prop, 'name'), value: str_field(prop, 'value') }
				}
			}
			summary_object(props)!
		}
		'seedStart' { replay.seed = busy_seed(t, str_field(args, 'kind'))! }
		'seedDone' {
			busy := replay.seed or { return error('missing seed') }
			replay.seed = none
			busy.finish()!
		}
		'viewOpen' {
			replay.views[str_field(args, 'name')] = t.open_summary_view(header, str_field(args, 'under'), str_field(args, 'kind'), str_field(args, 'field'), field(args, 'descending') == json2.Any(true), ctx)!
		}
		'viewRows' {
			view := replay.views[str_field(args, 'name')] or { return error('missing view') }
			mut ordered := []string{}
			for line in view.rows(ctx)! { ordered << str_field(thing_args(line)!, 'row') }
			return json2.encode(ordered)
		}
		'listen' {
			site := str_field(args, 'at')
			replay.activity[site] = t.watch_activity(header, site, ctx)!
		}
		'activity' {
			held := replay.activity[str_field(args, 'at')] or { return error('missing activity') }
			signal := held.changed()
			update := held.poll(ctx)!
			assert !update.changed || signal || update.info_changed
			return encode({
				'facts':       thing_json(update.facts)!
				'changed':     update.changed
				'infoChanged': update.info_changed
			})
		}
		'observe' {
			site := str_field(args, 'at')
			if str_field(args, 'kind') == 'scope' {
				watch := t.watch_scope(header, site, ctx)!
				watch.poll(ctx)!
				replay.scopes << watch
			} else {
				watch := t.watch_group(header, site, ctx)!
				watch.poll(ctx)!
				replay.groups << watch
			}
			replay.passes = t.fact_delivery()!.authority_passes
		}
		'quiet' {
			assert replay.scopes.len == 2 && replay.groups.len == 1
			for watch in replay.scopes {
				assert watch.poll(ctx)!.walks == 0
			}
			for watch in replay.groups {
				assert watch.poll(ctx)!.workspace_reads == 0
			}
			return (replay.passes == t.fact_delivery()!.authority_passes).str()
		}
		'drop' { t.drop_summary(str_field(args, 'kind'), ctx)! }
		'stageFacts' { replay.facts = t.stage_facts(raw, ctx)! }
		'commitFacts' {
			pending := replay.facts or { return error('missing staged facts') }
			replay.facts = none
			pending.commit(ctx)!
		}
		'storedFacts' { return t.stored_facts(str_field(args, 'row'), ctx)! }
		'factsOf' {
			return '[' + t.facts_of(field(args, 'rows').as_array().map(it.str()), ctx)!.join(',') + ']'
		}
		'failures' { return t.summary_failures()!.str() }
		else { return t.call(method, raw, ctx)! }
	}
	return 'null'
}

fn replay_settings(trace SettingCase, start i64) ! {
	mut host := settings_host(start)!
	defer { host.close() or {} }
	ctx := context.background()
	mut replay := SettingReplay{}
	defer {
		if busy := replay.seed { busy.finish() or {} }
		for _, watch in replay.activity { watch.close() }
		for watch in replay.scopes { watch.close() }
		for watch in replay.groups { watch.close() }
	}
	mut ids := {
		trace.minted[0]: host.things_store(ctx)!.owner(ctx)!.person
	}
	for index, step in trace.steps {
		t := host.things_store(ctx)!
		before := settings_revision(host)!
		where := trace.title + ' #' + index.str() + ' ' + step.method
		raw := bind_row_ids(step.args, ids)
		if step.method == 'republish' {
			args := thing_args(raw)!
			spec := RowSummary{
				kind:    'test.chat'
				version: 1
				fields:  {
					'turns': 'integer'
				}
			}
			source := t.start_publisher('test.notes', spec, ctx)!
			id := str_field(args, 'row')
			source.record(id, encode(field(args, 'summary')), ctx)!
			assert settings_revision(host)! == before
			host.crash()!
			host = host.restart()!
			reopened := host.things_store(ctx)!
			assert settings_revision(host)! == before
			repaired := reopened.start_publisher('test.notes', spec, ctx)!
			assert repaired.reconcile(ctx)! == 0
			assert settings_revision(host)! == before + 1
			assert step.answer == 'null' && !step.refused && ids.len == step.minted
			continue
		}
		answer := replay.step(host, t, step.method, raw, ctx) or {
			assert step.refused && err.msg() == unavailable, where + ' ' + err.msg()
			assert settings_revision(host)! == before, where
			continue
		}
		assert !step.refused, where
		if step.method in ['makeWorkspace', 'make', 'createPerson', 'makeGroup'] {
			id := thing_json(answer)!.str()
			assert directory_id(id) && id !in ids.values()
			ids[trace.minted[ids.len]] = id
		}
		assert ids.len == step.minted, where
		expected := bind_row_ids(step.answer, ids)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), where + ' ' + answer + ' expected ' + expected
		if step.method in ['pi', 'machineOwner', 'holdHome', 'readHome', 'info', 'archivedOf',
			'stage', 'stageFacts', 'storedMarks', 'storedFacts', 'factsOf', 'viewRows', 'quiet',
			'listen', 'activity', 'observe', 'viewOpen', 'seedStart', 'failures'] {
			assert settings_revision(host)! == before, where
		}
	}
	assert ids.len == trace.minted.len && replay.staged.len == 0 && replay.facts == none
}

fn test_pinned_row_settings() ! {
	ref := json2.decode[SettingCorpus]($embed_file('testdata/row_settings.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.filter(it.suite == 'home').len == 8
	assert ref.cases.filter(it.suite == 'opening').len == 6
	assert ref.cases.filter(it.suite == 'marks').len == 13
	assert ref.cases.filter(it.suite == 'facts').len == 21
	mut count := 0
	mut denied := 0
	for trace in ref.cases {
		replay_settings(trace, ref.start)!
		count += trace.steps.len
		denied += trace.steps.filter(it.refused).len
	}
	assert count == 590 && denied == 54
	println('Row settings | 48 cases, ' + count.str() + ' steps, ' + denied.str() + ' refusals')
}

fn make_note(store TestThings, ctx context.Context) !string {
	raw := store.call('make', '{"kind":"test.noted","name":"Plan","workspace":"pi","by":{"kind":"plugin","plugin":"test.notes"},"input":{}}', ctx)!
	return thing_json(raw)!.str()
}

fn test_cached_row_facts_cost() ! {
	if os.getenv('HASHISH_ROW_BENCH') != '1' { return }
	host := settings_host(1700000000000)!
	defer { host.close() or {} }
	ctx := context.background()
	store := host.things_store(ctx)!
	store.register_summary(RowSummary{
		kind:    'test.noted'
		version: 1
		fields:  {
			'title': 'string'
		}
	}, ctx)!
	mut rows := []string{}
	mut writes := []i64{}
	mut reads := []i64{}
	for i in 0 .. 35 {
		id := make_note(store, ctx)!
		mut timer := time.new_stopwatch()
		store.call('setFacts', '{"kind":"test.noted","row":"' + id + '","summary":{"title":"Plan"}}', ctx)!
		elapsed := timer.elapsed().microseconds()
		if i >= 5 {
			rows << id
			writes << elapsed
		}
	}
	before := settings_revision(host)!
	for i in 0 .. 35 {
		mut timer := time.new_stopwatch()
		page := store.facts_of(rows, ctx)!
		elapsed := timer.elapsed().microseconds()
		assert page.len == 30 && page.all(it.contains('Plan'))
		if i >= 5 { reads << elapsed }
	}
	assert settings_revision(host)! == before
	println('Row samples | commit us ' + json2.encode(writes))
	println('Row samples | cached us ' + json2.encode(reads))
	reads.sort()
	writes.sort()
	println('Rows | 5 warmups, 30 samples p50/p95 us, commit ' + writes[14].str() + '/' + writes[28].str() + ', 30 cached facts ' + reads[14].str() + '/' + reads[28].str())
}

fn test_signed_settings_recheck_and_survive_recovery() ! {
	mut host := settings_host(1700000000000)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := t.owner(ctx)!.person
	owner := 'Bearer ' + host.token('person', ann)!
	kim := t.person('Kim', ['pi'], 'viewer', ctx)!.person
	person := 'Bearer ' + host.token('person', kim)!
	workspace := host.hold_workspace(person, 'pi', ctx)!
	target := '{"kind":"view","view":"board"}'
	if _ := workspace.set_opening(target, ctx) {
		assert false
	}
	held := host.hold_default_app(person, ctx)!
	assert !held.read(ctx)!.can_set
	t.set_owner(owner, kim, true, ctx)!
	assert held.read(ctx)!.can_set
	held.set_app('vroom.board', ctx)!
	workspace.set_opening(target, ctx)!
	t.set_owner(owner, kim, false, ctx)!
	before := settings_revision(host)!
	if _ := held.set_app('vroom.other', ctx) {
		assert false
	}
	if _ := workspace.set_opening('null', ctx) {
		assert false
	}
	for invalid in ['[]', '{"kind":"view","app":"x"}', '{"kind":"view","view":"x","app":"y"}',
		'{"kind":"app","app":"' + '🎨'.repeat(129) + '"}'] {
		if _ := host.hold_workspace(owner, 'pi', ctx)!.set_opening(invalid, ctx) {
			assert false
		}
	}
	assert settings_revision(host)! == before
	seen := define_mark(MarkSpec{ name: 'test.seen', scalar: 'integer', fallback: '0', minimum: i64(0), rises: true })!
	t.register_marks([seen], ctx)!
	id := make_note(t, ctx)!
	spec := RowSummary{
		kind:    'test.noted'
		version: 1
		fields:  {
			'title': 'string'
		}
	}
	t.register_summary(spec, ctx)!
	raw := '{"row":"' + id + '","kind":"test.noted","summary":{"title":"Plan"}}'
	t.call('setFacts', raw, ctx)!
	t.set_mark(owner, 'pi', id, 'test.seen', '7', ctx)!
	worker := 'Bearer ' + host.token('worker', ann)!
	if _ := t.set_mark(worker, 'pi', id, 'test.seen', '9', ctx) {
		assert false
	}
	staged := t.stage_mark(owner, 'pi', id, 'test.seen', '9', ctx)!
	fact := t.stage_facts(raw, ctx)!
	revision := settings_revision(host)!
	host.crash()!
	host = host.restart()!
	store := host.things_store(ctx)!
	if _ := held.read(ctx) {
		assert false
	}
	if _ := staged.commit(ctx) {
		assert false
	}
	if _ := fact.commit(ctx) {
		assert false
	}
	if _ := t.facts_of([id], ctx) {
		assert false
	}
	if _ := store.mark_value(owner, 'pi', id, 'test.seen', ctx) {
		assert false
	}
	fresh := 'Bearer ' + host.token('person', ann)!
	assert host.hold_default_app(fresh, ctx)!.read(ctx)!.app == 'vroom.board'
	assert store.opening(fresh, 'pi', ctx)!.contains('board')
	assert store.stored_marks(ctx)!.len == 1
	assert store.stored_facts(id, ctx)!.contains('Plan')
	assert !store.facts_of([id], ctx)![0].contains('Plan')
	assert settings_revision(host)! == revision, 'new revision before plugin registration'
	store.register_marks([seen], ctx)!
	store.register_summary(spec, ctx)!
	assert settings_revision(host)! == revision, 'rewrote the recovered summary form'
	assert store.facts_of([id], ctx)![0].contains('Plan')
	assert store.mark_value(fresh, 'pi', id, 'test.seen', ctx)! == '7'
	assert settings_revision(host)! == revision
	println('Rows | owner demotion, malformed targets, restart, sign-in and stale handles checked')
}

fn race_mark(pending PendingMark, mut gate sync.WaitGroup) bool {
	gate.wait()
	pending.commit(context.background()) or { return false }
	return true
}

fn test_committing_marks_is_atomic_and_personal() ! {
	host := settings_host(1700000000000)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	a := t.owner(ctx)!.person
	b := t.person('Leo', ['pi'], 'viewer', ctx)!.person
	first := 'Bearer ' + host.token('person', a)!
	second := 'Bearer ' + host.token('person', b)!
	t.register_marks([define_mark(MarkSpec{ name: 'test.seen', scalar: 'integer', fallback: '0', rises: true })!], ctx)!
	mut gate := sync.new_waitgroup()
	gate.add(1)
	mut threads := []thread bool{}
	before := settings_revision(host)!
	for i in 1 .. 9 {
		op := t.stage_mark(first, 'pi', 'pi', 'test.seen', i.str(), ctx)!
		threads << spawn race_mark(op, mut gate)
	}
	gate.done()
	results := threads.wait()
	assert results[7]
	assert settings_revision(host)! == before + results.filter(it).len
	assert t.mark_value(first, 'pi', 'pi', 'test.seen', ctx)! == '8'
	assert t.mark_value(second, 'pi', 'pi', 'test.seen', ctx)! == '0'
	pending := t.stage_mark(second, 'pi', 'pi', 'test.seen', '1', ctx)!
	t.call('unsetRole', encode({
		'workspace': json2.Any('pi')
		'party':     directory_party(b)
	}), ctx)!
	version := settings_revision(host)!
	if _ := pending.commit(ctx) {
		assert false
	}
	if _ := t.call('setMark', '{"person":"' + b + '","workspace":"pi","row":"pi","mark":"test.seen","value":1}', ctx) {
		assert false
	}
	if _ := t.mark_value(second, 'pi', 'pi', 'test.seen', ctx) {
		assert false
	}
	t.set_mark(first, 'pi', 'pi', 'test.seen', '8', ctx)!
	assert settings_revision(host)! == version
	println('Rows | eight concurrent commits, highest value retained, readers isolated, access withdrawn')
}

fn test_summary_formats_and_unrelated_writes() ! {
	host := settings_host(1700000000000)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	id := make_note(t, ctx)!
	raw := '{"kind":"test.noted","row":"' + id + '","summary":{"title":"Plan"}}'
	base := RowSummary{
		kind:    'test.noted'
		version: 1
		fields:  {
			'title': 'string'
		}
	}
	t.register_summary(base, ctx)!
	pending := t.stage_facts(raw, ctx)!
	t.register_summary(RowSummary{
		kind:    'test.chat'
		version: 1
		fields:  {
			'turns': 'integer'
		}
	}, ctx)!
	pending.commit(ctx)!
	tracked := t.stage_facts(raw, ctx)!
	t.drop_summary('test.noted', ctx)!
	t.register_summary(base, ctx)!
	before := settings_revision(host)!
	if _ := tracked.commit(ctx) {
		assert false
	}
	if _ := t.register_summary(RowSummary{
		...base
		fields: {
			'title': 'integer'
		}
	}, ctx) {
		assert false
	}
	if _ := t.register_summary(RowSummary{ ...base, version: 2 }, ctx) {
		assert false
	}
	for invalid in ['{"title":"Plan","title":"Old"}', '{"title":"Plan","other":1}', 'null', '[]'] {
		if _ := t.call('setFacts', raw.replace('{"title":"Plan"}', invalid), ctx) {
			assert false
		}
	}
	assert settings_revision(host)! == before
	t.register_summary(RowSummary{
		...base
		version: 2
		migrate: fn (_ string, _ int) !string {
			return '{"title":"one","title":"two"}'
		}
	}, ctx)!
	assert t.facts_of([id, id], ctx)!.all(it.contains('"summary":null'))
	assert t.summary_failures()! == 1
	assert t.stored_facts(id, ctx)!.contains('Plan')
	t.call('setFacts', raw, ctx)!
	assert t.facts_of([id], ctx)![0].contains('Plan')
	println('Rows | registration changes, duplicate JSON keys, migration isolation and cache refresh checked')
}

fn never_read() !string {
	panic('Getter called across the JSON boundary')
}

fn trace_summary(args map[string]json2.Any) !RowSummary {
	spec := RowSummary{ kind: str_field(args, 'kind'), version: field(args, 'version').int(), fields: json2.decode[map[string]string](encode(field(args, 'fields')))! }
	if spec.version == 1 { return spec }
	if spec.version == 3 {
		return RowSummary{
			...spec
			migrate: fn (_ string, _ int) !string {
				return '{"answeredAt":1}'
			}
		}
	}
	if 'count' in spec.fields {
		return RowSummary{
			...spec
			migrate: fn (old string, _ int) !string {
				return encode({
					'count': field(thing_args(old)!, 'turns')
				})
			}
		}
	}
	if spec.fields['title'] == 'nonempty' { return RowSummary{ ...spec, migrate: title_upgrade } }
	if 'extra' in spec.fields {
		return RowSummary{
			...spec
			migrate: fn (old string, _ int) !string {
				if str_field(thing_args(old)!, 'title') == 'big' {
					return summary_object([
						SummaryProperty{ name: 'title', value: '"big"' },
						SummaryProperty{ name: 'extra', value: '100000000000000000000n' },
					])!
				}
				return old
			}
		}
	}
	if spec.fields['title'] == 'string' {
		return RowSummary{
			...spec
			migrate: fn (_ string, _ int) !string {
				return summary_object([SummaryProperty{ name: 'title', get: never_read }])!
			}
		}
	}
	return RowSummary{ ...spec, migrate: selective_upgrade }
}

struct BusySeed {
	entered chan bool
	release chan bool
	done    chan string
}

fn (s BusySeed) run(t TestThings, kind string) {
	input := '{"workspace":"pi","kind":"' + kind + '","name":"one","input":{},"by":{"kind":"plugin","plugin":"test.waiter"}}'
	id := t.seed_item('waiting', input, fn [s] (_ context.Context) ! {
		s.entered <- true
		_ := <-s.release
	}, context.background()) or {
		s.done <- ''
		return
	}
	s.done <- id
}

fn busy_seed(t TestThings, kind string) !BusySeed {
	busy := BusySeed{chan bool{cap: 1}, chan bool{cap: 1}, chan string{cap: 1}}
	spawn busy.run(t, kind)
	select {
		_ := <-busy.entered {
		}
		_ := <-busy.done {
			return error('seed failed to enter')
		}
		5 * time.second {
			busy.release <- true
			return error('seed hook timed out')
		}
	}
	return busy
}

fn (s BusySeed) finish() ! {
	s.release <- true
	select {
		id := <-s.done {
			if !directory_id(id) { return error('seed failed') }
		}
		5 * time.second {
			return error('seed finish timed out')
		}
	}
}
