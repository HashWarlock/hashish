module hashish

import hashish.internal.model
import json2
import os
import rand

const grouped_kinds = [vroom_places_tools, vroom_review_tools, vroom_plugin_tools,
	vroom_terminal_tool_family, vroom_docs_tools, vroom_mail_tools]

fn grouped_fixture(root string, room string, kind string, thing string, blocked chan bool) !VroomToolFamily {
	scope := VroomToolScope{ principal: model.sha('teammate'), product: 'dispatch', room: room, kind: kind, thing: thing }
	return vroom_tool_family(root, scope, fn [blocked] (q VroomToolCheck) VroomToolAccess {
		return VroomToolAccess{ role: 'admin', live: true, approved: q.action != 'make' || blocked.len == 0, nearest: q.scope.thing }
	}, none)!
}

fn test_settings_and_override_use_the_active_catalog() ! {
	if os.getenv('HASHISH_TOOL_OVERRIDE_TEST') == '1' { return }
	root := os.join_path(os.temp_dir(), 'settings-languages-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	blocked := chan bool{cap: 1}
	current := fn () i64 { return 1 }
	mut parents := []VroomToolFamily{}
	for kind in grouped_kinds {
		parent := grouped_fixture(root, room, kind, 'base', blocked)!
		parent.make(['manage'], VroomToolChange{})!
		parents << parent
	}
	child := grouped_fixture(root, room, vroom_places_tools, 'here', blocked)!
	default_page := vroom_tool_settings_page(parents, false, current)!
	assert default_page.html()!.count('role="switch"') == 73
	default_page.close()
	for locale in ['en', 'es', 'de', 'fr', 'ja', 'ko', 'zh-Hans', 'zh-Hant'] {
		reader := vroom_plugin_reader(locale, [])!
		settings := reader.tool_settings(parents, true, current)!
		page := settings.html()!
		settings.close()
		assert page.count('data-disabled') == 73 && page.count('<legend>') == 6
		label := reader.messages('pi.harness')!.text('placesRequestSchema', [])!
		assert page.contains(label)
		form := reader.tool_override(child, parents[0], none, current)!
		assert form.view()!.rows[35].label == label
		assert form.html()!.count('role="checkbox"') == 39
		assert !form.view()!.rows.last().checked
		form.pick('manage', true)!
		form.close()
		assert !child.read()!.present
	}
}

fn test_control_handler_needs_live_work_and_separate_management() ! {
	if os.getenv('HASHISH_TOOL_OVERRIDE_TEST') == '1' { return }
	root := os.join_path(os.temp_dir(), 'settings-worker-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := grouped_fixture(root, room, vroom_plugin_tools, 'base', chan bool{cap: 1})!
	editor.make([], VroomToolChange{})!
	stop := chan bool{cap: 1}
	calls := chan bool{cap: 2}
	worker := vroom_tool_family(root, VroomToolScope{
		principal: model.sha('agent')
		product:   'dispatch'
		room:      room
		kind:      vroom_plugin_tools
		thing:     'base'
		agent:     true
	}, fn [stop] (q VroomToolCheck) VroomToolAccess {
		return VroomToolAccess{ role: 'admin', live: true, approved: true, work: stop.len == 0, nearest: q.scope.thing }
	}, none)!
	offer := worker.offer()!
	name := 'pi__control__plugins__config'
	handler := bind_vroom_turn_tool(offer, VroomToolHandler{
		name:        name
		version:     1
		replay_safe: true
		accept:      fn (_ json2.Any) bool { return true }
		execute:     fn [calls] (_ string, _ json2.Any, _ VroomToolSettings) !json2.Any {
			calls <- true
			return json2.Any('ok')
		}
	})!
	assert handler.execute('first', json2.Any(''))!.str() == 'ok'
	stop <- true
	if _ := handler.execute('stale', json2.Any('')) {
		assert false
	}
	assert calls.len == 1 && name !in worker.offer()!.tools()
	assert offer.group_config()!.present
	_ := <-stop
	editor.switch_tool('manage', false)!
	assert name in worker.offer()!.tools()
	if _ := offer.group_config() {
		assert false
	}
	editor.switch_tool('config', false)!
	if _ := handler.execute('disabled', json2.Any('')) {
		assert false
	}
	assert calls.len == 1
}

// The browser driver has a private synthetic database per process. The
// harness changes the simulated role, independent of the submitted fields.
fn test_override_browser_host() ! {
	if os.getenv('HASHISH_TOOL_OVERRIDE_TEST') != '1' { return }
	root := os.join_path(os.temp_dir(), 'settings-browser-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	blocked := chan bool{cap: 1}
	current := fn () i64 { return 1 }
	reader := vroom_plugin_reader('en', [])!
	for kind in grouped_kinds {
		parent := grouped_fixture(root, room, kind, 'base', blocked)!
		parent.make(['manage'], VroomToolChange{})!
		child := grouped_fixture(root, room, kind, 'team', blocked)!
		inherited := reader.tool_settings([parent], true, current)!
		form := reader.tool_override(child, parent, none, current)!
		mut refused := false
		mut reject_next := false
		for {
			saved := child.read()!
			result := if saved.present {
				view := reader.tool_settings([child], false, current)!
				markup := view.html()!
				view.close()
				markup
			} else {
				form.html()!
			}
			println(model.encode({
				'kind':    json2.Any(kind)
				'parent':  inherited.html()!
				'child':   result
				'present': saved.present
				'refused': refused
			}))
			flush_stdout()
			line := os.get_raw_line()
			if line.len == 0 { return }
			request := line.trim_space()
			if request == 'next' { break }
			refused = false
			if request == 'cancel' {
				form.close()
				assert !child.read()!.present
				break
			}
			if request == 'refuse' {
				reject_next = true
				continue
			}
			assert !saved.present
			checked := json2.decode[[]string](request, strict: true)!
			edit := form.submit_checked(checked) or {
				refused = true
				continue
			}
			if reject_next { blocked <- true }
			edit.apply() or { refused = true }
			if reject_next {
				_ := <-blocked
				reject_next = false
			}
		}
		assert parent.read()!.disabled == ['manage']
		inherited.close()
		form.close()
	}
}
