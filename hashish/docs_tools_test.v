module hashish

import hashish.internal.model
import json2
import os
import rand

fn test_docs_script_keeps_one_receipt_and_rejects_cached_result_on_authority_change() ! {
	root := os.join_path(os.temp_dir(),'vroom-guides-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	user := model.sha('operator')
	worker := model.sha('worker')
	grant := fn (q VroomToolCheck) VroomToolAccess {
		return VroomToolAccess{role:if q.scope.agent { 'viewer' } else { 'editor' },
			live:true,approved:true,nearest:q.scope.thing}
	}
	scope := VroomToolScope{principal:user,product:'dispatch',room:room,kind:vroom_docs_tools,thing:'desk'}
	editor := vroom_tool_family(root,scope,grant,none)!
	editor.make([],VroomToolChange{})!
	worker_scope := VroomToolScope{...scope,agent:true,principal:worker}
	agent := vroom_tool_family(root,worker_scope,grant,none)!
	calls := chan bool{cap:8}
	changed := chan bool{cap:1}
	source := VroomGuideSource{
		access:fn [changed] (_ VroomToolScope) VroomGuideAccess {
			return VroomGuideAccess{live:true,revision:i64(changed.len)}
		}
		list:fn (_ VroomToolScope,_ string,_ fn () bool) !VroomGuideIndex {
			return VroomGuideIndex{base:[VroomGuideFile{doc:'pi:guide',title:'Release',bytes:18}]}
		}
		find:fn (_ VroomToolScope,id string,_ fn () bool) !VroomGuideFile {
			if id != 'pi:guide' { return error('unknown') }
			return VroomGuideFile{doc:id,title:'Release'}
		}
		read:fn [calls] (_ VroomToolScope,_ VroomGuideFile,_ fn () bool) !VroomGuideContent {
			calls <- true
			return VroomGuideContent{text:'A release requires review.'}
		}
	}
	offer := agent.offer()!
	pi := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-docs-tools.json').to_string())!.as_map()
	queries := model.string_list(pi,'queries')
	assert queries.len == 3
	for query in queries {
		assert vroom_docs_list in vroom_docs_search(offer,source,query,2,fn () bool { return true })!
	}
	panel := vroom_docs_settings(editor,false)!
	assert panel.html()!.contains('Read docs and sections')
	panel.close()
	settings := vroom_tool_settings_page([editor], false, fn () i64 { return 1 })!
	assert settings.html()!.contains('value="docs.manage.off"')
	settings.start('docs.manage.off')!.apply()!
	assert editor.read()!.disabled == ['manage']
	settings.start('docs.manage.on')!.apply()!
	settings.close()
	if _ := settings.html() { assert false }
	prompt := vroom_docs_identity(offer,source,VroomGuidePrompt{code_mode:true,ready:true,location:'/hidden'})!
	assert prompt.text.contains('pi__docs__tools') && !prompt.text.contains('/hidden')
	tools := bind_vroom_docs_tools(offer,source,fn () bool { return true })!
	assert tools.map(it.name) == [vroom_docs_list,vroom_docs_read]
	visible := tools[1].available or { return error('missing permission') }
	assert !visible(user,'dispatch',room)
	assert !visible(worker,'another',room)
	assert !visible(worker,'dispatch',rand.uuid_v4())
	assert visible(worker,'dispatch',room)
	assert !tools[1].accept({'doc':json2.Any('pi:guide'),'page':'1'})
	assert !tools[1].accept({'doc':json2.Any('pi:guide'),'page':1})
	assert !tools[1].accept({'doc':json2.Any('pi:guide'),'path':'/etc'})
	store := os.join_path(root,'journal')
	os.mkdir(store,mode:0o700)!
	host := VroomCodeHost{principal:worker,product:'dispatch',room:room,
		authorize:fn (_ string,_ string) bool { return true }}
	run := open_vroom_code(store,'guides','create','test',host,tools)!
	defer { run.close() }
	run.submit('review','codemode',{'code':json2.Any('return await tools.pi__docs__tools__read({doc:"pi:guide"});')})!
	got := run.run()!.as_map()
	assert got['status']!.str() == 'completed'
	assert got['result']!.as_map()['text']!.str() == 'A release requires review.'
	assert calls.len == 1
	run.close()
	reopened := open_vroom_code(store,'guides','write','test',host,tools)!
	defer { reopened.close() }
	assert reopened.run()!.as_map()['status']!.str() == 'completed' && calls.len == 1
	editor.switch_tool('read',false)!
	if _ := vroom_docs_search(offer,source,'documentation',2,fn () bool { return true }) { assert false }
	assert vroom_docs_search(agent.offer()!,source,'documentation',2,fn () bool { return true })! == [vroom_docs_list]
	if _ := reopened.run() { assert false }
	editor.switch_tool('read',true)!
	changed <- true
	assert !visible(worker,'dispatch',room)
	if _ := reopened.run() { assert false }
	assert calls.len == 1
}
