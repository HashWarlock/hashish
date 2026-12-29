module testing

import json2
import time

struct AgentExpected {
	frame  AgentFrame
	winner HeldThing
	before AgentSettings
	after  AgentSettings
}

struct AgentReplay {
	revision string
	cases    []AgentExpected
}

fn new_agent_server(calls chan string) !Host {
	tool := Tool{
		name:        'check'
		replay_safe: true
		accept:      fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute:     fn [calls] (id string, _ json2.Any) !json2.Any {
			calls <- id
			return {
				'text': json2.Any('Ready')
			}
		}
	}
	return test_server(Options{ built_in: [test_model_provider()], plugins: [Plugin{ name: 'review', tools: [tool] }] })!
}

fn agent_worker(s Host) !Harness {
	return test_harness(s, HarnessOptions{
		plugins:      ['review']
		follow_agent: true
		grants:       {
			'check': ToolGrant{'tools', 'use'}
		}
	})!
}

fn agent_frame(ticks []string) AgentFrame {
	return AgentFrame{
		main:     'main'
		model:    'faux-1'
		location: 'desk'
		holds:    [HeldThing{'review', 'review', 'tools', 'item', 'billing', 1, ticks}]
	}
}

fn test_followed_settings_and_holds_match_pi() ! {
	raw := $embed_file('testdata/pi-agent-follow.json').to_string()
	data := json2.decode[AgentReplay](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 8
	s := new_agent_server(chan string{cap: 1})!
	defer { s.close() or {} }
	waits := new_case_waits('agent')
	defer { waits.end(true) }
	for item in data.cases {
		h := agent_worker(s)!
		assert !h.agent_settings()!.known
		assert s.publish_agent(h, 0, item.frame)! == 1
		assert h.agent_settings()! == item.before
		wait := waits.pending(fn () string { return 'holding tools' })!
		assert h.held('tools', fn (_ HeldThing) bool { return true }, wait)! == item.winner
		assert s.end_agent(h, 1)! == 2
		assert h.agent_settings()! == item.after
		h.close()!
	}
}

fn test_followed_revocation_rechecks_queued_calls_and_defers_restoration_to_replacement() ! {
	calls := chan string{cap: 3}
	s := new_agent_server(calls)!
	defer { s.close() or {} }
	other := new_agent_server(calls)!
	defer { other.close() or {} }
	h := agent_worker(s)!
	yes := agent_frame(['read', 'use'])
	no := agent_frame(['read'])
	if _ := other.publish_agent(h, 0, yes) {
		assert false
	}
	if _ := s.publish_agent(h, 0, AgentFrame{ ...yes, holds: [yes.holds[0], yes.holds[0]] }) {
		assert false
	}
	assert s.publish_agent(h, 0, yes)! == 1
	if _ := s.end_agent(h, 0) {
		assert false
	}
	call := call_answer('check', json2.Any(map[string]json2.Any{}))!
	h.respond([call, 'Done'])!
	h.submit('r', 'Review')!
	h.step()!
	assert h.offered_tools()! == ['check']
	assert s.publish_agent(h, 1, no)! == 2
	mut refused := false
	h.step() or { refused = true }
	assert refused && calls.len == 0
	assert s.end_agent(h, 2)! == 3
	assert s.publish_agent(h, 3, yes)! == 4
	assert h.agent_settings()!.ended
	if _ := h.settle('r') {
		assert false
	}
	assert calls.len == 0
	h.restart()!
	assert !h.agent_settings()!.ended
	assert h.settle('r')! == 'Done'
	assert calls.len == 1
	for i, frame in [no,
		AgentFrame{ ...yes, choices: [ConversationChoice{ conversation: 'main', tools: []string{} }] },
		yes] {
		s.publish_agent(h, i + 4, frame)!
		h.respond(['Reviewed'])!
		assert h.ask('Review again')! == 'Reviewed'
		assert h.offered_tools()! == if i == 2 { ['check'] } else { []string{} }
	}
	assert calls.len == 1
	s.publish_agent(h, 7, AgentFrame{ ...yes, archived: ['main'] })!
	if _ := h.ask('blocked') {
		assert false
	}
	s.publish_agent(h, 8, AgentFrame{ ...yes, model: 'missing' })!
	if _ := h.ask('blocked') {
		assert false
	}
}

fn agent_wait(h Harness, wait CaseWait, started chan bool, done chan string) {
	answer := h.held('tools', fn [started] (entry HeldThing) bool {
		started <- true
		return 'use' in entry.granted
	}, wait) or {
		done <- 'interrupted'
		return
	}
	done <- answer.id
}

fn test_held_subscriptions_observe_edits_cancel_and_never_cross_a_restart() ! {
	s := new_agent_server(chan string{cap: 1})!
	defer { s.close() or {} }
	for action in ['grant', 'cancel', 'restart', 'end', 'close'] {
		h := agent_worker(s)!
		s.publish_agent(h, 0, agent_frame(['read']))!
		waits := new_case_waits(action)
		wait := waits.pending(fn () string { return 'tools' })!
		started := chan bool{cap: 4}
		done := chan string{cap: 1}
		spawn agent_wait(h, wait, started, done)
		select {
			_ := <-started {
			}
			3 * time.second {
				return error('No initial holding')
			}
		}
		match action {
			'grant' { s.publish_agent(h, 1, agent_frame(['use']))! }
			'cancel' { waits.end(true) }
			'restart' { h.restart()! }
			'end' { s.end_agent(h, 1)! }
			else { h.close()! }
		}
		select {
			answer := <-done {
				assert answer == if action == 'grant' { 'item' } else { 'interrupted' }
			}
			3 * time.second {
				return error('Held wait did not settle')
			}
		}
		assert h.worker.agent.watch.len == 0
		waits.end(true)
		h.close()!
	}
}

fn test_held_predicate_can_replace_the_observed_reference_without_returning_stale_grants() ! {
	s := new_agent_server(chan string{cap: 1})!
	defer { s.close() or {} }
	h := agent_worker(s)!
	waits := new_case_waits('reentrant')
	defer { waits.end(true) }
	s.publish_agent(h, 0, agent_frame(['use']))!
	wait := waits.pending(fn () string { return 'tools' })!
	entry := h.held('tools', fn [h, s] (value HeldThing) bool {
		if 'use' in value.granted {
			s.publish_agent(h, 1, agent_frame(['read'])) or { return false }
		}
		return true
	}, wait)!
	assert entry.granted == ['read']
}
