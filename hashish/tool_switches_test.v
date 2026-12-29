module hashish

import hashish.internal.model
import json2
import os
import rand

fn switch_family(root string, room string, agent bool) !VroomToolFamily {
	return vroom_tool_family(root, VroomToolScope{
		principal: model.sha(if agent { 'test-agent' } else { 'test-editor' })
		product:   'billing'
		room:      room
		kind:      vroom_coding_tools
		thing:     'workspace'
		agent:     agent
	}, fn (q VroomToolCheck) VroomToolAccess {
		return VroomToolAccess{
			live:     true
			approved: true
			nearest:  q.scope.thing
			role:     if q.scope.agent {
				'viewer'
			} else {
				'editor'
			}
		}
	}, none)!
}

fn switch_reader(family VroomToolFamily, calls chan int) !VroomTurnTool {
	return bind_vroom_turn_tool(family.offer()!, VroomToolHandler{
		name:        'read'
		version:     1
		replay_safe: true
		accept:      fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute:     fn [calls] (_ string, _ json2.Any, limits VroomToolSettings) !json2.Any {
			calls <- limits.max_lines
			return {
				'text': json2.Any('Approved')
			}
		}
	})!
}

fn test_switch_revocation_stops_a_queued_tool_after_reopen_and_rechecks_on_retry() ! {
	root := os.join_path(os.temp_dir(), 'vroom-switch-call-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := switch_family(root, room, false)!
	agent := switch_family(root, room, true)!
	editor.make([], VroomToolChange{})!
	calls := chan int{cap: 4}
	shown := chan string{cap: 4}
	host := VroomTurnHost{
		model:     'local'
		version:   1
		authorize: fn (kind string, name string) bool {
			return (kind == 'model' && name == 'local') || (kind == 'tool' && name == 'read')
		}
		generate:  fn [shown] (request json2.Any) !json2.Any {
			tools := request.as_map()['tools']!.as_array()
			shown <- tools.map(it.str()).join(',')
			if request.as_map()['messages']!.as_array().len == 1 {
				return model.parse_json('{"calls":[{"id":"one","name":"read","arguments":{}}]}')!
			}
			return {
				'answer': json2.Any('Ready')
			}
		}
	}
	first := switch_reader(agent, calls)!
	session := open_vroom_turns(root, 'review', 'create', 'demo', host, [first])!
	defer { session.close() }
	session.submit('request', 'Review', 'reject')!
	session.step()!
	assert shown.len == 1
	visible := <-shown
	assert visible == 'read'
	session.close()
	// Rebuild handles from the same private store before revoking read.
	restored := switch_reader(switch_family(root, room, true)!, calls)!
	assert restored.binding == first.binding
	editor.switch_tool('read', false)!
	resumed := open_vroom_turns(root, 'review', 'write', 'demo', host, [restored])!
	defer { resumed.close() }
	if _ := resumed.step() {
		assert false
	}
	assert calls.len == 0
	editor.configure(VroomToolChange{ max_lines: 450 })!
	editor.switch_tool('read', true)!
	resumed.step()!
	assert calls.len == 1
	lines := <-calls
	assert lines == 450
	editor.switch_tool('read', false)!
	resumed.step()!
	assert shown.len == 1
	hidden := <-shown
	assert hidden == ''
	resumed.answer('request')!
	resumed.close()
	// The same name and version from a replacement must not authenticate
	// the old manifest. An unrelated room cannot supply it either.
	editor.remove()!
	editor.make([], VroomToolChange{})!
	replacement := switch_reader(agent, calls)!
	assert replacement.binding != first.binding
	if other := open_vroom_turns(root, 'review', 'write', 'demo', host, [replacement]) {
		other.close()
		assert false
	}
	if _ := first.execute('one', json2.Any(map[string]json2.Any{})) {
		assert false
	}
	assert calls.len == 0
}

fn test_model_settings_and_override_on_public_host() ! {
	root := os.join_path(os.temp_dir(), 'public-model-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	contract := vroom_model_tool_spec()
	assert contract.name == vroom_model_tools && contract.create.people == 'editor'
	scope := VroomToolScope{
		principal: model.sha('editor')
		product: 'billing'
		room: rand.uuid_v4()
		kind: vroom_model_tools
		thing: 'source'
	}
	check := fn (_ VroomToolCheck) VroomToolAccess {
		return VroomToolAccess{role:'editor', live:true, approved:true}
	}
	parent := vroom_tool_family(root,scope,check,none)!
	parent.make(['manage'],VroomToolChange{})!
	target := vroom_tool_family(root,VroomToolScope{...scope,thing:'other'},check,none)!
	draft := vroom_model_form(target,parent,none)!
	assert !draft.view()!.rows[2].checked
	draft.pick('images',false)!
	draft.submit()!.apply()!
	draft.close()
	screen := vroom_model_settings(target,false)!
	defer { screen.close() }
	assert screen.html()!.count('role="switch"') == 3
	edit := screen.start('manage',true)!
	assert screen.view()!.busy
	assert edit.apply()!.disabled == ['images']
	assert parent.read()!.disabled == ['manage']
}
