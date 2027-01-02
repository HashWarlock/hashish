module roomcontext

import hashish.internal.model { encode, field, parse_json, render, sha, str_field, strings_any }
import hashish.internal.roomplugins
import json2
import os
import rand

@[heap]
struct Access {
mut:
	edit   bool = true
	read   bool = true
	locked bool
}

fn settings_family(root string, session string, name string, mut a Access) !roomplugins.ToolFamily {
	scope := roomplugins.ToolScope{sha('reader'), 'billing', session, roomplugins.context_family, name, false}
	return roomplugins.tool_family(root, scope, roomplugins.ToolHost{
		authorize: fn [mut a] (q roomplugins.ToolCheck) roomplugins.ToolAccess {
			return roomplugins.ToolAccess{
				role:     if a.edit { 'editor' } else { 'viewer' }
				live:     a.read || q.scope.thing != 'ancestor'
				locked:   a.locked
				approved: true
				nearest:  q.scope.thing
			}
		}
	})!
}

fn test_pinned_context_panel() ! {
	raw := $embed_file('testdata/pi-context-panel.json').to_string()
	d := parse_json(raw)!.as_map()
	assert str_field(d, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(d, 'cases').as_array()
	assert cases.len == 7
	mut steps := 0
	for i, sample in cases {
		steps += run_panel(i, sample.as_map())!
	}
	assert steps == 47
	println('PASS 47 control observations across six desktop flows and one phone reload')
}

fn run_panel(i int, fixture map[string]json2.Any) !int {
	root := os.join_path(os.temp_dir(), 'context-panel-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	mut gate := &Access{}
	f := settings_family(root, session, 'ancestor', mut gate)!
	target := settings_family(root, session, 'local', mut gate)!
	mut saved := f.make_context(if i in [0, 1, 5] { ['read'] } else { []string{} }, [
		10,
		7,
		7,
		10,
		1,
		7,
		10,
	][i])!
	mut form := target.context_form(f)!
	mut view := roomplugins.context_choice(saved.search_limit, true)!
	mut ticket := u64(0)
	mut called := []json2.Any{}
	mut submitted := false
	mut flipped := false
	mut denied := false
	steps := field(fixture, 'steps').as_array()
	for step_index, step in steps {
		row := step.as_map()
		event := str_field(row, 'action')
		value := str_field(row, 'value')
		// The other writer, permission service and refusal are inputs in
		// Pi's original scenarios, independent of the expected DOM state.
		if i == 1 && flipped && !denied && event == 'before' {
			gate.edit = false
			if _ := f.context_limit(20) {
				assert false
			}
			assert !view.finish(ticket, false)
			gate.edit = true
			denied = true
		}
		if i == 3 && event == 'open' {
			saved = f.context_limit(7)!
			view.replace(saved.search_limit, true)!
		}
		if i in [2, 3] && event == 'settled' {
			saved = f.context_limit(if i == 2 { 10 } else { 8 })!
			view.replace(saved.search_limit, true)!
			assert view.restore_focus() && !view.restore_focus()
		}
		if (i == 1 && event == 'settled') || (i == 6 && event == 'saved') {
			saved = f.context_limit(20)!
			assert view.finish(ticket, true)
			assert view.restore_focus()
		}
		match event {
			'open' { view.expand()! }
			'pick' {
				ticket = view.choose(value.int())!
				if i == 5 {
					form.count(value.int())!
					assert view.finish(ticket, true)
				} else {
					called << json2.Any({
						'method': json2.Any('configure')
						'args':   json2.Any({
							'searchLimit': json2.Any(value.int())
						})
					})
				}
			}
			'flip' {
				flipped = true
				if i == 5 {
					form.pick(value, false)!
				} else {
					saved = f.switch_tool(value, false)!
					called << json2.Any({
						'method': json2.Any('switchTool')
						'args':   json2.Any({
							'tool': json2.Any(value)
							'on':   false
						})
					})
				}
			}
			'grant' {
				gate.edit = !gate.edit
				view.replace(saved.search_limit, gate.edit)!
			}
			'make' {
				assert !target.read()!.present
				assert f.read()! == saved
				fields := form.fields()!
				input := json2.Any({
					'disabled':    json2.Any(strings_any(fields.disabled))
					'searchLimit': json2.Any(fields.search_limit)
				})
				called << json2.Any({
					'method': json2.Any('makeThing')
					'args':   json2.Any({
						'input': input
					})
				})
				saved = form.submit()!
				assert saved.search_limit == 5
				assert saved.disabled == ['search', 'read']
				assert f.read()!.search_limit == 7
				submitted = true
			}
			'mount' {
				if step_index != 0 {
					fresh := settings_family(root, session, 'ancestor', mut gate)!.read()!
					view = roomplugins.context_choice(fresh.search_limit, true)!
				}
			}
			'before', 'settled', 'saved', 'reload' {}
			else {
				assert false
			}
		}
		assert view.text() == str_field(row, 'selected')
		assert view.can_edit() == field(row, 'editable').bool()
		assert view.expanded() == field(row, 'expanded').bool()
		assert view.rejected() == field(row, 'error').bool()
		assert (view.waiting() || submitted) == field(row, 'pending').bool()
		fields := if i == 5 && !submitted { form.fields()! } else { saved }
		assert fields.search_limit == view.value()
		assert ['search', 'read', 'handoff', 'manage'].filter(it in fields.disabled) == field(row, 'disabled').as_array().map(it.str())
	}
	assert render(parse_json(encode(called))!, .canonical) == render(field(fixture, 'calls'), .canonical)
	return steps.len
}

fn test_replacement_and_form_refusals() ! {
	mut v := roomplugins.context_choice(7, true)!
	assert v.options() == [5, 7, 10, 20]
	v.expand()!
	if _ := v.choose(19) {
		assert false
	}
	first := v.choose(20)!
	v.replace(7, true)!
	v.expand()!
	next := v.choose(5)!
	assert !v.finish(first, true) && v.waiting() && v.value() == 7
	v.replace(10, false)!
	assert !v.finish(next, true) && !v.waiting() && v.value() == 10
	if _ := v.expand() {
		assert false
	}
	root := os.join_path(os.temp_dir(), 'context-check-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	name := rand.uuid_v4()
	mut gate := &Access{}
	source := settings_family(root, name, 'ancestor', mut gate)!
	target := settings_family(root, name, 'local', mut gate)!
	other := settings_family(root, rand.uuid_v4(), 'elsewhere', mut gate)!
	source.make_context([], 7)!
	if _ := source.model_settings(false) {
		assert false
	}
	if _ := target.model_form(none, none) {
		assert false
	}
	if _ := other.context_form(source) {
		assert false
	}
	mut form := target.context_form(source)!
	gate.read = false
	if _ := form.submit() {
		assert false
	}
	gate.read = true
	gate.locked = true
	if _ := source.context_limit(6) {
		assert false
	}
	gate.locked = false
	assert source.read()!.search_limit == 7
	source.remove()!
	source.make_context([], 7)!
	if _ := form.submit() {
		assert false
	}
	assert !target.read()!.present
	mut cancelled := target.context_form(none)!
	cancelled.close()
	if _ := cancelled.submit() {
		assert false
	}
	println('PASS stale reply, lost edit, locked value, cross-session, retired source and closed form')
}
