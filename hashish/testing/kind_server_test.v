module testing

import context
import hashish.internal.chord
import hashish.internal.model { field }
import json2
import os

fn sample_kind(source chord.LiveSource, events chan string) KindPlugin {
	return KindPlugin{
		plugin: Plugin{
			name: 'sample'
			worker: fn (rt Runtime) !WorkerFacet {
				if rt.session == 'failed' { return error('factory') }
				return WorkerFacet{sections:{'session':rt.session}, close:fn () ! {}}
			}
		}
		kind: MakeKind{name:'sample.note'}
		part: fn (worker Host, here KindWorkspace, refs []KindReference) ![]Tool {
			if refs.len == 0 { return []Tool{} }
			first := refs[0]
			if worker.isolated_sections()!['session'] != first.access.actor.id { return error('wrong worker') }
			return [Tool{
				name:'read'
				accept:fn (args json2.Any) bool { return args.as_map().len == 0 }
				execute:fn [here,first] (_ string, _ json2.Any) !json2.Any {
					if here.access(first.access.thing)! != first.access { return error('changed') }
					return {'text':json2.Any(first.member(1)!.str())}
				}
			}]
		}
		bind: fn [source,events] (access KindAccess) !KindBinding {
			id := access.actor.id
			editor := access.role in ['editor','admin']
			events <- 'open ' + id
			return KindBinding{
				method_ticks: {2:'write'}
				granted: if editor { ['write','read'] } else { ['read'] }
				object: ObjectBinding{
					members: {0:json2.Any(access.role)}
					followed: {1:source.signal()}
					methods: if editor { [2] } else { []int{} }
					live: fn () bool { return true }
					invoke: fn [source] (_ int, data json2.Any) !json2.Any {
						source.set(data)!
						return data
					}
					close: fn [events,id] () ! { events <- 'close ' + id }
				}
			}
		}
	}
}

fn new_kind(events chan string) !KindServer {
	source := chord.new_live_state().writable(json2.Any('initial'))!
	return kind_server(sample_kind(source,events), context.background(), [])!
}

fn test_kind_pi_hold_all_completes_cleanup_before_returning_a_later_refusal() ! {
	events := chan string{cap:64}
	s := new_kind(events)!
	defer { s.close() or {} }
	data := model.parse_json($embed_file('@VMODROOT/hashish/testing/testdata/pi-helpers.json').to_string())!.as_map()
	assert field(data,'holds').as_array().len == 5
	id := s.thing_in(s.pi)!
	mut actors := map[string]Actor{}
	for name in ['ada','lin','blocked'] {
		person := s.person(name,'')!
		actors[name] = Actor{kind:'person',id:person.person}
		if name == 'blocked' { s.role(s.pi,id,directory_party(person.person),'none')! }
	}
	for trace in field(data,'holds').as_array() {
		row := trace.as_map()
		principals := field(row,'people').as_array().map(actors[it.str()])
		if h := s.holders(principals,s.pi,id) {
			assert !field(row,'refused').bool()
			assert h.held.len == field(row,'followed').as_array().len
			assert events.len == h.held.len
			for r in h.held { assert r.member(1)!.str() == 'initial' }
			h.release()!
			h.release()!
			for r in h.held {
				if _ := r.member(1) { assert false }
			}
		} else {
			assert field(row,'refused').bool(),err.msg()
			assert err is PluginRefusal
		}
		for action in ['opened','closed'] {
			for name in field(row,action).as_array() {
				assert events.len > 0
				event := <-events
				assert event == (if action == 'opened' { 'open' } else { 'close' }) + ' ' + actors[name.str()].id
			}
		}
		assert events.len == 0 && s.state.leases.len == 0 && s.host.instance.issued.len == 0
	}
	assert s.count('chord.query.runs')! == 4
}

fn test_kind_live_reads_role_downgrade_revoke_and_reload() ! {
	events := chan string{cap:64}
	s := new_kind(events)!
	defer { s.close() or {} }
	ctx := context.background()
	first := s.things.service.directory or { return error('missing directory') }
	for _ in 0 .. 21 {
		store := s.host.things_store(ctx)!
		assert store.read('persons','{}',ctx)!.len == 1
		other := store.service.directory or { return error('missing directory') }
		assert first == other
	}
	ada := s.person('Ada','')!
	actor := Actor{kind:'person',id:ada.person}
	id := s.thing_in(s.pi,name:'Status')!
	party := directory_party(ada.person)
	assert s.granted(actor,s.pi,id)! == ['read','write']
	h := s.holders([actor,actor],s.pi,id)!
	assert h.held[0].access.actor.sign_in != h.held[1].access.actor.sign_in
	assert h.held[0].member(0)!.str() == 'editor'
	assert h.held[0].call(2,json2.Any('updated'))!.str() == 'updated'
	assert h.held[1].member(1)!.str() == 'updated'
	s.role(s.pi,id,party,'viewer')!
	if _ := h.held[0].call(2,json2.Any('hidden')) { assert false }
	h.release()!
	assert s.granted(actor,s.pi,id)! == ['read']
	expect_refused(fn [s,actor,id,party] () ! {
		s.holding(actor,s.pi,id,fn [s,id,party] (r KindReference) !json2.Any {
			assert r.member(0)!.str() == 'viewer'
			if _ := r.call(2,json2.Any('hidden')) { assert false }
			data := r.member(1)!
			s.role(s.pi,id,party,'none')!
			return data
		})!
	})!
	assert s.host.instance.issued.len == 0
	s.role(s.pi,id,party,none)!
	h2 := s.holders([actor],s.pi,id)!
	assert h2.held[0].member(1)!.str() == 'updated'
	s.reload()!
	if _ := h2.held[0].member(1) { assert false }
	assert s.host.instance.issued.len == 0
	h2.release()!
	assert s.granted(actor,s.pi,id)! == ['read','write']
	h3 := s.holders([actor],s.pi,id)!
	s.close()!
	assert !os.exists(s.host.runtime.dirs.root)
	if _ := h3.held[0].member(1) { assert false }
	h3.release()!
}

fn test_kind_worker_batch_order_depth_and_cleanup() ! {
	events := chan string{cap:64}
	s := new_kind(events)!
	defer { s.close() or {} }
	data := model.parse_json($embed_file('@VMODROOT/hashish/testing/testdata/pi-helpers.json').to_string())!.as_map()
	depths := field(data,'depths').as_array()
	assert depths.len == 3 && depths[2] is json2.Null
	at := s.workspace('alpha')!
	local := s.thing_in(at)!
	parent := s.thing_in(s.pi)!
	worker := s.worker('alpha')!
	assert s.worker('alpha')!.runtime.dirs.root == worker.runtime.dirs.root
	second := s.worker('beta')!
	assert second.runtime.dirs.root != worker.runtime.dirs.root
	if _ := s.worker('failed') { assert false }
	assert s.state.building.len == 0
	saved := chan Tool{cap:1}
	value := s.giving('alpha',at,[local,parent],fn [local,parent,depths,saved] (part []Tool, refs []KindReference) !json2.Any {
		assert tool_names(part) == ['read']
		assert refs.len == 2
		assert refs[0].access.thing == local && refs[0].access.depth == depths[0].int()
		assert refs[1].access.thing == parent && refs[1].access.depth == depths[1].int()
		saved <- part[0]
		return json2.Any(run_tool(part,'read',map[string]json2.Any{},context.background())!)
	})!
	assert value.str() == 'initial'
	old := <-saved
	if _ := run_tool([old],'read',map[string]json2.Any{},context.background()) { assert false }
	for id in ['missing',parent] {
		if id == parent {
			s.role(at,id,{'kind':json2.Any('agent'),'session':'alpha'},'none')!
		}
		expect_refused(fn [s,at,local,id] () ! {
			s.giving('alpha',at,[local,id],fn (_ []Tool, _ []KindReference) !json2.Any {
				return error('unauthorized callback')
			})!
		})!
	}
	if _ := s.giving('alpha',at,[local],fn (_ []Tool, _ []KindReference) !json2.Any {
		return error('callback')
	}) { assert false } else { assert err.msg() == 'callback' }
	assert s.state.leases.len == 0 && s.host.instance.issued.len == 0
	s.close()!
	assert !os.exists(worker.runtime.dirs.root) && !os.exists(second.runtime.dirs.root)
}

fn test_kind_failed_registration_removes_tree_and_disabled_recording_refuses_count() ! {
	paths := chan string{cap:1}
	start := Plugin{name:'beside',start:fn [paths] (rt Runtime) !Cleanup {
		paths <- rt.dirs.root
		return fn () ! {}
	}}
	source := chord.new_live_state().writable(json2.Any('initial'))!
	spec := sample_kind(source,chan string{cap:4})
	ctx := context.background()
	broken := KindPlugin{...spec, kind:MakeKind{name:'sample.note',at_least:'invalid'}}
	if _ := kind_server(broken,ctx,[start]) { assert false }
	assert paths.len == 1
	root := <-paths
	assert !os.exists(root)
	s := kind_server_on(spec,ctx,[],false)!
	defer { s.close() or {} }
	if _ := s.count('chord.query.runs') { assert false }
}

fn test_kind_failed_server_reload_keeps_the_previous_edition() ! {
	events := chan string{cap:64}
	reject := chan bool{cap:1}
	ctx := context.background()
	spec := sample_kind(chord.new_live_state().writable(json2.Any('before'))!,events)
	plugin := Plugin{
		...spec.plugin
		declarations: [Declaration{kind:.server_commands, items:[Item{key:'review',reference:'sample'}]}]
		server:fn [reject] (_ Runtime) !ServerFacet {
			if reject.len > 0 { return error('rejected') }
			return ServerFacet{
				command:fn (_ Actor, _ string, _ json2.Any) !json2.Any { return json2.null }
				close:fn () ! {}
			}
		}
	}
	s := kind_server(KindPlugin{...spec,plugin:plugin},ctx,[])!
	defer { s.close() or {} }
	id := s.thing_in(s.pi)!
	person := s.person('Ada','')!
	actor := Actor{kind:'person',id:person.person}
	h := s.holders([actor],s.pi,id)!
	defer { h.release() or {} }
	reject <- true
	s.reload() or {
		assert s.host.server_revision('sample')! == 1
		assert h.held[0].member(1)!.str() == 'before'
		_ := <-reject
		s.reload()!
		assert s.host.server_revision('sample')! == 2
		if _ := h.held[0].member(1) { assert false }
		assert s.granted(actor,s.pi,id)! == ['read','write']
		return
	}
	assert false
}

fn test_signed_kind_loses_write_until_policy_releases_after_reload() ! {
	ctx := context.background()
	server := new_kind(chan string{cap:64})!
	defer { server.close() or {} }
	t := server.things
	r := server.host.policy_snapshots(ctx)!
	seed := server.thing_in(server.pi)!
	other := server.thing_in(server.pi)!
	who := Actor{kind:'person',id:server.person('Ada','')!.person}
	kind := 'sample.note'
	initial := server.holders([who],server.pi,seed)!
	defer {initial.release() or {}}
	assert initial.held[0].call(2,json2.Any('before'))!.str() == 'before'
	t.install_policy_locks([PolicyRequest{kind,'admin',['on'],['write']}],ctx)!
	if _ := initial.held[0].call(2,json2.Any('lost')) {assert false}
	if _ := server.granted(who,server.pi,seed) {assert false}
	before := r.read(ctx)!.gates[kind]
	t.step_policy_lock(before,PolicyStep{action:.bind,seed:seed,values:'{"on":true}'},ctx)!
	bound := r.read(ctx)!.gates[kind]
	t.step_policy_lock(bound,PolicyStep{action:.read,values:'{"on":true}'},ctx)!
	old := r.read(ctx)!.locked[kind]
	assert old.registration != ''
	assert server.granted(who,server.pi,seed)! == ['read']
	if _ := server.granted(who,server.pi,other) {assert false}
	protected := server.holders([who],server.pi,seed)!
	defer {protected.release() or {}}
	if _ := protected.held[0].call(2,json2.Any('lost')) {assert false}
	assert protected.held[0].member(1)!.str() == 'before'
	server.reload()!
	new_gate := r.read(ctx)!.gates[kind]
	assert new_gate.registration != old.registration && new_gate.seed == seed
	assert !t.step_policy_lock(old,PolicyStep{action:.read},ctx)!.changed
	if _ := protected.held[0].member(1) {assert false}
	if _ := server.granted(who,server.pi,seed) {assert false}
	t.step_policy_lock(new_gate,PolicyStep{action:.read,values:'{"on":true}'},ctx)!
	assert server.granted(who,server.pi,seed)! == ['read']
	t.install_policy_locks([],ctx)!
	assert server.granted(who,server.pi,seed)! == ['read','write']
	assert server.granted(who,server.pi,other)! == ['read','write']
}
