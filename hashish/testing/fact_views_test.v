module testing

import context
import hashish.internal.model { encode, field, str_field }
import json2
import time

fn fact_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			publishers: {
				'test.chat': 'test.notes'
			}
		})!]
	})!
}

fn chat_form() RowSummary {
	return RowSummary{
		kind:    'test.chat'
		version: 1
		fields:  {
			'turns': 'integer'
		}
	}
}

fn make_fact_chat(t TestThings, title string, ctx context.Context) !string {
	return thing_json(t.call('makeWorkspace', '{"workspace":"pi","kind":"test.chat","name":"' + title + '","input":{},"by":{"kind":"plugin","plugin":"test.notes"}}', ctx)!)!.str()
}

fn write_turns(t TestThings, id string, turns int, ctx context.Context) ! {
	t.call('setFacts', '{"row":"' + id + '","kind":"test.chat","summary":{"turns":' + turns.str() + '}}', ctx)!
}

fn test_activity_access_is_rechecked_after_migration() ! {
	host := fact_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	chat := make_fact_chat(t, 'Review', ctx)!
	person := t.person('Kim', [chat], 'viewer', ctx)!.person
	header := 'Bearer ' + host.token('person', person)!
	t.register_summary(chat_form(), ctx)!
	write_turns(t, chat, 3, ctx)!
	inert := thing_args(t.workspace_info(header, '', ctx)!)!
	assert str_field(inert, 'workspace') == 'pi' && field(inert, 'parent') == json2.Any(json2.null)
	assert field(inert, 'present') == json2.Any(false) && 'private' !in inert && 'showsThings' !in inert
	assert 'attention' !in inert && 'summary' !in inert
	if _ := t.watch_activity(header, 'pi', ctx) {
		assert false
	}
	if _ := t.watch_activity('Bearer ' + host.token('worker', 's1')!, chat, ctx) {
		assert false
	}
	reader := t.watch_activity(header, chat, ctx)!
	defer { reader.close() }
	assert reader.poll(ctx)!.changed
	assert !reader.poll(ctx)!.changed
	t.register_summary(RowSummary{
		...chat_form()
		version: 2
		migrate: fn [t, person, chat] (old string, _ int) !string {
			t.call('unsetRole', encode({
				'workspace': json2.Any(chat)
				'party':     directory_party(person)
			}), context.background())!
			return old
		}
	}, ctx)!
	assert reader.changed()
	if _ := reader.poll(ctx) {
		assert false
	}
	if _ := reader.poll(ctx) {
		assert false
	}
	assert t.fact_delivery()!.active == 0
	if _ := t.workspace_info(header, chat, ctx) {
		assert false
	}
	if _ := t.watch_activity(header, chat, ctx) {
		assert false
	}
	t.register_summary(RowSummary{
		...chat_form()
		version: 2
		migrate: fn (old string, _ int) !string { return old }
	}, ctx)!
	privileged := t.watch_activity(owner, chat, ctx)!
	defer { privileged.close() }
	assert privileged.poll(ctx)!.facts.contains('"turns":3')
	println('Activity | denied inert ancestors and workers, rejected access revoked inside migration, retained owner access')
}

fn ordered_ids(view SummaryView, ctx context.Context) ![]string {
	mut ids := []string{}
	for line in view.rows(ctx)! { ids << str_field(thing_args(line)!, 'row') }
	return ids
}

fn test_held_order_handles_ties_missing_values_and_demotion() ! {
	host := fact_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	viewer := t.person('Reader', ['pi'], 'viewer', ctx)!.person
	header := 'Bearer ' + host.token('person', viewer)!
	if _ := t.open_summary_view(header, 'pi', 'test.noted', 'size', false, ctx) {
		assert false
	}
	t.set_owner(owner, viewer, true, ctx)!
	items := t.open_summary_view(header, 'pi', 'test.noted', 'size', false, ctx)!
	assert items.rows(ctx)!.len == 0
	t.set_owner(owner, viewer, false, ctx)!
	t.call('setRole', encode({
		'workspace': json2.Any('pi')
		'party':     directory_party(viewer)
		'role':      'viewer'
		'source':    {
			'kind': json2.Any('manual')
		}
		'by':        {
			'kind':   json2.Any('plugin')
			'plugin': 'pi.testing'
		}
	}), ctx)!
	assert t.scope_access(header, 'pi', ctx)!.role == 'viewer'
	if _ := items.rows(ctx) {
		assert false
	}
	up := t.open_summary_view(header, 'pi', 'test.chat', 'turns', false, ctx)!
	down := t.open_summary_view(header, 'pi', 'test.chat', 'turns', true, ctx)!
	empty := make_fact_chat(t, 'No facts', ctx)!
	a := make_fact_chat(t, 'One', ctx)!
	b := make_fact_chat(t, 'Two', ctx)!
	c := make_fact_chat(t, 'Three', ctx)!
	assert up.rows(ctx)!.len == 0
	t.register_summary(chat_form(), ctx)!
	write_turns(t, a, 10, ctx)!
	write_turns(t, b, 2, ctx)!
	write_turns(t, c, 10, ctx)!
	assert ordered_ids(up, ctx)! == [b, a, c, empty]
	assert ordered_ids(down, ctx)! == [a, c, b, empty]
	t.drop_summary('test.chat', ctx)!
	assert down.rows(ctx)!.len == 0
	t.register_summary(chat_form(), ctx)!
	assert ordered_ids(down, ctx)! == [a, c, b, empty]
	println('Selection | owner demotion, both sort directions, ties, missing summaries and restoration passed')
}

fn test_publisher_rebinding_and_failed_upgrade_are_atomic() ! {
	host := fact_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	spec := chat_form()
	id := make_fact_chat(t, 'Publish', ctx)!
	if _ := t.start_publisher('test.other', spec, ctx) {
		assert false
	}
	first := t.start_publisher('test.notes', spec, ctx)!
	if _ := first.record(id, '{"turns":"1"}', ctx) {
		assert false
	}
	if _ := first.record('pi', '{"turns":1}', ctx) {
		assert false
	}
	first.record(id, '{"turns":1}', ctx)!
	t.call('setFacts', '{"kind":"test.chat","row":"' + id + '","attention":"working"}', ctx)!
	original := t.stored_facts(id, ctx)!
	assert field(thing_args(original)!, 'summary') == json2.Any(json2.null)
	wrong := RowSummary{ ...spec, version: 2, migrate: fn (old string, _ int) !string { return old } }
	if _ := t.start_publisher('test.notes', wrong, ctx) {
		assert false
	}
	assert t.stored_facts(id, ctx)! == original
	assert first.reconcile(ctx)! == 1
	assert first.reconcile(ctx)! == 0
	now := t.stored_facts(id, ctx)!
	assert now.contains('"turns":1') && now.contains('"attention":"working"')
	next := t.start_publisher('test.notes', spec, ctx)!
	if _ := first.record(id, '{"turns":2}', ctx) {
		assert false
	}
	if _ := first.reconcile(ctx) {
		assert false
	}
	assert next.reconcile(ctx)! == 0
	next.record(id, '{"turns":2}', ctx)!
	t.drop_summary('test.chat', ctx)!
	if _ := next.reconcile(ctx) {
		assert false
	}
	assert t.stored_facts(id, ctx)! == now
	t.start_publisher('test.notes', spec, ctx)!
	assert t.stored_facts(id, ctx)!.contains('"turns":2')
	println('Publisher | owner, row kind, form, failed upgrade, stale binding, independent facts and idempotent repair passed')
}

fn test_busy_seed_rejects_duplicates_and_can_be_retried() ! {
	mut host := fact_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	raw := '{"workspace":"pi","kind":"test.noted","name":"Memo","input":{},"by":{"kind":"plugin","plugin":"test.notes"}}'
	fail := fn (_ context.Context) ! { return error('failed hook') }
	if _ := t.seed_item('memo', raw, fail, ctx) {
		assert false
	} else {
		assert err.msg() == 'failed hook'
	}
	id := t.seed_item('memo', raw, fn [t, raw, fail] (nested context.Context) ! {
		t.register_summary(chat_form(), nested)!
		if _ := t.seed_item('memo', raw, fail, nested) {
			assert false
		} else {
			assert err.msg() == unavailable
		}
	}, ctx)!
	assert t.seed_item('memo', raw, fail, ctx)! == id
	if _ := t.seed_item('memo', raw.replace('Memo', 'Changed'), fail, ctx) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	host.crash()!
	host = host.restart()!
	restored := host.things_store(ctx)!
	assert restored.seed_item('memo', raw, fail, ctx)! == id
	restored.call('remove', '{"workspace":"pi","thing":"' + id + '"}', ctx)!
	next := restored.seed_item('memo', raw, fn (_ context.Context) ! {}, ctx)!
	assert next != id
	println('Seed | failed hook, reentrant registration, busy rejection, restart deduplication and reseed passed')
}

fn test_activity_observers_are_targeted() ! {
	host := fact_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	header := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	chat := make_fact_chat(t, 'Activity', ctx)!
	other := make_fact_chat(t, 'Other', ctx)!
	t.register_summary(chat_form(), ctx)!
	mut quiet := []ActivityWatch{}
	defer {
		for observer in quiet { observer.close() }
	}
	for _ in 0 .. 64 { quiet << t.watch_activity(header, other, ctx)! }
	active := t.watch_activity(header, chat, ctx)!
	defer { active.close() }
	scope := t.watch_scope(header, other, ctx)!
	defer { scope.close() }
	scope.poll(ctx)!
	assert active.poll(ctx)!.info_changed
	before := t.fact_delivery()!
	assert before.active == 65
	mut writes := []i64{}
	mut reads := []i64{}
	for i in 0 .. 35 {
		mut timer := time.new_stopwatch()
		write_turns(t, chat, i, ctx)!
		elapsed := timer.elapsed().microseconds()
		assert active.changed() && !active.changed()
		timer.restart()
		update := active.poll(ctx)!
		polled := timer.elapsed().microseconds()
		assert update.changed && !update.info_changed
		assert field(field(thing_args(update.facts)!, 'summary').as_map(), 'turns').int() == i
		if i >= 5 {
			writes << elapsed
			reads << polled
		}
	}
	after := t.fact_delivery()!
	assert after.authority_passes == before.authority_passes
	assert after.activity_visits == before.activity_visits + 35
	assert scope.poll(ctx)!.walks == 0
	for observer in quiet {
		assert !observer.changed()
	}
	write_turns(t, chat, 35, ctx)!
	write_turns(t, chat, 36, ctx)!
	assert active.changed() && !active.changed()
	assert active.poll(ctx)!.facts.contains('"turns":36')
	t.person('Reader', [other], 'viewer', ctx)!
	assert t.fact_delivery()!.authority_passes > after.authority_passes
	println('Activity | 35 writes, 35 listener visits, 64 unrelated readers quiet, zero permission passes, coalescing and subsequent role changes passed')
	println('Fact samples | publish us ' + json2.encode(writes))
	println('Fact samples | poll us ' + json2.encode(reads))
}
