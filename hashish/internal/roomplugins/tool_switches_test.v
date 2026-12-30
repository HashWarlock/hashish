module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand
import time

struct SwitchCases {
	revision string
	families []SwitchSuite
}

struct SwitchSuite {
	kind   string
	order  []string
	steps  []SwitchStep
	grants []SwitchRole
	guards []SwitchGuard
}

struct SwitchStep {
	action    string
	name      string
	on        bool
	disabled  []string
	lines     int
	bytes     int
	locked    bool
	cancelled bool
	refused   bool
	present   bool
	off       []string
	max_lines int
	max_bytes int
	tools     []string
	manage    bool
}

struct SwitchRole {
	agent bool
	role  string
	read  bool
	make  bool
	edit  bool
	use   bool
}

struct SwitchGuard {
	name     string
	scenario string
	allowed  bool
}

fn switch_scope(room string, kind string, agent bool) ToolScope {
	return ToolScope{model.sha(if agent { 'worker' } else { 'editor' }), 'billing', room, kind, 'here', agent}
}

fn switch_subject(root string, scope ToolScope, role string) !ToolFamily {
	return tool_family(root, scope, ToolHost{
		authorize: fn [role] (q ToolCheck) ToolAccess {
			return ToolAccess{ role: role, live: true, approved: true, nearest: q.scope.thing }
		}
	})!
}

fn (s SwitchStep) apply(root string, scope ToolScope) ! {
	// Let the mutation stage its row before revealing the lock or abort.
	ticks := chan bool{cap: 4}
	f := tool_family(root, scope, ToolHost{
		authorize: fn [s, ticks] (q ToolCheck) ToolAccess {
			ticks <- true
			return ToolAccess{
				role:      'editor'
				live:      true
				approved:  true
				cancelled: ticks.len == 3 && s.cancelled
				locked:    ticks.len == 3 && s.locked
			}
		}
	})!
	match s.action {
		'make' { f.make([], ToolLimits{})! }
		'set' { f.set(s.disabled, ToolLimits{})! }
		'switch' { f.switch_tool(s.name, s.on)! }
		'configure' {
			if s.lines > 0 && s.bytes > 0 {
				f.configure(ToolLimits{s.lines, s.bytes})!
			} else if s.lines > 0 {
				f.configure(ToolLimits{ max_lines: s.lines })!
			} else {
				f.configure(ToolLimits{ max_bytes: s.bytes })!
			}
		}
		'remove' { f.remove()! }
		'legacy' {
			mut db := storage.private_sqlite_writer(root, tool_database)!
			defer { db.close() }
			db.exec('BEGIN IMMEDIATE')!
			stmt := db.prepare('UPDATE agent_tools SET disabled=? WHERE scope=?')!
			defer { stmt.close() }
			stmt.insert_one([json2.encode(s.disabled), f.key], 'No row')!
			db.commit()!
			return
		}
		else { return error('Unknown fixture action') }
	}
	assert ticks.len == 3
}

fn verify_switch_grants(root string, room string, suite SwitchSuite) ! {
	for i, g in suite.grants {
		target := ToolScope{ ...switch_scope(room, suite.kind, g.agent), thing: 'role-' + i.str() }
		f := switch_subject(root, target, g.role)!
		editor := switch_subject(root, ToolScope{ ...target, agent: false }, 'editor')!
		if _ := f.make([], ToolLimits{}) {
			assert g.make
		} else {
			assert !g.make && err.msg() == tool_denied
			editor.make([], ToolLimits{})!
		}
		if _ := f.read() {
			assert g.read
		} else {
			assert !g.read
		}
		if _ := f.offer() {
			assert g.use
		} else {
			assert !g.use
		}
		if _ := f.switch_tool(suite.order[0], false) {
			assert g.edit
		} else {
			assert !g.edit
		}
		assert (suite.order[0] in editor.read()!.disabled) == g.edit
	}
}

fn verify_switch_guard(root string, room string, kind string, g SwitchGuard) ! {
	scope := switch_scope(room, kind, false)
	editor := switch_subject(root, scope, 'editor')!
	editor.set([], ToolLimits{})!
	waited := chan bool{cap: 1}
	scenario := g.scenario
	agent := tool_family(root, switch_scope(room, kind, true), ToolHost{
		authorize: fn [scenario, waited] (q ToolCheck) ToolAccess {
			base := ToolAccess{ role: 'viewer', live: true, approved: true, nearest: 'here' }
			if q.action != 'invoke' { return base }
			return ToolAccess{
				...base
				loading:  scenario in ['reload', 'lost'] && waited.len == 0
				live:     scenario !in ['failed', 'ended', 'denied', 'lost']
				approved: scenario != 'grant'
				nearest:  if scenario == 'nearer' {
					'other'
				} else if scenario == 'none' {
					''
				} else {
					'here'
				}
			}
		}
		settle:    fn [waited] (_ ToolCheck) ! { waited <- true }
	})!
	offer := agent.offer()!
	assert g.name in offer.tools()
	if scenario == 'switch' { editor.set(editor.switches().filter(it != 'manage'), ToolLimits{})! }
	if scenario == 'manage' { editor.switch_tool('manage', false)! }
	if _ := offer.check(g.name) {
		assert g.allowed
	} else {
		assert !g.allowed && err.msg() == tool_denied
	}
	assert waited.len == int(scenario in ['reload', 'lost'])
}

fn test_coding_and_model_switches_against_pi_stores_contracts_and_workers() ! {
	raw := os.read_file(os.join_path(os.dir(@FILE), 'testdata', 'pi-tool-switches.json'))!
	cases := json2.decode[SwitchCases](raw, strict: true)!
	assert cases.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert cases.families.map(it.kind) == [coding_family, model_family]
	root := os.join_path(os.temp_dir(), 'hs-switches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	for suite in cases.families {
		scope := switch_scope(room, suite.kind, false)
		agent := switch_subject(root, switch_scope(room, suite.kind, true), 'viewer')!
		assert agent.switches() == suite.order
		assert suite.grants.len == 10
		assert suite.steps.len == if suite.kind == coding_family { 48 } else { 18 }
		assert suite.guards.len == if suite.kind == coding_family { 44 } else { 33 }
		for step in suite.steps {
			mut refused := false
			step.apply(root, scope) or {
				assert err.msg() == tool_denied
				refused = true
			}
			assert refused == step.refused
			stored := switch_subject(root, scope, 'viewer')!.read()!
			assert stored == ToolSettings{step.present, step.off, step.max_lines, step.max_bytes, 0}
			if !step.present {
				if _ := agent.offer() {
					assert false
				}
				continue
			}
			offer := agent.offer()!
			assert offer.settings == stored
			assert offer.tools() == step.tools
			assert offer.manage == step.manage
			for name in step.tools {
				assert offer.check(name)! == stored
			}
		}
		verify_switch_grants(root, room, suite)!
		switch_subject(root, scope, 'editor')!.make([], ToolLimits{})!
		for guard in suite.guards { verify_switch_guard(root, room, suite.kind, guard)! }
	}
}

fn switch_writer(f ToolFamily, name string, gate chan bool, done chan bool) {
	_ := <-gate
	f.switch_tool(name, false) or {
		done <- false
		return
	}
	done <- true
}

fn test_switches_serialize_preserve_other_fields_and_reject_unknown_inputs() ! {
	root := os.join_path(os.temp_dir(), 'hs-switches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	scope := switch_scope(room, coding_family, false)
	f := switch_subject(root, scope, 'editor')!
	first := f.make([], ToolLimits{300, 8192})!
	for limits in [ToolLimits{99, 8192}, ToolLimits{100001, 8192}, ToolLimits{300, 4095},
		ToolLimits{300, 10485761}] {
		if _ := f.configure(limits) {
			assert false
		}
	}
	if _ := f.switch_tool('classifiers', false) {
		assert false
	}
	if _ := f.set(['read', 'retired'], ToolLimits{}) {
		assert false
	}
	if _ := f.make([], ToolLimits{}) {
		assert false
	}
	assert f.read()! == first
	gate := chan bool{cap: 5}
	done := chan bool{cap: 5}
	for name in f.switches() { spawn switch_writer(f, name, gate, done) }
	for _ in 0 .. 5 { gate <- true }
	for _ in 0 .. 5 {
		select {
			ok := <-done {
				assert ok
			}
			15 * time.second {
				return error('Timed out serializing tool writers')
			}
		}
	}
	assert f.read()! == ToolSettings{true, f.switches(), 300, 8192, 0}
	agent := switch_subject(root, switch_scope(room, coding_family, true), 'admin')!
	if _ := agent.switch_tool('manage', true) {
		assert false
	}
	if _ := agent.set([], ToolLimits{}) {
		assert false
	}
	f.switch_tool('manage', true)!
	agent.switch_tool('read', true)!
	assert agent.offer()!.tools() == ['read']
	for other in [ToolScope{ ...scope, room: rand.uuid_v4() },
		ToolScope{ ...scope, kind: model_family }, ToolScope{ ...scope, product: 'payments' },
		ToolScope{ ...scope, thing: 'other' }] {
		assert !switch_subject(root, other, 'viewer')!.read()!.present
	}
	models := switch_subject(root, ToolScope{ ...scope, kind: model_family }, 'editor')!
	if _ := models.make([], ToolLimits{ max_bytes: 0 }) {
		assert false
	}
	if _ := models.configure(ToolLimits{}) {
		assert false
	}
	path := storage.private_sqlite_path(root, tool_database)!
	raw := os.read_file(path)!
	assert !raw.contains(room) && !raw.contains(scope.principal) && !raw.contains(scope.product)
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
}

fn test_revocation_on_reload_and_invalid_persistent_data_fail_closed() ! {
	root := os.join_path(os.temp_dir(), 'hs-switches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	f := switch_subject(root, switch_scope(room, coding_family, false), 'editor')!
	f.make([], ToolLimits{})!
	waited := chan bool{cap: 1}
	agent := tool_family(root, switch_scope(room, coding_family, true), ToolHost{
		authorize: fn [waited] (q ToolCheck) ToolAccess {
			return ToolAccess{
				role:     'viewer'
				approved: q.name != 'bash'
				live:     true
				nearest:  'here'
				loading:  q.action == 'invoke' && waited.len == 0
			}
		}
		settle:    fn [f, waited] (_ ToolCheck) ! {
			f.switch_tool('read', false)!
			waited <- true
		}
	})!
	offer := agent.offer()!
	assert offer.tools() == ['read', 'write', 'edit']
	if _ := offer.check('read') {
		assert false
	}
	if _ := offer.check('bash') {
		assert false
	}
	if _ := offer.check('unlisted') {
		assert false
	}
	assert waited.len == 1
	mut db := storage.private_sqlite_writer(root, tool_database)!
	db.exec("UPDATE agent_tools SET disabled='[false]'")!
	db.close()
	if _ := f.read() {
		assert false
	}
	if _ := offer.check('edit') {
		assert false
	}
	if _ := f.set([], ToolLimits{}) {
		assert false
	}
}
