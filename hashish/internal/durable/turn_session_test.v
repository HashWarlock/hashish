module durable

import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

fn turn_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-turn-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn turn_fixture_host() TurnHost {
	return TurnHost{
		model: 'local'
		version: 1
		authorize: fn (action string, target string) bool {
			return (action == 'model' && target == 'local') || (action == 'tool' && target in ['a','b'])
		}
		generate: fn (request json2.Any) !json2.Any {
			messages := field(request.as_map(),'messages').as_array()
			if messages.len == 1 && str_field(messages[0].as_map(),'content') == 'Review' {
				return parse_json('{"calls":[{"id":"one","name":"a","arguments":{}},{"id":"two","name":"b","arguments":{}}]}')!
			}
			return {'answer': json2.Any(messages.map(str_field(it.as_map(),'content')).join('/'))}
		}
	}
}

fn turn_fixture_tool(name string) TurnTool {
	return TurnTool{
		name: name
		version: 1
		replay_safe: true
		handoff: true
		terminate: true
		accept: fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute: fn (id string, _ json2.Any) !json2.Any {
			return {'text': json2.Any('Ready'),'handoff': id,'terminate': id == 'one'}
		}
	}
}

fn turn_phase_of(data json2.Any) string {
	return str_field(data.as_map(),'phase')
}

fn turn_answer(s TurnSession, key string) !string {
	entry := s.answer(key)!
	message := field(entry.as_map(),'model').as_array()[0]
	return str_field(field(message.as_map(),'content').as_array()[0].as_map(),'text')
}

fn turn_worker(s TurnSession, output chan string) {
	step := s.step() or {
		output <- 'refused'
		return
	}
	output <- turn_phase_of(step)
}

fn turn_receive(input chan string) !string {
	select {
		value := <-input { return value }
		10 * time.second { return error('Timed out waiting for turn') }
	}
	return error('Turn interrupted')
}

// A held first callback prevents the second from entering a serial round.
// In parallel both must reach the barrier before either can leave.
fn test_tool_overlap_and_steer_during_dispatch() ! {
	root := turn_dir()!
	defer { os.rmdir_all(root) or {} }
	for mode in ['parallel','host','tool'] {
		entered := chan string{cap: 4}
		release := chan string{cap: 2}
		output := chan string{cap: 1}
		host := TurnHost{...turn_fixture_host(), sequential: mode == 'host', follow_up: 'all'}
		execute := fn [entered, release] (id string, _ json2.Any) !json2.Any {
			entered <- id
			turn_receive(release)!
			entered <- 'exit-' + id
			return {'text': json2.Any('Ready'),'handoff': id}
		}
		tools := [TurnTool{...turn_fixture_tool('a'), execute: execute},
			TurnTool{...turn_fixture_tool('b'), sequential: mode == 'tool', execute: execute}]
		s := open_turn_session(root,mode,'create','demo',host,tools)!
		defer { s.close() }
		first := s.submit('r','Review','reject')!
		assert turn_phase_of(s.step()!) == 'tools'
		spawn turn_worker(s,output)
		started := turn_receive(entered)!
		if mode == 'parallel' {
			other := turn_receive(entered)!
			assert started != other && started in ['one','two'] && other in ['one','two']
		} else { assert started == 'one' }
		if _ := s.step() { assert false }
		if _ := s.submit('busy','later','reject') { assert false }
		for text in ['Alpha','Bravo','Charlie'] {
			assert str_field(s.submit(text,text,'followUp')!.as_map(),'status') == 'queued'
		}
		assert str_field(s.submit('now','Now','steer')!.as_map(),'status') == 'queued'
		release <- 'go'
		if mode != 'parallel' {
			assert turn_receive(entered)! == 'exit-one'
			assert turn_receive(entered)! == 'two'
		}
		release <- 'go'
		assert turn_receive(output)! == 'model'
		view := s.view()!
		assert field(view.as_map(),'runId') == field(first.as_map(),'runId')
		rows := field(view.as_map(),'submissions').as_array()
		assert rows.map(str_field(it.as_map(),'status')) == ['placed','queued','queued','queued','placed']
		assert field(rows[4].as_map(),'runId') == field(rows[0].as_map(),'runId')
		assert turn_phase_of(s.step()!) == 'model'
		assert turn_answer(s,'r')! == 'two/Now'
		assert turn_answer(s,'now')! == 'two/Now'
		next := field(s.view()!.as_map(),'submissions').as_array()
		assert next.map(str_field(it.as_map(),'status')) == ['done','placed','placed','placed','done']
		for index in 1 .. 4 { assert field(next[index].as_map(),'runId') == field(rows[1].as_map(),'id') }
		assert turn_phase_of(s.step()!) == 'idle'
		for key in ['Alpha','Bravo','Charlie'] {
			assert turn_answer(s,key)!.ends_with('/Alpha/Bravo/Charlie')
		}
		assert s.step()! is json2.Null
		s.close()
	}
}

fn test_turn_reopen_keeps_inputs_and_next_context() ! {
	root := turn_dir()!
	defer { os.rmdir_all(root) or {} }
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	host := turn_fixture_host()
	tools := [turn_fixture_tool('a'),turn_fixture_tool('b')]
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'round-' + i.str()
		timer := time.new_stopwatch()
		s := open_turn_session(root,name,'create','test',host,tools)!
		s.submit('first','Review','reject')!
		s.step()!
		s.submit('second','Now','steer')!
		s.close()
		w := open_turn_session(root,name,'write','test',host,tools)!
		w.step()!
		w.close()
		resumed := open_turn_session(root,name,'write','test',host,tools)!
		reply := resumed.step()!
		text := turn_answer(resumed,'second')!
		resumed.close()
		elapsed := timer.elapsed().nanoseconds()
		assert text == 'two/Now'
		assert turn_phase_of(reply) == 'idle'
		assert field(reply.as_map(),'sequence').i64() == 7
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'calls': json2.Any(2)
		'commits': 7
		'reopens': 2
		'warmup': 10
		'samples': samples.len
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	}))
}


// Normalize only identifiers. The Pi fixture owns the expected run,
// placement order, remaining queue and context after both boundaries.
fn turn_matches(s TurnState, expected json2.Any) {
	mut positions := map[i64]int{}
	mut entries := []i64{}
	mut done := []json2.Any{}
	mut active := []json2.Any{}
	mut queued := []json2.Any{}
	for i,item in s.requests {
		if item.entry > 0 && i > 0 {
			entries << item.entry
			positions[item.entry] = i + 1
		}
		if item.answer > 0 { done << json2.Any(i+1) }
		if item.run == s.run { active << json2.Any(i+1) }
		if item.entry == 0 { queued << json2.Any(i+1) }
	}
	entries.sort()
	actual := json2.Any({
		'placed': json2.Any(entries.map(json2.Any(positions[it])))
		'done': done
		'run': active
		'remaining': queued
		'context': s.messages.filter(str_field(it.as_map(),'role') == 'user').map(field(it.as_map(),'content'))
	})
	assert render(actual,.canonical) == render(expected,.canonical)
}

fn test_turn_phases_match_pinned_pi() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-turns.json').to_string())!.as_map()
	assert str_field(data,'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(data,'cases').as_array()
	assert cases.len == 64
	for item in cases {
		row := item.as_map()
		mode := str_field(row,'serial')
		hook := field(row,'hook').int()
		base := TurnHost{...turn_fixture_host(),sequential: mode == 'host',
			steering: str_field(row,'steering'),follow_up: str_field(row,'follow')}
		host := if hook == 0 { base } else {
			TurnHost{...base,
				after_tools: fn (_ json2.Any) !json2.Any { return {'kind': json2.Any('review')} }
				finish_hook: fn [hook] (_ json2.Any) !bool { return hook == 2 }
			}
		}
		tools := [turn_fixture_tool('a'),TurnTool{...turn_fixture_tool('b'),sequential: mode == 'tool'}]
		b := turn_bind(host,tools)!
		assert contracts.turn_parallel(2,true,host.sequential,tools[1].sequential) == field(row,'width').int()
		mut s := TurnState{queue: inbox_snapshot(1,[])!}
		for i,text in ['Review','Alpha','Now','Bravo','More','Charlie'] {
			when_busy := if i in [2,4] { 'steer' } else { 'followUp' }
			s = b.reduce(s,'submit',{'requestId':json2.Any(text),'content':text,'mode':when_busy})!.state
			if i == 0 { s = b.reduce(s,'model',b.dispatch(s)!)!.state }
		}
		mut results := []json2.Any{}
		for index in field(row,'order').as_array() {
			id := s.calls[index.int()].id
			results << json2.Any({'id':json2.Any(id),'result':{'text':json2.Any('Ready'),
				'handoff':id,'terminate':index.int() < field(row,'stop').int()}})
		}
		s = b.reduce(s,'tools',results)!.state
		if hook > 0 {
			s = b.reduce(s,'plan',b.dispatch(s)!)!.state
			assert s.phase() == 4
			s = b.reduce(s,'finish',b.dispatch(s)!)!.state
		}
		turn_matches(s,field(row,'post'))
		if s.requests[0].answer == 0 { s = b.reduce(s,'model',b.dispatch(s)!)!.state }
		turn_matches(s,field(row,'final'))
	}
}
