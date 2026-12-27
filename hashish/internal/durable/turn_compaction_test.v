module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import rand
import time

fn summary_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-summary-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn summary_base() TurnCompaction {
	return TurnCompaction{
		provider: 'ext.model-test'
		model_id: 'demo'
		version: 1
		keep: 1
		reserve: 30
		background: 70
		invoke: fn (_ string) !string { return error('Unexpected provider request') }
	}
}

fn summary_host(cfg TurnCompaction) TurnHost {
	return TurnHost{
		model: 'local'
		version: 1
		authorize: fn (_ string, _ string) bool { return true }
		generate: fn (_ json2.Any) !json2.Any { return {'answer': json2.Any('Checked')} }
		compaction: cfg
	}
}

fn summary_tool() TurnTool {
	return TurnTool{
		name: 'review'
		version: 1
		replay_safe: true
		handoff: true
		accept: fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute: fn (_ string, _ json2.Any) !json2.Any {
			return {'text': json2.Any('Ready'), 'handoff': 'Next product'}
		}
	}
}

fn summary_hook(name string, value string, called chan string) TurnSummaryHook {
	return TurnSummaryHook{
		name: name
		version: 1
		decide: fn [name, value, called] (input json2.Any) !json2.Any {
			called <- name
			if field(input.as_map(),'messages').as_array().len < 1 { return error('Missing context') }
			match value {
				'error' { return error('Private hook failure') }
				'pass' { return json2.null }
				'take' { return {'kind':json2.Any('summary'),'summary':'Hook'} }
				else { return {'kind':json2.Any('decline')} }
			}
		}
	}
}

fn summary_trace(actual chan string, expected json2.Any) {
	assert actual.len == expected.as_array().len
	for item in expected.as_array() {
		name := <-actual
		assert name == item.str()
	}
}

fn summary_event_for(q TurnSummary, value json2.Any) json2.Any {
	return {'requestId': json2.Any(q.request), 'at':123, 'result':value}
}

fn summary_case(row map[string]json2.Any) ! {
	flow := str_field(row,'flow')
	automatic := flow in ['background','blocking']
	called := chan string{cap: 8}
	reported := chan string{cap: 8}
	mut hooks := []TurnSummaryHook{}
	for i, action in field(row,'decisions').as_array() {
		hooks << summary_hook('h'+i.str(),action.str(),called)
	}
	cfg := TurnCompaction{...summary_base(), before:hooks,
		context_window: if flow == 'blocking' { 30 } else { 100 }
		report: fn [reported] (name string) { reported <- name }
	}
	host := summary_host(cfg)
	b := turn_bind(host,[summary_tool()])!
	mut s := TurnState{queue:inbox_snapshot(1,[])!}
	s = b.reduce(s,'submit',{'requestId':json2.Any('r'),'content':'Review','mode':'reject'})!.state
	s = b.reduce(s,'model',b.dispatch(s)!)!.state
	if flow !in ['idle','reset'] {
		s = b.reduce(s,'submit',{'requestId':json2.Any('next'),'content':'Next','mode':'reject'})!.state
	}
	s = b.reduce(s,'compact',{'requestId':json2.Any(rand.uuid_v4()),'focus':'',
		'reason':if automatic { 'threshold' } else { 'manual' }})!.state
	q := s.summary
	assert q.plan.first_kept == field(row,'firstKept').i64()
	assert q.background() == field(row,'background').bool()
	assert (q.owner > 0) == field(row,'blocking').bool()
	result := cfg.decide(b,q)!
	summary_trace(called,field(row,'called'))
	summary_trace(reported,field(row,'reported'))
	if flow == 'reset' { s = b.reduce(s,'reset','Changed')!.state }
	s = b.reduce(s,'summary',summary_event_for(q,result))!.state
	assert int(s.summary.phase == 'summarize') == field(row,'requests').int()
	if s.summary.phase == 'summarize' {
		reply := summary_event_for(q,{'kind':json2.Any('answer'),'text':'Model','inputTokens':11,'outputTokens':2})
		s = b.reduce(s,'summary',reply)!.state
		if _ := b.reduce(s,'summary',reply) { assert false }
	}
	assert s.summary.phase == str_field(row,'before')
	if flow == 'handoff' {
		s = b.reduce(s,'model',parse_json('{"calls":[{"name":"review","id":"one","arguments":{}}]}')!)!.state
		s = b.reduce(s,'tools',b.dispatch(s)!)!.state
	} else if s.run > 0 {
		s = b.reduce(s,'model',b.dispatch(s)!)!.state
	}
	assert s.summary.phase == str_field(row,'after')
	assert s.finished.len == 1
	assert s.charged == field(row,'requests').int()
	assert s.usage.input == field(row,'input').i64()
	assert s.usage.output == field(row,'output').i64()
	markers := s.entries.filter(str_field(it.as_map(),'kind') == 'pi.compaction')
	if str_field(row,'text') == '' {
		assert markers.len == 0 && s.summary.entry == 0
	} else {
		assert markers.len == 1 && s.summary.entry > 0
		assert field(s.entries[1].as_map(),'id').i64() == q.plan.first_kept
		assert str_field(field(s.messages[0].as_map(),'content').as_array()[0].as_map(),'text') == str_field(row,'text')
	}
}

fn test_summary_hooks_and_placement_match_pinned_pi() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-summary-hooks.json').to_string())!.as_map()
	assert str_field(data,'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(data,'cases').as_array()
	assert cases.len == 30
	for item in cases { summary_case(item.as_map())! }
}

fn summary_receive(events chan string) !string {
	select {
		result := <-events { return result }
		10 * time.second { return error('Timed out waiting for turn or summary') }
	}
	return error('Interrupted')
}

fn summary_worker(s TurnSession, compact bool, done chan string) {
	if compact {
		row := s.step_summary() or {
			done <- 'discarded'
			return
		}
		done <- str_field(row.as_map(),'phase')
	} else {
		s.step() or {
			done <- 'discarded'
			return
		}
		done <- 'published'
	}
}

fn summary_phase(view json2.Any) string {
	return str_field(field(view.as_map(),'summary').as_map(),'phase')
}

// Both callbacks must actually enter. Hold both while the run is aborted,
// then allow the conversation's independently owned summary to publish.
fn test_summary_and_foreground_can_overlap_and_stop_independently() ! {
	root := summary_root()!
	defer { os.rmdir_all(root) or {} }
	for stop in ['run','summary','close'] {
		entered := chan string{cap: 2}
		foreground := chan string{cap: 1}
		background := chan string{cap: 1}
		done := chan string{cap: 2}
		cfg := TurnCompaction{...summary_base(),context_window:100,
			before:[TurnSummaryHook{
				name:'review'
				version:1
				decide:fn [entered,background] (selection json2.Any) !json2.Any {
					entered <- 'summary'
					summary_receive(background)!
					return {'kind':json2.Any('summary'),'summary':'Review saved'}
				}
			}]
		}
		host := TurnHost{...summary_host(cfg),
			generate:fn [entered,foreground] (req json2.Any) !json2.Any {
				if field(req.as_map(),'messages').as_array().len > 1 {
					entered <- 'model'
					summary_receive(foreground)!
				}
				return {'answer':json2.Any('Checked')}
			}
		}
		s := open_turn_session(root,stop,'create','demo',host,[])!
		s.submit('first','Review','reject')!
		s.step()!
		row := s.submit('next','Next','reject')!
		run := field(row.as_map(),'runId').i64()
		spawn summary_worker(s,false,done)
		assert summary_receive(entered)! == 'model'
		before := s.view()!
		task := field(before.as_map(),'summary').as_map()
		assert field(task,'background').bool() && !field(task,'blocking').bool()
		spawn summary_worker(s,true,done)
		assert summary_receive(entered)! == 'summary'
		if _ := s.step_summary() { assert false }
		if stop == 'run' {
			assert summary_phase(s.abort_turn(run)!) == 'select'
		} else if stop == 'summary' {
			assert summary_phase(s.abort_summary(str_field(task,'requestId'))!) == 'aborted'
		} else {
			s.request_close()
			if _ := open_turn_session(root,stop,'write','demo',host,[]) { assert false }
		}
		foreground <- 'go'
		assert summary_receive(done)! == if stop == 'summary' { 'published' } else { 'discarded' }
		background <- 'go'
		assert summary_receive(done)! == if stop == 'run' { 'placed' } else { 'discarded' }
		s.close()
		w := open_turn_session(root,stop,'write','demo',host,[])!
		after := w.view()!
		assert entered.len == 0
		if stop == 'close' {
			assert encode(after) == encode(before)
		} else if stop == 'run' {
			assert summary_phase(after) == 'placed'
			assert w.owner.state.requests[1].reason == 'aborted'
			assert w.owner.state.messages.len == 2
			assert str_field(w.owner.state.messages[1].as_map(),'content') == 'Next'
			if _ := w.answer('next') { assert false }
		} else {
			assert summary_phase(after) == 'aborted'
			assert w.owner.state.requests[1].answer > 0
		}
		w.close()
	}
}

fn test_summary_hook_reopen_and_repeated_request() ! {
	root := summary_root()!
	defer { os.rmdir_all(root) or {} }
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	hooks := chan string{cap: 4}
	provider := chan bool{cap: 2}
	cfg := TurnCompaction{...summary_base(),before:[summary_hook('review','take',hooks)],
		invoke:fn [provider] (_ string) !string {
			provider <- true
			return error('Unexpected request')
		}
	}
	host := summary_host(cfg)
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		request := rand.uuid_v4()
		name := 'summary-' + i.str()
		timer := time.new_stopwatch()
		s := open_turn_session(root,name,'create','demo',host,[])!
		s.submit('check','Review','reject')!
		s.step()!
		s.request_summary(request,'Release')!
		s.close()
		w := open_turn_session(root,name,'write','demo',host,[])!
		result := w.step_summary()!
		w.close()
		resumed := open_turn_session(root,name,'write','demo',host,[])!
		again := resumed.request_summary(request,'Release')!
		view := resumed.view()!
		resumed.close()
		elapsed := timer.elapsed().nanoseconds()
		assert hooks.len == 1 && summary_receive(hooks)! == 'review'
		assert provider.len == 0 && resumed.owner.state.charged == 0
		assert str_field(result.as_map(),'phase') == 'placed'
		assert encode(again) == encode(result)
		assert field(view.as_map(),'sequence').i64() == 6
		assert resumed.owner.state.entries.len == 2 && resumed.owner.state.messages.len == 2
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'calls':json2.Any(provider.len)
		'commits':6
		'reopens':2
		'warmup':10
		'samples':samples.len
		'p50Ns':sorted[49]
		'p95Ns':sorted[94]
		'p99Ns':sorted[98]
		'ns':json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_blocking_summary_holds_generation_until_resolved() ! {
	root := summary_root()!
	defer { os.rmdir_all(root) or {} }
	for stop in ['run','summary','decline','failed'] {
		called := chan string{cap:4}
		cfg := TurnCompaction{...summary_base(), context_window:30,
			before:[summary_hook('review',if stop == 'failed' { 'pass' } else { 'decline' },called)]}
		host := summary_host(cfg)
		s := open_turn_session(root,stop,'create','demo',host,[])!
		s.submit('first','Review','reject')!
		s.step()!
		s.submit('next','Next','reject')!
		before := s.step()!
		assert summary_phase(before) == 'select' && s.owner.state.run > 0
		q := s.owner.state.summary
		assert q.owner == s.owner.state.run
		assert encode(s.step()!) == encode(before)
		if _ := s.owner.bindings.reduce(s.owner.state,'model',{'answer':json2.Any('Forbidden')}) { assert false }
		s.close()
		w := open_turn_session(root,stop,'write','demo',host,[])!
		if stop == 'run' {
			w.abort_turn(q.owner)!
		} else if stop == 'summary' {
			w.abort_summary(q.request)!
		} else {
			w.step_summary()!
			if stop == 'failed' {
				mut runner := w.owner
				runner.publish('summary',summary_event_for(q,{'kind':json2.Any('failed')}))!
			}
		}
		w.close()
		r := open_turn_session(root,stop,'write','demo',host,[])!
		assert r.owner.state.charged == 0
		if stop == 'decline' {
			assert r.owner.state.summary.phase == 'declined'
			r.step()!
			assert r.owner.state.requests[1].answer > 0
		} else {
			assert r.owner.state.requests[1].reason == if stop == 'run' { 'aborted' } else { 'model_error' }
			assert r.step()! is json2.Null
			if _ := r.answer('next') { assert false }
		}
		r.close()
	}
}

fn test_summary_rejects_revocation_and_changed_registry() ! {
	root := summary_root()!
	defer { os.rmdir_all(root) or {} }
	request := rand.uuid_v4()
	revoked := chan bool{cap:1}
	trace := chan string{cap:2}
	cfg := TurnCompaction{...summary_base(),before:[
		TurnSummaryHook{
			name:'first'
			version:1
			decide:fn [revoked] (_ json2.Any) !json2.Any {
				revoked <- true
				return json2.null
			}
		},
		summary_hook('second','take',trace),
	]}
	host := TurnHost{...summary_host(cfg),
		authorize: fn [revoked] (kind string, _ string) bool { return kind != 'model' || revoked.len == 0 }
	}
	s := open_turn_session(root,'access','create','demo',host,[])!
	s.submit('first','Review','reject')!
	s.step()!
	s.request_summary(request,'Private focus')!
	before := encode(s.view()!)
	assert !before.contains('Private focus')
	if _ := s.request_summary(request,'Other') { assert false }
	if _ := s.step_summary() { assert false }
	if _ := s.view() { assert false }
	assert trace.len == 0
	s.close()
	if _ := open_turn_session(root,'access','write','demo',host,[]) { assert false }
	restored := summary_host(cfg)
	for alternate in [TurnCompaction{...cfg,version:2},TurnCompaction{...cfg,before:cfg.before.reverse()},
		TurnCompaction{...cfg,model_id:'other'},TurnCompaction{...cfg,max_polls:10}] {
		if _ := open_turn_session(root,'access','write','demo',summary_host(alternate),[]) { assert false }
	}
	w := open_turn_session(root,'access','write','demo',restored,[])!
	assert encode(w.view()!) == before
	w.abort_summary(request)!
	assert w.step_summary()! is json2.Null
	w.close()
}

fn test_summary_from_busy_turn_recovers_at_next_boundary() ! {
	root := summary_root()!
	defer { os.rmdir_all(root) or {} }
	hooks := chan string{cap:4}
	host := summary_host(TurnCompaction{...summary_base(),before:[summary_hook('review','take',hooks)]})
	for reset in [true,false] {
		name := if reset { 'stale' } else { 'place' }
		key := rand.uuid_v4()
		s := open_turn_session(root,name,'create','demo',host,[])!
		s.submit('review','Review','reject')!
		s.step()!
		s.submit('next','Next','reject')!
		s.request_summary(key,'')!
		for i in 0 .. 8 { s.submit('q'+i.str(),'Later','followUp')! }
		row := s.step_summary()!
		assert str_field(row.as_map(),'phase') == 'queued'
		if _ := s.abort_summary(key) { assert false }
		s.close()
		w := open_turn_session(root,name,'write','demo',host,[])!
		assert w.step_summary()! is json2.Null
		if reset {
			w.abort_turn(w.owner.state.run)!
			w.reset_context('New context')!
		} else {
			w.step()!
		}
		w.close()
		r := open_turn_session(root,name,'write','demo',host,[])!
		result := r.request_summary(key,'')!
		assert field(result.as_map(),'submissionId') == field(row.as_map(),'submissionId')
		if reset {
			assert str_field(result.as_map(),'phase') == 'stale'
			assert r.owner.state.messages.len == 1 && 'entryId' !in result.as_map()
		} else {
			assert str_field(result.as_map(),'phase') == 'placed'
			assert r.owner.state.messages.len == 4
			assert str_field(r.owner.state.messages.last().as_map(),'content') == 'Later'
			assert r.owner.state.queue.rows.len == 7
		}
		r.close()
	}
	assert hooks.len == 2
}
