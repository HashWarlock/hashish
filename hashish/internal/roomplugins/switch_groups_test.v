module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand
import time

struct GroupReference {
	revision string
	titles   []string
	observed []ReferenceFamily
}

struct ReferenceFamily {
	kind        string
	title       string
	note        string
	prefix      string
	frames      [][]ReferenceGroup
	changes     [][]string
	transitions []ReferenceSwitch
}

struct ReferenceGroup {
	heading string
	rows    []ReferenceChoice
}

struct ReferenceChoice {
	name     string
	label    string
	line     string
	checked  bool
	disabled bool
	role     string
}

struct ReferenceSwitch {
	tool    string
	removed []string
	manage  bool
}

fn settings_reference() !GroupReference {
	source := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-agent-tool-pages.json').to_string()
	data := json2.decode[GroupReference](source, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.titles.len == 4 && data.observed.len == 6
	return data
}

fn grouped_tool(root string, room string, kind string, label string, agent bool, role string) !ToolFamily {
	scope := ToolScope{model.sha(if agent { 'agent' } else { 'fred' }), 'service', room, kind, label, agent}
	return tool_family(root, scope, ToolHost{
		authorize: fn [role] (q ToolCheck) ToolAccess {
			return ToolAccess{ role: role, live: true, work: true, approved: true, nearest: q.scope.thing, main: true }
		}
	})!
}

fn demo_text(ns string, key string) !string { return '<' + ns + '>' + key }

fn test_grouped_offers_match_every_reference_switch_and_release() ! {
	root := os.join_path(os.temp_dir(), 'live-group-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	mut count := 0
	for suite in settings_reference()!.observed {
		admin := grouped_tool(root, room, suite.kind, 'base', false, 'admin')!
		admin.make([], ToolLimits{})!
		agent := grouped_tool(root, room, suite.kind, 'base', true, 'admin')!
		assert admin.switches() == suite.transitions.map(it.tool)
		all := agent.offer()!
		for transition in suite.transitions {
			name := transition.tool
			assert admin.switch_tool(name, false)!.disabled == [name]
			reopened := grouped_tool(root, room, suite.kind, 'base', true, 'admin')!
			next := reopened.offer()!
			assert next.manage == transition.manage
			for item in suite.transitions {
				if item.tool == 'manage' { continue }
				tool := suite.prefix + item.tool
				assert tool in all.tools()
				assert (tool !in next.tools()) == (tool in transition.removed), tool
			}
			if !next.manage {
				assert next.tools().len == suite.transitions.len - 1
			}
			for removed in transition.removed {
				if _ := all.check(removed) {
					assert false, removed
				}
			}
			assert admin.switch_tool(name, true)!.disabled.len == 0
			assert agent.offer()!.tools() == all.tools()
			count++
		}
		admin.remove()!
		admin.make([], ToolLimits{})!
		if _ := all.check(all.tools()[0]) {
			assert false
		}
	}
	assert count == 73
}

fn test_grouped_management_requires_admin_and_active_parent_on_same_room() ! {
	root := os.join_path(os.temp_dir(), 'group-grants-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	for kind in brokered_families {
		owner := grouped_tool(root, room, kind, 'base', false, 'editor')!
		owner.make([], ToolLimits{})!
		agent := grouped_tool(root, room, kind, 'base', true, 'admin')!
		limited := grouped_tool(root, room, kind, 'base', true, 'editor')!
		low := limited.offer()!
		schema := switch_group(kind)!
		assert schema.management + 'switch' !in low.tools()
		assert low.group_config()!.disabled.len == 0
		key := owner.switches()[0]
		if _ := low.group_switch(key, false) {
			assert false
		}
		active := agent.offer()!
		if _ := agent.switch_tool(key, false) {
			assert false
		}
		if _ := agent.remove() {
			assert false
		}
		target := grouped_tool(root, room, kind, 'child', true, 'admin')!
		if _ := target.make([], ToolLimits{}) {
			assert false
		}
		if _ := low.group_override(target, [key]) {
			assert false
		}
		other := grouped_tool(root, rand.uuid_v4(), kind, 'child', true, 'admin')!
		if _ := active.group_override(other, [key]) {
			assert false
		}
		if _ := active.group_override(tool_family(root, ToolScope{ ...target.scope, principal: model.sha('second') }, target.host)!, [key]) {
			assert false
		}
		if _ := active.group_override(grouped_tool(root, room, docs_family, 'child', true, 'admin')!, [key]) {
			assert false
		}
		owner.switch_tool('manage', false)!
		if _ := active.group_override(target, [key]) {
			assert false
		}
		assert !target.read()!.present
		owner.switch_tool('manage', true)!
		active.group_override(target, [key])!
		assert target.read()!.disabled == [key]
		assert active.group_switch(key, false)!.disabled == [key]
		active.group_switch('manage', false)!
		if _ := active.group_switch('manage', true) {
			assert false
		}
		if _ := active.group_config() {
			assert false
		}
		assert owner.read()!.disabled == [key, 'manage']
	}
}

fn test_group_form_atomicity_closure_order_and_earlier_snapshot() ! {
	root := os.join_path(os.temp_dir(), 'page-group-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	current := fn () i64 { return 7 }
	for suite in settings_reference()!.observed {
		source := grouped_tool(root, room, suite.kind, 'base', false, 'admin')!
		source.make(['manage'], ToolLimits{})!
		target := grouped_tool(root, room, suite.kind, 'target', false, 'admin')!
		form := target.override_form(source, none, current, demo_text)!
		defer { form.close() }
		labels := source.switches()
		for i, name in [labels.first(), 'manage', labels.first()] {
			form.pick(name, i != 0)!
			state := form.view()!
			off := state.rows.filter(!it.checked).map(it.name)
			assert off == labels.filter(it in suite.changes[i])
			assert !target.read()!.present
		}
		source.switch_tool('manage', true)!
		source.switch_tool(labels.first(), false)!
		assert form.view()!.rows.all(it.checked)
		for wrong in [[labels[0], labels[0]], ['__other'], ['bad'.repeat(30)]] {
			if _ := form.submit_checked(wrong) {
				assert false
			}
			assert form.view()!.rows.all(it.checked)
		}
		edit := form.submit_checked(labels.filter(it != 'manage'))!
		assert form.view()!.rows.all(it.disabled)
		assert !form.html()!.contains('<pi.harness>')
		if _ := form.submit_checked([]) {
			assert false
		}
		if _ := form.pick('manage', true) {
			assert false
		}
		assert edit.cancel() && !target.read()!.present
		assert form.view()!.problem == 'Refused' && !form.view()!.rows.last().checked
		retry := form.submit()!
		if _ := edit.apply() {
			assert false
		}
		retry.apply()!
		assert target.read()!.disabled == ['manage']
		assert form.view()!.made
		if _ := form.submit() {
			assert false
		}
		fresh := grouped_tool(root, room, suite.kind, 'more', false, 'admin')!
		prefill := fresh.override_form(source, [labels[1]], current, demo_text)!
		assert prefill.view()!.rows.filter(!it.checked).map(it.name) == [labels[1]]
		late := prefill.submit_checked([])!
		prefill.close()
		if _ := late.apply() {
			assert false
		}
		assert !fresh.read()!.present
	}
}

fn test_places_concurrent_early_and_late_rows_and_private_pending_cancel() ! {
	root := os.join_path(os.temp_dir(), 'many-rows-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	origin := grouped_tool(root, room, places_family, 'parent', false, 'editor')!
	origin.make([], ToolLimits{})!
	blocked := chan bool{cap: 1}
	current := fn [blocked] () i64 { return if blocked.len == 0 { i64(10) } else { i64(11) } }
	active := settings_with_labels([origin], false, current, demo_text)!
	defer { active.close() }
	first := active.start('places.things.off')!
	middle := active.start('places.rename.off')!
	last := active.start('places.manage.off')!
	assert active.html()!.count(' disabled data-disabled') == 3
	if _ := active.start('places.rename.off') {
		assert false
	}
	last.apply()!
	middle.apply()!
	first.apply()!
	assert origin.read()!.disabled == ['things', 'rename', 'manage']
	child := grouped_tool(root, room, places_family, 'team', false, 'editor')!
	form := child.override_form(origin, none, current, demo_text)!
	defer { form.close() }
	edit := form.submit_checked([])!
	blocked <- true
	if _ := edit.apply() {
		assert false
	}
	assert !child.read()!.present
	if _ := active.html() {
		assert false
	}
	if _ := form.html() {
		assert false
	}
}

fn test_parent_wait_refusal_retry_and_corrupt_settings() ! {
	root := os.join_path(os.temp_dir(), 'wait-group-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	base := grouped_tool(root, room, places_family, 'base', false, 'admin')!
	base.make(['manage'], ToolLimits{})!
	target := grouped_tool(root, room, places_family, 'new', false, 'admin')!
	for scenario in ['retry', 'delayed', 'permanent', 'loading', 'cancelled', 'signed-out', 'late'] {
		waited := chan bool{cap: 1}
		read := chan bool{cap: 1}
		current := fn [waited, scenario] () i64 {
			return if waited.len > 0 && scenario == 'signed-out' { i64(2) } else { i64(1) }
		}
		authorize := fn [scenario, waited, read] (q ToolCheck) ToolAccess {
			assert q.action == 'read'
			late := scenario == 'late' && read.len > 0
			if read.len == 0 { read <- true }
			return ToolAccess{
				role: 'viewer'
				live: true
				approved: scenario != 'permanent'
				cancelled: scenario == 'cancelled'
				loading: late || scenario == 'loading' || (scenario in ['retry', 'delayed', 'signed-out'] && waited.len == 0)
			}
		}
		parent := tool_family(root, base.scope, ToolHost{
			authorize: authorize
			settle: fn [scenario, waited] (q ToolCheck) ! {
				assert q.action == 'read'
				assert waited.len == 0
				if scenario == 'retry' { return error('pending') }
				waited <- true
			}
		})!
		if scenario !in ['delayed', 'permanent'] {
			if _ := target.override_form(parent, none, current, demo_text) {
				assert false
			}
			assert !target.read()!.present
			if scenario != 'retry' { continue }
			waited <- true
		}
		panel := target.override_form(parent, none, current, demo_text)!
		defer { panel.close() }
		assert panel.view()!.rows.last().checked == (scenario == 'permanent')
		assert panel.visit.unavailable == (scenario == 'permanent')
	}
	current := fn () i64 { return 9 }
	missing := grouped_tool(root, room, places_family, 'missing', false, 'admin')!
	first := target.override_form(missing, none, current, demo_text)!
	defer { first.close() }
	assert first.view()!.rows.all(it.checked)
	mut db := storage.private_sqlite_writer(root, tool_database)!
	db.exec("UPDATE agent_tools SET disabled='[false]'")!
	db.close()
	if _ := target.override_form(base, none, current, demo_text) {
		assert false
	}
	assert !target.read()!.present
}

fn test_switch_page_projection_timings() ! {
	if os.getenv('HASHISH_GROUP_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'many-rows-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	mut groups := []ToolFamily{}
	for ref in settings_reference()!.observed {
		source := grouped_tool(root, room, ref.kind, 'base', false, 'admin')!
		source.make(['manage'], ToolLimits{})!
		groups << source
	}
	page := settings_with_labels(groups, false, fn () i64 { return 1 }, demo_text)!
	defer { page.close() }
	mut ns := []i64{}
	mut bytes := 0
	for i in 0 .. 105 {
		mut watch := time.new_stopwatch()
		value := page.html()!
		if i >= 5 { ns << watch.elapsed().nanoseconds() }
		assert value.count('role="switch"') == 73
		bytes = value.len
	}
	ns.sort()
	println(json2.encode({
		'bytes':   i64(bytes)
		'rows':    73
		'warmup':  5
		'samples': ns.len
		'p50Ns':   ns[49]
		'p95Ns':   ns[94]
		'p99Ns':   ns[98]
	}))
}
