module testing

import context
import json2

struct StandInReference {
	revision string
	answers  []AnswerStep
	history  []WindowStep
}

struct AnswerStep {
	op      string
	method  string
	value   string
	failure string
	log     []string
}

struct WindowStep {
	op      string
	input   string
	state   string
	failure string
	index   int
	events  []PageEvent
	calls   []string
	slots   []HistorySlot
}

fn page_reference() !StandInReference {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-page-stand-ins.json').to_string()
	source := json2.decode[StandInReference](raw, strict: true)!
	assert source.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return source
}

fn answer_fixture(call StandInCall, _ context.Context) !string {
	assert call.params == '{"id":42}' && call.args == '"invoice"'
	match call.method {
		'read' { return '["case-a",42,"invoice"]' }
		'write' { return 'null' }
		'refuse' { return error('Refused') }
		'bad' { return '{' }
		else { return '' }
	}
}

fn test_page_stand_in_calls_record_before_answer_and_keep_rejections() ! {
	mut server := stand_in_calls(answer_fixture)
	ctx := context.background()
	trace := page_reference()!.answers
	assert trace.len == 6
	for step in trace {
		call := StandInCall{'billing', step.method, '{"id":42}', '"invoice"'}
		mut failure := ''
		value := match step.op {
			'record' {
				server.record(call)
				''
			}
			'respond' {
				server.respond(call, ctx) or {
					failure = err.msg()
					''
				}
			}
			'answer' {
				server.answer(call, ctx) or {
					failure = err.msg()
					''
				}
			}
			else { return error('Unknown stand-in action') }
		}
		assert value == step.value && failure == step.failure
		assert server.calls().map(it.method) == step.log
	}
	if _ := server.answer(StandInCall{'billing', 'bad', '{"id":42}', '"invoice"'}, ctx) {
		assert false
	}
	assert server.calls().last().method == 'bad'
	assert stand_in_calls(answer_fixture).calls().len == 0
}

fn test_page_history_replays_pinned_events_and_aborts() ! {
	trace := page_reference()!.history
	mut page := recorded_window([
		PageLocation{ path: '/old', same_document: false },
		PageLocation{ path: '/billing' },
		PageLocation{ path: '/audit' },
	], 1)!
	assert trace.len == 28
	mut count := 0
	for i, step in trace {
		mut failure := ''
		match step.op {
			'push' { page.push_state(step.input, step.state)! }
			'replace' { page.replace_state(step.input, step.state)! }
			'go' { page.traverse_to(step.input, 'testing') or { failure = err.msg() } }
			'turn' { page.turn() or { failure = err.msg() } }
			'back', 'pop' { page.traverse(step.input.int(), step.op == 'pop') }
			'update' { page.update_navigation_state()! }
			'end' { page.end() }
			else { return error('Unknown history action') }
		}
		assert failure == step.failure, 'failure ${i}'
		assert page.calls() == step.calls, 'calls ${i}'
		assert page.entries() == step.slots, 'entries ${i}'
		assert page.current()! == step.slots[step.index], 'current ${i}'
		events := page.drain()
		assert events == step.events, 'events ${i}'
		assert page.drain().len == 0
		count += events.len
	}
	assert count == 50
}

fn test_invalid_history_is_inert() ! {
	if _ := recorded_window([], 0) {
		assert false
	}
	mut w := recorded_window([PageLocation{ path: '/' }], 0)!
	for path in ['//host', 'https://other', '/../bad', '/query?private'] {
		if _ := w.push_state(path, 'null') {
			assert false
		}
	}
	if _ := w.replace_state('/bad', '{') {
		assert false
	}
	assert w.calls().len == 0 && w.drain().len == 0
	w.traverse_to('e0', 'one')!
	if _ := w.traverse_to('e0', 'two') {
		assert false
	}
	w.turn()!
	assert w.drain().first().info == 'one'
}
