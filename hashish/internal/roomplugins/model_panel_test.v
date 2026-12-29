module roomplugins

import hashish.internal.model
import json2
import os
import rand

struct PinnedPanels {
	revision string
	cases    []PinnedPanel
}

struct PinnedPanel {
	title     string
	off       []string
	form      bool
	calls     []PinnedEdit
	snapshots []PinnedScreen
}

struct PinnedEdit {
	method string
	args   PinnedChoice
}

struct PinnedChoice {
	tool  string
	on    bool
	input PinnedSeed
}

struct PinnedSeed {
	disabled []string
}

struct PinnedScreen {
	event string
	busy  bool
	rows  []PinnedRow
}

struct PinnedRow {
	name     string
	text     string
	checked  bool
	disabled bool
	problem  string @[json: 'error']
}

fn panel_test_scope(name string) ToolScope {
	return ToolScope{
		principal: model.sha('anna')
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		kind:      model_family
		thing:     name
	}
}

fn panel_family(root string, scope ToolScope, role string, refused chan bool) !ToolFamily {
	return tool_family(root, scope, ToolHost{
		authorize: fn [role, refused] (q ToolCheck) ToolAccess {
			return ToolAccess{ role: role, live: true, approved: refused.len == 0 || q.action != 'switch', nearest: q.scope.thing }
		}
	})!
}

fn panel_trial(c PinnedPanel) ![]string {
	root := os.join_path(os.temp_dir(), 'vroom-panel-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	denied := chan bool{cap: 1}
	source := panel_family(root, panel_test_scope('pi'), 'editor', denied)!
	source.make(c.off, ToolLimits{})!
	target := panel_family(root, panel_test_scope('team'), 'editor', denied)!
	p := if c.form { target.model_form(source, none)! } else { source.model_settings(false)! }
	defer { p.close() }
	mut pending := []ModelEdit{}
	mut calls := 0
	mut frames := []string{}
	for i, expected in c.snapshots {
		screen := p.view()!
		assert screen.busy == expected.busy && screen.form == c.form, c.title
		assert screen.rows.len == 3 && expected.rows.len == 3
		for j, row in screen.rows {
			want := expected.rows[j]
			assert want == PinnedRow{row.name, row.label + row.description, row.checked, row.disabled, row.problem}, expected.event
		}
		html := p.html()!
		assert html.count('type="checkbox"') == 3
		assert html.count('role="alert"') == screen.rows.filter(it.problem != '').len
		assert !html.contains(root) && !html.contains('sha256:')
		frames << html
		if expected.event == 'mounted' || expected.event == 'settled' { continue }
		if expected.event == 'release' {
			// The second request reaching the store first must not lose
			// the other row. A handle cannot be applied twice.
			for edit in pending.reverse() {
				edit.apply()!
				if _ := edit.apply() {
					assert false
				}
			}
			pending.clear()
			continue
		}
		assert expected.event.starts_with('press-')
		name := expected.event[6..]
		if c.form && name != 'make' {
			p.pick(name, true)!
			continue
		}
		call := c.calls[calls]
		calls++
		if c.form {
			assert call.method == 'makeThing'
			edit := p.submit()!
			assert edit.change.disabled == call.args.input.disabled
			if _ := p.submit() {
				assert false
			}
			if _ := p.pick('images', false) {
				assert false
			}
			pending << edit
			continue
		}
		assert call.method == 'switchTool' && name == call.args.tool
		edit := p.start(name, call.args.on)!
		assert edit.change.name == name && edit.change.on == call.args.on
		if _ := p.start(name, !call.args.on) {
			assert false
		}
		assert p.view()!.rows.all(it.problem == '')
		if i + 1 < c.snapshots.len && c.snapshots[i + 1].rows.any(it.problem != '') {
			denied <- true
			if _ := edit.apply() {
				assert false
			}
			_ := <-denied
		} else if c.snapshots.any(it.event == 'release') {
			pending << edit
		} else {
			edit.apply()!
		}
	}
	assert calls == c.calls.len && pending.len == 0
	if c.form {
		assert target.read()!.present && target.read()!.disabled.len == 0
		assert source.read()!.disabled == ['manage']
		assert p.view()!.made
	}
	return frames
}

fn test_model_panel_against_original_browser_tests() ! {
	pin := json2.decode[PinnedPanels]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-model-panel.json').to_string())!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pin.cases.len == 4
	mut frames := []string{}
	for c in pin.cases { frames << panel_trial(c)! }
	assert frames.len == 17
	if os.getenv('HASHISH_MODEL_PANEL_FRAMES') == '1' { println(json2.encode(frames)) }
}

fn test_model_panel_ownership_retry_and_replacement() ! {
	root := os.join_path(os.temp_dir(), 'vroom-panel-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	denied := chan bool{cap: 1}
	scope := panel_test_scope('source')
	f := panel_family(root, scope, 'editor', denied)!
	f.make(['manage'], ToolLimits{})!
	viewer := panel_family(root, scope, 'viewer', denied)!
	for readonly in [viewer.model_settings(false)!, f.model_settings(true)!] {
		assert readonly.view()!.rows.all(it.disabled)
		if _ := readonly.start('manage', true) {
			assert false
		}
	}
	agent := panel_family(root, ToolScope{ ...scope, agent: true }, 'admin', denied)!
	if _ := agent.model_settings(false) {
		assert false
	}
	p := f.model_settings(false)!
	if _ := p.start('unknown', true) {
		assert false
	}
	old := p.start('manage', true)!
	assert old.cancel()
	retry := p.start('manage', true)!
	assert !old.cancel()
	if _ := old.apply() {
		assert false
	}
	retry.apply()!
	assert f.read()!.disabled.len == 0
	work := p.start('images', false)!
	p.close()
	if _ := p.view() {
		assert false
	}
	if _ := work.apply() {
		assert false
	}
	visible := f.model_settings(false)!
	edit := visible.start('images', false)!
	f.remove()!
	f.make([], ToolLimits{})!
	if _ := edit.apply() {
		assert false
	}
	if _ := visible.view() {
		assert false
	}
	assert f.read()!.disabled.len == 0
	t := panel_family(root, panel_test_scope('target'), 'editor', denied)!
	other := panel_family(root, ToolScope{ ...scope, principal: model.sha('other') }, 'editor', denied)!
	if _ := t.model_form(other, none) {
		assert false
	}
	if _ := t.model_form(f, ['guess']) {
		assert false
	}
	form := t.model_form(f, ['manage', 'images'])!
	assert !form.view()!.rows[2].checked
	submission := form.submit()!
	assert submission.cancel()
	assert form.view()!.problem == 'Refused'
	form.pick('images', true)!
	stale := form.submit()!
	t.make([], ToolLimits{})!
	t.remove()!
	if _ := stale.apply() {
		assert false
	}
	assert !t.read()!.present
}

fn test_panel_close_during_commit_rolls_back() ! {
	root := os.join_path(os.temp_dir(), 'vroom-panel-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	observed := chan bool{cap: 8}
	current := chan ModelPanel{cap: 1}
	f := tool_family(root, panel_test_scope('billing'), ToolHost{
		authorize: fn [observed, current] (q ToolCheck) ToolAccess {
			if q.action == 'switch' {
				observed <- true
				if observed.len == 4 && current.len > 0 {
					visit := <-current
					visit.close()
				}
			}
			return ToolAccess{ role: 'editor', live: true, approved: true }
		}
	})!
	f.make([], ToolLimits{})!
	panel := f.model_settings(false)!
	current <- panel
	edit := panel.start('images', false)!
	if _ := edit.apply() {
		assert false
	}
	assert observed.len == 4 && current.len == 0 && f.read()!.disabled.len == 0
}

struct ModelContractFixture {
	revision string
	tests    []string
	spec     ModelToolSpec
	cases    []ModelStoreCase
}

struct ModelStoreCase {
	title string
	steps []ModelStoreStep
}

struct ModelStoreStep {
	action   string
	input    []string
	role     string
	tick     string
	tool     string
	on       bool
	present  bool
	disabled []string
}

fn test_model_kind_and_store_against_original_servers() ! {
	pin := json2.decode[ModelContractFixture]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-model-contract.json').to_string())!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.tests.len == 3 && pin.cases.len == 4
	assert model_tool_spec() == pin.spec
	root := os.join_path(os.temp_dir(), 'vroom-model-store-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	denied := chan bool{cap: 1}
	mut count := 0
	for i, c in pin.cases {
		scope := panel_test_scope('row-' + i.str())
		editor := panel_family(root, scope, 'editor', denied)!
		for s in c.steps {
			person := if s.role == '' {
				editor
			} else {
				panel_family(root, ToolScope{ ...scope, principal: model.sha('person-' + s.role) }, s.role, denied)!
			}
			match s.action {
				'make' { person.make(s.input, ToolLimits{})! }
				'switch' {
					assert person.switch_tool(s.tool, s.on)!.disabled == s.disabled
				}
				'remove' { person.remove()! }
				'hidden' {
					assert s.tick == 'edit'
					assert person.model_settings(false)!.view()!.rows.all(it.disabled)
					if _ := person.switch_tool('images', true) {
						assert false
					}
				}
				'invalid' {
					if _ := person.switch_tool(s.tool, s.on) {
						assert false
					} else {
						assert err.msg() == tool_invalid
					}
				}
				'view' {
					assert s.tick == 'read' && person.read()!.disabled == s.disabled
				}
				'read' {
					assert person.read()!.present == s.present
				}
				else {
					assert false, c.title
				}
			}
			stored := editor.read()!
			assert stored.present == s.present && stored.disabled == s.disabled, c.title
			count++
		}
	}
	assert count == 15
}
