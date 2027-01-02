module roomplugins

import hashish.internal.model { field, str_field }
import json2
import os
import rand
import strings

fn docs_reference() !map[string]json2.Any {
	data := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-docs-tools.json').to_string())!.as_map()
	assert str_field(data,'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn docs_test_family(root string, room string, id string, role string, agent bool) !ToolFamily {
	scope := ToolScope{model.sha(if agent { 'worker' } else { 'owner' }),'billing',room,docs_family,id,agent}
	return tool_family(root,scope,ToolHost{
		authorize:fn [role] (check ToolCheck) ToolAccess {
			return ToolAccess{live:true,approved:true,role:role,nearest:check.scope.thing}
		}
	})!
}

fn docs_fixture(work bool, stop chan bool) !GuideSource {
	data := docs_reference()!
	text := str_field(data,'sample')
	headings := json2.decode[[]GuideHeading](model.encode(field(data,'headings')))!
	file := GuideFile{doc:'pi:guide',title:'Guide',summary:'Play.',bytes:text.len,whole:false,path:'/work/guide.md'}
	return GuideSource{
		access:fn [work,stop] (_ ToolScope) GuideAccess {
			return GuideAccess{live:true,work:work && stop.len == 0,revision:i64(stop.len)}
		}
		list:fn [file] (_ ToolScope,_ string,_ GuideLive) !GuideIndex {
			return GuideIndex{base:[file],root:{'root':'/work','secret':'unused'}}
		}
		find:fn [file] (_ ToolScope,id string,_ GuideLive) !GuideFile {
			if file.doc != id { return error('hidden') }
			return file
		}
		read:fn [text,headings] (_ ToolScope,_ GuideFile,_ GuideLive) !GuideContent {
			return GuideContent{text:text,headings:headings}
		}
	}
}

fn docs_running() bool { return true }

fn test_docs_live_worker_uses_the_pinned_switch_order_and_guards() ! {
	reference := docs_reference()!
	root := os.join_path(os.temp_dir(),'vroom-doc-switch-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := docs_test_family(root,room,'base','editor',false)!
	viewer := docs_test_family(root,room,'base','viewer',true)!
	admin := docs_test_family(root,room,'base','admin',true)!
	if _ := editor.offer() { assert false }
	editor.make([],ToolLimits{})!
	assert viewer.switches() == model.string_list(reference,'orders')
	offers := field(reference,'offers').as_array()
	assert offers.len == 8
	for item in offers {
		entry := item.as_map()
		disabled := model.string_list(entry,'disabled')
		editor.set(disabled,ToolLimits{})!
		given := viewer.offer()!
		assert given.tools().filter(it in [docs_list,docs_read]) == model.string_list(entry,'tools')
		assert given.manage == field(entry,'manage').bool()
		if given.manage {
			assert given.docs_config()!.disabled == disabled
			assert given.tools().filter(it !in [docs_list,docs_read]).len == 3
		} else {
			if _ := given.docs_config() { assert false }
			assert given.tools().all(it in [docs_list,docs_read])
		}
	}
	editor.set([],ToolLimits{})!
	state := chan string{cap:1}
	transition := tool_family(root,viewer.scope,ToolHost{
		authorize:fn [state] (q ToolCheck) ToolAccess {
			if state.len == 0 { return ToolAccess{role:'viewer',live:true,approved:true,nearest:q.scope.thing} }
			mode := <-state
			state <- mode
			return ToolAccess{role:'viewer',live:mode != 'stale',approved:mode != 'denied',
				loading:mode == 'loading',nearest:if mode in ['overridden','gone'] { 'other' } else { q.scope.thing }}
		}
		settle:fn [state] (_ ToolCheck) ! { _ := <-state }
	})!
	assert field(reference,'guarded').as_array().len == 7
	for guard in field(reference,'guarded').as_array() {
		row := guard.as_map()
		mode := str_field(row,'mode')
		editor.switch_tool('read',true)!
		check := transition.offer()!
		if mode == 'disabled' { editor.switch_tool('read',false)! }
		state <- mode
		mut ok := true
		check.check(docs_read) or { ok = false }
		assert ok == field(row,'ok').bool(),mode
		if state.len > 0 { _ := <-state }
	}
	editor.set([],ToolLimits{})!
	low := viewer.offer()!
	if _ := low.docs_switch('read',false) { assert false }
	higher := admin.offer()!
	child := docs_test_family(root,room,'child','admin',true)!
	if _ := child.make([],ToolLimits{}) { assert false }
	restricted := docs_test_family(root,room,'child','viewer',true)!
	if _ := low.docs_override(restricted,['read']) { assert false }
	// The target host also checks the agent's independent Admin role.
	higher.docs_override(child,['read'])!
	assert child.offer()!.tools().filter(it in [docs_list,docs_read]) == [docs_list]
	other := docs_test_family(root,rand.uuid_v4(),'child','admin',true)!
	if _ := higher.docs_override(other,[]) { assert false }
	higher.docs_switch('manage',false)!
	if _ := higher.docs_config() { assert false }
	if _ := higher.docs_switch('manage',true) { assert false }
	editor.switch_tool('manage',true)!
	editor.remove()!
	editor.make([],ToolLimits{})!
	if _ := higher.docs_config() { assert false }
	assert admin.offer()!.docs_config()!.disabled.len == 0
}

fn test_docs_list_and_sections_recheck_work_and_source_revision() ! {
	root := os.join_path(os.temp_dir(),'vroom-doc-read-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := docs_test_family(root,room,'base','editor',false)!
	editor.make([],ToolLimits{})!
	offer := docs_test_family(root,room,'base','viewer',true)!.offer()!
	stop := chan bool{cap:1}
	plain := docs_fixture(false,stop)!
	full := docs_fixture(true,stop)!
	pi := docs_reference()!
	listed := offer.list_docs(plain,'',docs_running)!
	assert model.digest(listed) == model.digest(field(pi,'listing')),model.encode(listed)
	expanded := offer.list_docs(full,'',docs_running)!.as_map()
	assert field(expanded,'root').as_map().len == 1
	assert str_field(field(expanded,'base').as_array()[0].as_map(),'path') == '/work/guide.md'
	assert field(pi,'reads').as_array().len == 20
	for test in field(pi,'reads').as_array() {
		item := test.as_map()
		args := field(item,'args')
		want := field(item,'answer')
		source := if field(item,'work').bool() { full } else { plain }
		mut raw := args.as_map().clone()
		raw['doc'] = 'pi:guide'
		_, binding := offer.docs_bound(source,docs_read,docs_running)!
		if got := offer.docs_call(source,docs_read,binding,raw,docs_running) {
			assert want !is json2.Null && model.digest(got) == model.digest(want),model.encode(got)
		} else {
			assert want is json2.Null,model.encode(test)
		}
	}
	for id in ['/tmp/note','pi:../secrets','pi:guide/extra','pi:Guide'] {
		if _ := offer.read_doc(full,GuideRequest{doc:id},docs_running) { assert false }
	}
	if _ := offer.list_docs(plain,'',fn () bool { return false }) { assert false }
	revoked := GuideSource{...full,read:fn [stop] (_ ToolScope,_ GuideFile,_ GuideLive) !GuideContent {
		stop <- true
		return GuideContent{text:'sensitive'}
	}}
	if _ := offer.read_doc(revoked,GuideRequest{doc:'pi:guide',section:'h0'},docs_running) { assert false }
	assert stop.len == 1
	mixed := GuideSource{...plain,list:fn (_ ToolScope,_ string,_ GuideLive) !GuideIndex {
		return GuideIndex{plugins:[
			GuidePlugin{plugin:'test.second',folder:'/private',docs:[GuideFile{doc:'test.second:t',path:'/private/t'}]},
			GuidePlugin{plugin:'test.first',folder:'/private',docs:[GuideFile{doc:'test.first:guide'},GuideFile{doc:'test.first'}]},
			GuidePlugin{plugin:'another',folder:'/private'}
		]}
	}}
	visible := offer.list_docs(mixed,'test.',docs_running)!
	assert !model.encode(visible).contains('/private')
	rows := field(visible.as_map(),'plugins').as_array()
	assert rows.map(str_field(it.as_map(),'plugin')) == ['test.first','test.second']
	assert field(rows[0].as_map(),'docs').as_array().map(str_field(it.as_map(),'doc')) == ['test.first','test.first:guide']
	nearby := GuideSource{...plain,find:fn (_ ToolScope,id string,_ GuideLive) !GuideFile {
		if id !in ['pi:recipes','pi.docs','test.docs-probe:guide','test.docs-probe'] {
			return error('private lookup error')
		}
		return GuideFile{doc:id,path:'/private'}
	}}
	assert field(pi,'close').as_array().len == 8
	for choice in field(pi,'close').as_array() {
		word := str_field(choice.as_map(),'doc')
		want := str_field(choice.as_map(),'expected')
		if _ := offer.read_doc(nearby,GuideRequest{doc:word},docs_running) {
			assert false
		} else {
			assert !err.msg().contains('private')
			assert err.msg().contains('did you mean') == (want != ''),word
			if want != '' { assert err.msg().contains('"' + want + '"') }
		}
	}
}

fn test_docs_identity_and_cold_worker_do_not_reveal_other_scopes() ! {
	pi := docs_reference()!
	assert field(pi,'cases').as_array().len == 4 && field(pi,'sections').as_array().len == 8
	root := os.join_path(os.temp_dir(),'vroom-doc-prompt-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := docs_test_family(root,room,'base','editor',false)!
	editor.make([],ToolLimits{})!
	worker := docs_test_family(root,room,'base','viewer',true)!
	stop := chan bool{cap:1}
	for entry in field(pi,'sections').as_array() {
		item := entry.as_map()
		editor.switch_tool('read',field(item,'read').bool())!
		offer := worker.offer()!
		source := docs_fixture(field(item,'work').bool(),stop)!
		prompt := GuidePrompt{code_mode:field(item,'codeMode').bool(),ready:true,location:'/package'}
		got := offer.docs_identity(source,prompt)!
		assert got.text.contains('pi__docs__tools') == field(item,'docs').bool()
		assert got.text.contains('/package') == field(item,'paths').bool()
		cold := offer.docs_identity(source,GuidePrompt{...prompt,ready:false,previous:got})!
		assert cold.text == got.text
	}
	offer := worker.offer()!
	source := docs_fixture(true,stop)!
	last := offer.docs_identity(source,GuidePrompt{code_mode:true,ready:true,location:'/private'})!
	stop <- true
	after := offer.docs_identity(source,GuidePrompt{code_mode:true,previous:last})!
	assert !after.text.contains('/private')
}

fn test_docs_worker_keeps_all_5001_headings_in_order_on_exact_pi_pages() ! {
	pi := docs_reference()!
	mut text := strings.new_builder(190000)
	text.write_string('# Headings\n\n')
	mut headings := [GuideHeading{'h1',1,'Headings',0}]
	for i in 1 .. 5001 {
		title := 'Heading number ' + i.str()
		headings << GuideHeading{'h' + (i+1).str(),2,title,text.len}
		text.write_string('## ' + title + '\n\nText.\n')
		if i != 5000 { text.write_string('\n') }
	}
	guide := guide_index(text.str(),headings,true)!
	counts := field(pi,'pages').as_array()
	mut seen := 0
	assert counts.len == 13
	for index, count in counts {
		page := guide.page('test.docs-outline:headings','Headings',index+1)!
		assert field(page,'pages').int() == counts.len
		assert prompt_units(model.encode(page)) <= 30000
		items := field(page,'headings').as_array()
		assert items.len == count.int()
		for item in items {
			seen++
			assert str_field(item.as_map(),'key') == 'h'+seen.str()
		}
	}
	assert seen == 5001
	if _ := guide.page('test.docs-outline:headings','Headings',14) { assert false }
}

fn test_docs_panel_pending_refused_retry_and_inherited_form() ! {
	root := os.join_path(os.temp_dir(),'vroom-doc-panel-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	editor := docs_test_family(root,room,'base','editor',false)!
	editor.make([],ToolLimits{})!
	page := editor.docs_panel(false)!
	defer { page.close() }
	assert page.view()!.rows.map(it.label) == ['List docs and summaries','Read docs and sections','Agents pick their own tools']
	assert page.html()!.count('role="switch"') == 3
	edit := page.start('list',false)!
	assert page.view()!.rows.map(it.disabled) == [true,false,false]
	assert page.view()!.rows[0].checked
	page.start('read',false)!.apply()!
	assert edit.cancel()
	assert page.view()!.rows.map(it.checked) == [true,false,true]
	assert page.html()!.contains('role="alert"')
	override := docs_test_family(root,room,'next','editor',false)!
	form := override.docs_form(editor)!
	defer { form.close() }
	assert form.view()!.rows.map(it.checked) == [true,false,true]
	form.pick('list',false)!
	assert !override.read()!.present
	form.submit()!.apply()!
	assert override.read()!.disabled == ['list','read']
	page.start('list',false)!.apply()!
	assert !page.html()!.contains('role="alert"')
	page.start('manage',false)!.apply()!
	assert editor.read()!.disabled == ['list','read','manage']
	reader := docs_test_family(root,room,'base','viewer',false)!.docs_panel(false)!
	defer { reader.close() }
	assert reader.view()!.rows.all(it.disabled)
	if _ := reader.start('read',true) { assert false }
	for value in [json2.Any(true),json2.Any('1'),json2.Any(1.5),json2.Any(0),json2.Any(-1),json2.Any(i64(2147483648))] {
		assert !docs_accept(docs_read,{'doc':json2.Any('pi:guide'),'part':value})
	}
	assert docs_accept(docs_read,model.parse_json('{"doc":"pi:guide","part":1}')!)
}
