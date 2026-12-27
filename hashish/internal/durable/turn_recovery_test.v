module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import rand
import time

fn hook_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-hook-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn hook_tool() TurnTool {
	return TurnTool{
		name: 'review'
		version: 1
		replay_safe: true
		accept: fn (value json2.Any) bool { return value.as_map().len == 0 }
		execute: fn (_ string, _ json2.Any) !json2.Any {
			return {'text': json2.Any('Ready')}
		}
	}
}

fn hook_host(events chan string) TurnHost {
	return TurnHost{
		model: 'release'
		version: 1
		authorize: fn (action string, target string) bool {
			return (action == 'model' && target == 'release') || (action == 'tool' && target == 'review')
				|| (action == 'hook' && target == 'afterTools')
		}
		generate: fn [events] (_ json2.Any) !json2.Any {
			events <- 'model'
			return parse_json('{"calls":[{"id":"billing","name":"review","arguments":{}}]}')!
		}
		after_tools: fn [events] (input json2.Any) !json2.Any {
			events <- 'decide'
			assert field(input.as_map(),'results').as_array().len == 1
			return {'product': json2.Any('Billing')}
		}
		finish_hook: fn [events] (task json2.Any) !bool {
			events <- 'finish'
			assert str_field(field(task.as_map(),'input').as_map(),'product') == 'Billing'
			return true
		}
	}
}

fn hook_receive(events chan string) !string {
	select {
		value := <-events { return value }
		10 * time.second { return error('Timed out waiting for hook') }
	}
	return error('Hook interrupted')
}

fn hook_step(s TurnSession, events chan string) {
	s.step() or {
		events <- 'discarded'
		return
	}
	events <- 'published'
}

fn hook_close(s TurnSession, events chan string) {
	s.close()
	events <- 'closed'
}

fn test_close_drains_hook_and_lease_before_or_after_durable_task() ! {
	root := hook_dir()!
	defer { os.rmdir_all(root) or {} }
	for name in ['before','after'] {
		events := chan string{cap: 20}
		run_done := chan string{cap: 1}
		closed := chan string{cap: 2}
		release := chan string{cap: 1}
		base := hook_host(events)
		host := if name == 'before' {
			TurnHost{...base, after_tools: fn [events,release] (_ json2.Any) !json2.Any {
				events <- 'decide'
				hook_receive(release)!
				return {'product': json2.Any('Billing')}
			}}
		} else {
			TurnHost{...base, finish_hook: fn [events,release] (_ json2.Any) !bool {
				events <- 'finish'
				hook_receive(release)!
				return true
			}}
		}
		tools := [hook_tool()]
		s := open_turn_session(root,name,'create','demo',host,tools)!
		s.submit('first','Review','reject')!
		s.step()!
		assert hook_receive(events)! == 'model'
		s.step()!
		if name == 'after' {
			s.step()!
			assert hook_receive(events)! == 'decide'
		}
		before := encode(s.view()!)
		spawn hook_step(s,run_done)
		entered := hook_receive(events)!
		assert entered == if name == 'before' { 'decide' } else { 'finish' }
		s.request_close()
		spawn hook_close(s,closed)
		spawn hook_close(s,closed)
		if _ := s.submit('late','Also review','followUp') { assert false }
		if _ := s.view() { assert false }
		if _ := s.step() { assert false }
		if _ := open_turn_session(root,name,'write','demo',base,tools) { assert false }
		assert closed.len == 0
		assert !s.owner.store.owner.closed
		release <- 'go'
		assert hook_receive(run_done)! == 'discarded'
		assert hook_receive(closed)! == 'closed'
		assert hook_receive(closed)! == 'closed'
		assert s.owner.store.owner.closed
		s.close()
		resumed := open_turn_session(root,name,'write','demo',base,tools)!
		assert encode(resumed.view()!) == before
		assert events.len == 0
		if name == 'before' {
			resumed.step()!
			assert hook_receive(events)! == 'decide'
		}
		resumed.close()
		last := open_turn_session(root,name,'write','demo',base,tools)!
		assert str_field(last.view()!.as_map(),'phase') == 'hook'
		assert str_field(last.step()!.as_map(),'phase') == 'idle'
		assert hook_receive(events)! == 'finish'
		assert events.len == 0
		assert last.step()! is json2.Null
		assert str_field(last.submit('first','Review','reject')!.as_map(),'status') == 'done'
		assert str_field(last.answer('first')!.as_map(),'kind') == 'pi.assistant'
		last.close()
	}
}

fn test_turn_revocation_bad_inputs_and_changed_bindings() ! {
	root := hook_dir()!
	defer { os.rmdir_all(root) or {} }
	events := chan string{cap: 8}
	revoked := chan bool{cap: 1}
	base := hook_host(events)
	host := TurnHost{...base,
		authorize: fn [revoked] (_ string, _ string) bool { return revoked.len == 0 }
		generate: fn [revoked] (_ json2.Any) !json2.Any {
			revoked <- true
			return {'answer': json2.Any('Private')}
		}
	}
	tools := [hook_tool()]
	if _ := open_turn_session(root,'private','create','demo',host,[TurnTool{...hook_tool(),replay_safe:false}]) { assert false }
	if _ := open_turn_session(root,'private','create','demo',host,[hook_tool(),hook_tool()]) { assert false }
	s := open_turn_session(root,'private','create','demo',host,tools)!
	s.submit('first','Review','reject')!
	for i in 0 .. 8 { s.submit('q'+i.str(),'Private','followUp')! }
	before := encode(s.view()!)
	assert !before.contains('Private')
	assert str_field(s.submit('q0','Private','followUp')!.as_map(),'status') == 'queued'
	if _ := s.submit('q0','Changed','followUp') { assert false }
	if _ := s.submit('q0','Private','steer') { assert false }
	if _ := s.submit('other','Review','followUp') { assert false }
	if _ := s.step() { assert false }
	if _ := s.view() { assert false }
	if _ := s.submit('first','Review','reject') { assert false }
	s.close()
	if _ := open_turn_session(root,'private','write','demo',host,tools) { assert false }
	if _ := open_turn_session(root,'private','write','demo',base,[TurnTool{...hook_tool(),handoff:true}]) { assert false }
	if _ := open_turn_session(root,'private','write','demo',TurnHost{...base,version:2},tools) { assert false }
	w := open_turn_session(root,'private','write','demo',base,tools)!
	assert encode(w.view()!) == before
	assert events.len == 0
	w.close()
}

fn test_turn_reducer_refuses_forged_commit_and_invalid_controls() ! {
	root := hook_dir()!
	defer { os.rmdir_all(root) or {} }
	events := chan string{cap: 8}
	base := hook_host(events)
	tools := [hook_tool()]
	s := open_turn_session(root,'bad','create','demo',base,tools)!
	s.submit('release','Review','reject')!
	s.step()!
	for text in [
		'[]',
		'[{"id":"other","result":{"text":"ok"}}]',
		'[{"id":"billing","result":{"text":"ok","handoff":"unexpected"}}]',
		'[{"id":"billing","result":{"text":"ok","terminate":true}}]',
		'[{"id":"billing","result":{"text":"ok","extra":true}}]',
	] {
		if _ := s.owner.bindings.reduce(s.owner.state,'tools',parse_json(text)!) { assert false }
	}
	s.close()
	// A valid low-level Chord commit with a turn marker but missing the
	// corresponding result. A session must decline the whole history.
	store := open_chord_store(root,'bad','write','demo')!
	marker := parse_json('{"type":"entry","value":{"kind":"vroom.turn","id":7,"conversationId":1,"data":{"op":"tools","value":[{"id":"billing","result":{"text":"ok"}}]}}}')!
	reply := store.commit(encode({'expectedSequence':json2.Any(4),'batches':[json2.Any([marker])]}),ignore_memory_receipt)!
	assert !reply.refused && reply.receipts == [i64(5)]
	store.close()
	if _ := open_turn_session(root,'bad','write','demo',base,tools) { assert false }
	assert events.len == 1
}

fn test_bad_proposal_and_stale_publication_leave_no_partial_answer() ! {
	root := hook_dir()!
	defer { os.rmdir_all(root) or {} }
	events := chan string{cap: 5}
	base := hook_host(events)
	host := TurnHost{...base,generate: fn (_ json2.Any) !json2.Any {
		return parse_json('{"calls":[{"id":"one","name":"review","arguments":{}},{"id":"two","name":"review","arguments":{"unexpected":true}}]}')!
	}}
	tools := [TurnTool{...hook_tool(), execute: fn [events] (_ string,_ json2.Any) !json2.Any {
		events <- 'unexpected'
		return {'text':json2.Any('Bad dispatch')}
	}}]
	s := open_turn_session(root,'stale','create','demo',host,tools)!
	s.submit('first','Review','reject')!
	before := encode(s.view()!)
	if _ := s.step() { assert false }
	assert encode(s.view()!) == before
	assert events.len == 0
	s.close()
	w := open_turn_session(root,'stale','write','demo',base,tools)!
	assert encode(w.view()!) == before
	other := open_chord_store(root,'stale','write','demo')!
	other.exchange('{"op":"commit","expectedSequence":3,"batches":[[{"type":"conversation","value":{"id":99}}]]}')!
	other.close()
	if _ := w.step() { assert false }
	if _ := w.answer('first') { assert false }
	if _ := w.view() { assert false }
	w.close()
	assert events.len == 1 && hook_receive(events)! == 'model'
	if _ := open_turn_session(root,'stale','write','demo',base,tools) { assert false }
}
