module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

fn sub_test_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-switches-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

@[heap]
struct SubPolicy {
mut:
	role       string = 'admin'
	nearest    string = 'here'
	main       bool   = true
	namespace  bool
	active     bool   = true
	approved   bool   = true
	loading    bool
	cancelled  bool
	locked     bool
	lock_after int
	reloads    int
}

fn (mut policy SubPolicy) family(root string, agent bool, id string) !ToolFamily {
	return tool_family(root, ToolScope{
		principal: model.sha(if agent { 'worker' } else { 'person' })
		product: 'billing'
		room: '38ab09a4-a3b4-4d2a-a345-2448f6884b40'
		kind: subagent_family
		thing: id
		agent: agent
	}, ToolHost{
		authorize: fn [mut policy] (c ToolCheck) ToolAccess {
			if c.action in ['make', 'switch'] && policy.lock_after > 0 {
				policy.lock_after--
				if policy.lock_after == 0 { policy.locked = true }
			}
			return ToolAccess{
				role: policy.role
				live: policy.active
				nearest: policy.nearest
				approved: policy.approved
				main: policy.main
				subagent_namespace: policy.namespace
				locked: policy.locked
				loading: policy.loading
				cancelled: policy.cancelled
			}
		}
		settle: fn [mut policy] (_ ToolCheck) ! {
			policy.reloads++
			policy.loading = false
		}
	})!
}

fn test_subagent_incarnation_and_committed_grants() ! {
	root := sub_test_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubPolicy{}
	f := p.family(root, false, 'here')!
	a := p.family(root, true, 'here')!
	f.make_subagents(SubagentInput{})!
	assert !f.subagent_stored()!.written
	issued := a.offer()!
	assert issued.tools() == sub_actions.map(sub_prefix + it)
	p.loading = true
	issued.check(sub_prefix + 'spawn')!
	assert p.reloads == 1
	p.loading = true
	p.cancelled = true
	if _ := issued.check(sub_prefix + 'list') { assert false }
	assert p.reloads == 1
	p.loading = false
	p.cancelled = false
	p.main = false
	assert a.offer()!.tools() == ['send', 'answer', 'list'].map(sub_prefix + it)
	for name in ['config', 'update', 'stop', 'spawn', 'make', 'switch'] {
		if _ := issued.check(sub_prefix + name) { assert false }
	}
	p.namespace = true
	p.role = 'editor'
	child := a.offer()!
	assert child.tools() == ['send', 'answer', 'list', 'config', 'make', 'switch'].map(sub_prefix + it)
	assert child.subagent_config(a)!.enabled
	if _ := child.subagent_switch('', false) { assert false }
	p.namespace = false
	p.role = 'admin'
	if _ := child.subagent_config(a) { assert false }
	p.main = true
	p.nearest = 'other'
	if _ := issued.check(sub_prefix + 'send') { assert false }
	p.nearest = 'here'
	p.active = false
	if _ := issued.check(sub_prefix + 'send') { assert false }
	p.active = true
	p.approved = false
	if _ := a.offer() { assert false }
	p.approved = true
	p.lock_after = 3
	if _ := issued.subagent_switch('subagent', false) { assert false }
	assert p.locked && f.subagent_settings()!.enabled && !f.subagent_stored()!.written
	assert f.subagent_panel(false)!.view()!.rows.all(it.disabled)
	p.locked = false
	assert issued.subagent_switch('manage', false)!.disabled == ['manage']
	if _ := issued.subagent_switch('manage', true) { assert false }
	if _ := a.switch_tool('manage', true) { assert false }
	if _ := issued.subagent_config(a) { assert false }
	issued.check(sub_prefix + 'list')!
	f.switch_tool('manage', true)!
	f.remove()!
	f.remove()!
	f.make_subagents(SubagentInput{enabled: true})!
	assert f.subagent_stored()!.written
	assert a.offer()!.binding() != issued.binding()
	if _ := issued.check(sub_prefix + 'list') { assert false }
	if _ := issued.subagent_switch('', false) { assert false }
}

fn test_subagent_overrides_remain_scoped_and_require_independent_grants() ! {
	root := sub_test_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubPolicy{}
	mut other := &SubPolicy{}
	f := p.family(root, false, 'here')!
	a := p.family(root, true, 'here')!
	target := other.family(root, true, 'next')!
	f.make_subagents(SubagentInput{enabled: false})!
	o := a.offer()!
	assert o.tools() == ['config', 'make', 'switch'].map(sub_prefix + it)
	other.role = 'editor'
	if _ := o.subagent_override(target, a, SubagentInput{}) { assert false }
	other.role = 'admin'
	p.role = 'viewer'
	assert !o.subagent_override(target, a, SubagentInput{})!.enabled
	assert !o.subagent_config(target)!.enabled
	assert !target.read()!.disabled.contains('manage')
	if _ := o.subagent_override(target, a, SubagentInput{}) { assert false }
	p.nearest = 'next'
	if _ := o.subagent_config(target) { assert false }
	p.nearest = 'here'
	if _ := o.subagent_switch('', true) { assert false }
	if _ := o.subagent_switch('set', true) { assert false }
	if _ := o.subagent_config(f) { assert false }
	for scope in [ToolScope{...a.scope, product: 'other'}, ToolScope{...a.scope, principal: model.sha('other')},
		ToolScope{...a.scope, room: '38ab09a4-a3b4-4d2a-a345-2448f6884b41'},
		ToolScope{...a.scope, kind: model_family}] {
		wrong := tool_family(root, scope, a.host)!
		if _ := o.subagent_override(wrong, a, SubagentInput{}) { assert false }
	}
	p.role = 'admin'
	here := p.family(root, false, 'local')!
	if _ := here.make_subagents(SubagentInput{disabled: ['enabled']}) { assert false }
	other.lock_after = 3
	if _ := o.subagent_override(other.family(root, true, 'local')!, a, SubagentInput{}) { assert false }
	assert other.locked && !here.read()!.present
}

fn test_subagent_pending_switches_retry_and_override() ! {
	root := sub_test_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubPolicy{}
	f := p.family(root, false, 'here')!
	f.make_subagents(SubagentInput{})!
	panel := f.subagent_panel(false)!
	first := panel.start('enabled', false)!
	assert panel.view()!.rows.map(it.disabled) == [true, false]
	second := panel.start('manage', false)!
	assert panel.view()!.rows.all(it.disabled)
	second.apply()!
	first.apply()!
	assert f.subagent_settings()! == SubagentSwitches{false, ['manage']}
	change := panel.start('manage', true)!
	p.locked = true
	if _ := change.apply() { assert false }
	p.locked = false
	assert panel.html()!.count('role="alert"') == 1
	panel.start('manage', true)!.apply()!
	assert panel.html()!.count('role="alert"') == 0
	target := p.family(root, false, 'new')!
	form := target.subagent_form(f, SubagentInput{disabled: ['manage']})!
	assert form.view()!.rows.all(!it.checked)
	form.pick('enabled', true)!
	making := form.submit()!
	assert form.view()!.rows.all(it.disabled)
	assert !target.read()!.present
	making.apply()!
	assert form.view()!.made
	assert target.subagent_settings()! == SubagentSwitches{true, ['manage']}
	assert !f.subagent_settings()!.enabled
	stale := panel.start('enabled', true)!
	f.remove()!
	f.make_subagents(SubagentInput{enabled: false})!
	if _ := stale.apply() { assert false }
	assert !f.subagent_settings()!.enabled
	panel.close()
	if _ := panel.html() { assert false }
}

fn test_subagent_corrupt_switches_cannot_enable_delegation() ! {
	root := sub_test_root()!
	defer { os.rmdir_all(root) or {} }
	mut p := &SubPolicy{}
	f := p.family(root, false, 'here')!
	f.make_subagents(SubagentInput{enabled: false})!
	o := p.family(root, true, 'here')!.offer()!
	for stmt in ["disabled='[\"retired\"]'", "disabled='[\"manage\",\"manage\"]'", "disabled='[\"enabled\"]', lines=0", "disabled='[]', lines=2"] {
		mut db := storage.private_sqlite_writer(root, tool_database)!
		db.exec('UPDATE agent_tools SET ' + stmt)!
		db.close()
		if _ := f.subagent_settings() { assert false }
		if _ := o.check(sub_prefix + 'config') { assert false }
	}
}

fn test_subagent_card_uses_only_complete_labels_and_never_the_task() {
	cut := subagent_card(sub_prefix + 'spawn', '{"name":"reviewer","task":"private...')
	assert (cut.name or { '' }) == 'reviewer'
	assert cut.verb == 'spawned' && cut.running == 'spawning'
	assert !cut.str().contains('reviewer')
	assert subagent_card(sub_prefix + 'spawn', '{"name":"part').name == none
	assert subagent_card(sub_prefix + 'send', '{"to":"a\\b"}').name == none
	assert subagent_card(sub_prefix + 'update', '{"name":"' + 'a'.repeat(201) + '"}').name == none
	assert subagent_card(sub_prefix + 'list', '{"name":"hidden"}').name == none
	assert subagent_card(sub_prefix + 'stop', json2.Any({
		'archive': json2.Any('true')
	})).verb == 'stoppedUnnamed'
	assert subagent_card('unrelated', '{"name":"ignored"}').name == none
}
