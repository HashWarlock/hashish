module roomplugins

import hashish.internal.model
import json2
import os
import rand

fn tool_page_families(root string, denied chan bool) ![]ToolFamily {
	room := rand.uuid_v4()
	mut families := []ToolFamily{}
	for kind in [docs_family, model_family, subagent_family] {
		scope := ToolScope{model.sha('editor'), 'dispatch', room, kind, 'desk', false}
		family := tool_family(root, scope, ToolHost{
			authorize: fn [denied] (check ToolCheck) ToolAccess {
				role := if denied.len > 0 && check.scope.kind == docs_family {
					'viewer'
				} else {
					'editor'
				}
				return ToolAccess{ role: role, live: true, approved: true, nearest: check.scope.thing }
			}
		})!
		family.make([], ToolLimits{})!
		families << family
	}
	return families
}

fn test_tool_page_rejects_mixed_sessions_and_stale_choices() ! {
	root := os.join_path(os.temp_dir(), 'vroom-settings-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	denied := chan bool{cap: 1}
	families := tool_page_families(root, denied)!
	rotation := chan bool{cap: 2}
	current := fn [rotation] () i64 { return 1 + i64(rotation.len) }
	if _ := tool_settings_page([], false, current) {
		assert false
	}
	if _ := tool_settings_page(families, false, fn () i64 { return 0 }) {
		assert false
	}
	docs := families[0]
	models := families[1]
	scope := models.scope
	for bad in [docs, ToolFamily{ ...models, root: root + '/other' },
		tool_family(root, ToolScope{ ...scope, principal: model.sha('other') }, models.host)!,
		tool_family(root, ToolScope{ ...scope, agent: true }, models.host)!,
		tool_family(root, ToolScope{ ...scope, product: 'other' }, models.host)!,
		tool_family(root, ToolScope{ ...scope, room: rand.uuid_v4() }, models.host)!,
		tool_family(root, ToolScope{ ...scope, kind: coding_family }, models.host)!] {
		if _ := tool_settings_page([docs, bad], false, current) {
			assert false
		}
	}
	page := tool_settings_page(families, false, current)!
	defer { page.close() }
	markup := page.html()!
	assert markup.count('role="switch"') == 8
	assert !markup.contains(root) && !markup.contains(scope.principal) && !markup.contains(scope.room)
	for invalid in ['', 'docs', 'docs.manage', 'models.list.off', 'docs.images.off',
		'docs.manage.off.extra', 'docs.manage.on', 'docs.manage.0', 'docs.manage.off\x00',
		'x'.repeat(65)] {
		if _ := page.start(invalid) {
			assert false, invalid
		}
	}
	pending := page.start('docs.manage.off')!
	assert page.html()!.count(' disabled') == 1
	if _ := page.start('docs.manage.off') {
		assert false
	}
	page.start('models.manage.off')!.apply()!
	denied <- true
	if _ := pending.apply() {
		assert false
	}
	assert page.html()!.contains('role="alert"')
	assert docs.read()!.disabled.len == 0 && models.read()!.disabled == ['manage']
	_ := <-denied
	page.start('docs.manage.off')!.apply()!
	assert !page.html()!.contains('role="alert"')
	if _ := page.start('docs.manage.off') {
		assert false
	}
	old := page.start('docs.read.off')!
	rotation <- true
	if _ := old.apply() {
		assert false
	}
	if _ := page.html() {
		assert false
	}
	if _ := page.start('docs.list.off') {
		assert false
	}
	assert docs.read()!.disabled == ['manage']
	fresh := tool_settings_page(families, false, current)!
	late := fresh.start('subagents.enabled.off')!
	fresh.close()
	if _ := late.apply() {
		assert false
	}
	assert families[2].read()!.disabled.len == 0
	readonly := tool_settings_page(families, true, current)!
	defer { readonly.close() }
	assert readonly.html()!.count(' disabled') == 8
	if _ := readonly.start('docs.manage.on') {
		assert false
	}
}

// Isolated stdin driver for the browser test. No sockets, real accounts or
// external data. Only the test gets to change the role and restart a visit.
fn test_tool_page_browser_driver() ! {
	if os.getenv('HASHISH_TOOL_PAGE_TEST') != '1' { return }
	root := os.join_path(os.temp_dir(), 'vroom-browser-tools-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	denied := chan bool{cap: 1}
	families := tool_page_families(root, denied)!
	current := fn () i64 { return 1 }
	mut page := tool_settings_page(families, false, current)!
	defer { page.close() }
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		command := line.trim_space()
		mut refused := false
		if command in ['open', 'readonly'] {
			page.close()
			page = tool_settings_page(families, command == 'readonly', current)!
		} else if command == 'viewer' {
			denied <- true
		} else if command == 'editor' {
			_ := <-denied
		} else if command.starts_with('change ') {
			if edit := page.start(command[7..]) {
				edit.apply() or { refused = true }
			} else {
				refused = true
			}
		} else {
			return error('Unknown settings test command')
		}
		println(model.encode({
			'html':    json2.Any(page.html()!)
			'refused': refused
		}))
		flush_stdout()
	}
}
