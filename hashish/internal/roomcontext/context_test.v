module roomcontext

import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, render, sha, str_field }
import hashish.internal.roomplugins
import hashish.internal.roomsearch
import json2
import os
import rand
import time

fn corpus() !map[string]json2.Any {
	body := $embed_file('testdata/pi-context-tools.json').to_string()
	mut lines := body.split('~repeat(')
	for i in 1 .. lines.len {
		part := lines[i].all_before(')~')
		n := part.all_after(',').int()
		assert n > 0 && n <= 100001
		lines[i] = part[..1].repeat(n) + lines[i].all_after(')~')
	}
	d := parse_json(lines.join(''))!.as_map()
	assert str_field(d, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return d
}

fn same(actual json2.Any, expected json2.Any, label string) ! {
	a := render(parse_json(encode(actual))!, .canonical)
	b := render(expected, .canonical)
	if a == b { return }
	mut i := 0
	for i < a.len && i < b.len && a[i] == b[i] { i++ }
	from := if i < 45 { 0 } else { i - 45 }
	return error(label + ' got ' + a[from..int_min(i + 100, a.len)] + ' expected ' + b[from..int_min(i + 100, b.len)])
}

fn test_pinned_excerpts_guidance_and_cards() ! {
	d := corpus()!
	assert field(d, 'tests').as_array().len == 20
	assert field(d, 'cards').as_array().len == 6
	for v in field(d, 'cards').as_array() {
		row := v.as_map()
		same(card(str_field(row, 'name'), field(row, 'running').bool())!, field(row, 'expected'), 'card')!
	}
	assert field(d, 'sections').as_array().len == 8
	for v in field(d, 'sections').as_array() {
		row := v.as_map()
		assert history_section(field(row, 'code').bool(), field(row, 'names').as_array().map(it.str())) == str_field(row, 'expected')
	}
	excerpts := field(d, 'excerpts').as_array()
	assert excerpts.len == 4
	for i, v in excerpts {
		rows := field(v.as_map(), 'rows').as_array()
		scope := durable.HistoryScope{sha('reader'), 'billing', rand.uuid_v4(), 1}
		result := durable.history_excerpts(scope, fn (_ durable.HistoryScope) durable.HistoryGrant {
			return durable.HistoryGrant{true, true, true, 1, time.now().unix_milli() + 50000}
		}, fn [rows] (_ durable.HistoryScope) ![]json2.Any { return rows })!
		same(result, field(v.as_map(), 'expected'), 'excerpt ' + i.str())!
	}
	println('PASS four excerpt projections, eight guidance states and six card states')
}

fn replay_grant(_ roomplugins.ToolCheck) roomplugins.ToolAccess {
	return roomplugins.ToolAccess{ role: 'editor', live: true, approved: true, nearest: 'here' }
}

fn replay_family(root string, session string, agent bool) !roomplugins.ToolFamily {
	scope := roomplugins.ToolScope{sha(if agent { session } else { 'editor' }), 'billing', session, roomplugins.context_family, 'here', agent}
	return roomplugins.tool_family(root, scope, roomplugins.ToolHost{ authorize: replay_grant })!
}

fn replay_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-pi-history-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn test_pinned_changes_and_handoff_decisions() ! {
	root := replay_root()!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	f := replay_family(root, session, false)!
	d := corpus()!
	rows := field(d, 'changes').as_array()
	assert rows.len == 13
	for v in rows {
		row := v.as_map()
		args := field(row, 'values').as_map()
		want := field(row, 'expected').as_map()
		match str_field(row, 'op') {
			'make' {
				if f.read()!.present { f.remove()! }
				off := if 'disabled' in args {
					field(args, 'disabled').as_array().map(it.str())
				} else {
					[]string{}
				}
				f.make_context(off, if 'searchLimit' in args {
					field(args, 'searchLimit').int()
				} else {
					10
				})!
			}
			'configure' { f.context_limit(field(args, 'searchLimit').int())! }
			'switch' { f.switch_tool(str_field(args, 'tool'), field(args, 'on').bool())! }
			else {
				assert false
			}
		}
		saved := replay_family(root, session, false)!.read()!
		assert saved.search_limit == field(want, 'searchLimit').int()
		assert saved.disabled == field(want, 'disabled').as_array().map(it.str())
	}
	o := replay_family(root, session, true)!.offer()!
	tool := handoff(o, fn () bool { return true })!
	controls := field(d, 'controls').as_array()
	assert controls.len == 8
	for v in controls {
		row := v.as_map()
		args := field(row, 'args')
		assert tool.accept(args) == ('expected' in row)
		got := tool.execute('id', args) or {
			assert err.msg() == str_field(row, 'error')
			continue
		}
		expect := field(row, 'expected').as_map()
		assert str_field(got.as_map(), 'handoff') == str_field(field(expect, 'control').as_map(), 'handoff')
		assert str_field(got.as_map(), 'text') == str_field(field(expect, 'output').as_array()[0].as_map(), 'text')
	}
	println('PASS ' + rows.len.str() + ' saved setting transitions and eight direct handoff decisions')
}

fn seed(root string, session string, entries []json2.Any) ! {
	h := durable.ConversationHost{ authorize: fn (_ string, _ string) bool { return true } }
	first := durable.open_conversations(root, session, 'create', 'demo', h)!
	assert first.root(durable.ConversationOptions{})! == 1
	first.close()
	mut writes := []json2.Any{}
	for item in entries {
		assert field(item.as_map(), 'conversationId').int() == 1
		writes << json2.Any({
			'type':  json2.Any('entry')
			'value': item
		})
	}
	store := durable.open_chord_store(root, session, 'write', 'demo')!
	defer { store.close() }
	frame := encode({
		'expectedSequence': field(store.status()!.as_map(), 'lastSequence')
		'batches':          [json2.Any(writes)]
	})
	receipt := store.commit(frame, fn (_ int, _ i64) {})!
	assert !receipt.refused && receipt.receipts == [i64(3)]
}

fn replay(row map[string]json2.Any, label string, unavailable json2.Any) ! {
	root := replay_root()!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	seed(root, session, field(row, 'rows').as_array())!
	replay_family(root, session, false)!.make_context([], field(row, 'limit').int())!
	o := replay_family(root, session, true)!.offer()!
	s := durable.open_conversations(root, session, 'write', 'demo', durable.ConversationHost{
		authorize: fn (_ string, _ string) bool { return true }
	})!
	defer { s.close() }
	args := encode(field(row, 'args'))
	expected := field(row, 'expected')
	name := str_field(row, 'name')
	solo := open(o, s, 1, none)!
	if name == roomplugins.context_read {
		same(solo.script(name, args)!, expected, label)!
		return
	}
	assert name == roomplugins.context_search
	same(solo.script(name, args)!, unavailable, 'missing provider')!
	if field(row, 'held').bool() {
		// The pinned host suppressed index ingestion. Supply that same
		// empty search response at the native provider boundary.
		req := search_args(args, field(row, 'limit').int())!
		result := search_reply(1, req, s.history_bounds(1, req.before)!, roomsearch.HistoryMatches{})!
		same(result, expected, label)!
		return
	}
	index := roomsearch.open_sessions(root, 'billing', 'startup', fn (_ string, _ string, _ string, _ i64, _ string) roomsearch.SearchAccess {
		return roomsearch.SearchAccess{ allowed: true, main: true }
	})!
	defer { index.close() }
	w := index.attach(roomsearch.SearchIdentity{sha(session), 'worker', session}, s, 1)!
	t := open(o, s, 1, w)!
	same(t.script(name, args)!, expected, label)!
}

fn test_pi_persistent_replay() ! {
	d := corpus()!
	cases := field(d, 'cases').as_array()
	assert cases.len == 20
	for i, item in cases {
		row := item.as_map()
		label := i.str() + ' ' + str_field(row, 'name')
		replay(row, label, field(d, 'unavailable')) or { return error(label + ' ' + err.msg()) }
	}
	println('PASS ' + cases.len.str() + ' full Pi history responses after native Chord reopen')
}

@[heap]
struct Consent {
mut:
	requested bool = true
}

fn test_handoff_across_two_durable_interruptions() ! {
	root := replay_root()!
	defer { os.rmdir_all(root) or {} }
	name := rand.uuid_v4()
	settings := replay_family(root, name, false)!
	settings.make_context([], 10)!
	agent := replay_family(root, name, true)!
	mut consent := &Consent{}
	requested := fn [mut consent] () bool { return consent.requested }
	tool := handoff(agent.offer()!, requested)!
	host := durable.TurnHost{
		model:     'local'
		version:   1
		authorize: fn (action string, target string) bool {
			return (action == 'model' && target == 'local') || (action == 'tool' && target == 'handoff')
		}
		generate:  fn (request json2.Any) !json2.Any {
			messages := field(request.as_map(), 'messages').as_array()
			if messages.len != 1 || str_field(messages[0].as_map(), 'role') != 'user' {
				return error('Prior context was carried forward')
			}
			match str_field(messages[0].as_map(), 'content') {
				'Please hand off.' {
					return parse_json('{"calls":[{"id":"one","name":"handoff","arguments":{"text":"Check invoice."}}]}')!
				}
				'Check invoice.' {
					return {
						'answer': json2.Any('Verified.')
					}
				}
				else { return error('Wrong continuation') }
			}
		}
	}
	start := durable.open_turn_session(root, name, 'create', 'demo', host, [tool])!
	defer { start.close() }
	start.submit('first', 'Please hand off.', 'reject')!
	proposal := start.step()!
	assert str_field(proposal.as_map(), 'phase') == 'tools'
	start.close()
	resume := durable.open_turn_session(root, name, 'write', 'demo', host, [handoff(agent.offer()!, requested)!])!
	defer { resume.close() }
	consent.requested = false
	if _ := resume.step() {
		assert false
	}
	consent.requested = true
	settings.switch_tool('handoff', false)!
	if _ := resume.step() {
		assert false
	}
	settings.switch_tool('handoff', true)!
	same(resume.view()!, proposal, 'refusals must not advance the turn')!
	continued := resume.step()!
	assert str_field(continued.as_map(), 'phase') == 'model'
	resume.close()
	final_session := durable.open_turn_session(root, name, 'write', 'demo', host, [handoff(agent.offer()!, requested)!])!
	defer { final_session.close() }
	same(final_session.view()!, continued, 'restart after handoff')!
	assert str_field(final_session.step()!.as_map(), 'phase') == 'idle'
	assert encode(final_session.answer('first')!).contains('Verified.')
	assert final_session.step()! is json2.Null
	println('PASS two turn restarts, consent and switch refusal, isolated handoff message and stable completion')
}
