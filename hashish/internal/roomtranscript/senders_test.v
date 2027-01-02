module roomtranscript

import json2
import time

struct PersonCase {
	author InputAuthor
	view   Readership
	sender Sender
}

struct PairCase {
	a    InputAuthor
	b    InputAuthor
	same bool
}

struct SenderReplay {
	revision string
	tests    []string
	senders  []PersonCase
	pairs    []PairCase
}

fn test_pinned_identity_by_id_and_live_name() ! {
	f := json2.decode[SenderReplay]($embed_file('@VMODROOT/hashish/internal/roomtranscript/testdata/pi-senders.json').to_string())!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [f.tests.len, f.senders.len, f.pairs.len] == [4, 11, 13]
	for r in f.senders {
		assert r.view.sender(r.author, false) == r.sender
	}
	for r in f.pairs {
		assert r.a.same_author(r.b) == r.same
	}
	assert !InputAuthor{ kind: 'person' }.same_author(InputAuthor{ kind: 'person' })
	assert Readership{}.sender(InputAuthor{}, true).kind == 'person'
	assert Readership{}.sender(InputAuthor{}, false).kind == 'agent'
	assert Readership{}.sender(InputAuthor{ kind: 'plugin', name: 'Anna' }, false).kind == 'plugin'
}

fn test_sender_markup_requires_a_granted_conversation_and_escapes_names() {
	l := TranscriptLabels{}
	report := Sender{ kind: 'subagent', conversation: '2" onfocus="bad', name: '<reviewer>', outcome: 'stopped' }
	assert !Readership{}.sender_line(report, l).contains('<button')
	view := Readership{ open_conversations: [report.conversation] }
	line := view.sender_line(report, l)
	assert !line.contains('<reviewer>') && !line.contains('" onfocus=')
	assert line.contains('aria-label="Open &lt;reviewer&gt; · stopped"')
	assert !view.sender_line(Sender{ kind: 'agent' }, l).contains('aria-label')
	assert view.sender_line(Sender{ kind: 'agent', title: 'Sam' }, l).contains('aria-label="Agent"')
	assert view.sender_line(Sender{ kind: 'person' }, l).contains('Someone')
	assert view.sender_line(Sender{ kind: 'reader' }, l) == ''
	assert view.sender_line(Sender{ kind: 'plugin', name: '<script>' }, l).contains('aria-hidden')
	assert view.sender_line(Sender{ kind: '" injection' }, l) == ''
}

fn queued_words(id i64, person string) QueuedInput {
	return QueuedInput{
		id:     id
		mode:   'followUp'
		author: InputAuthor{ kind: 'person', person: person, name: 'Anna' }
		parts:  [DraftPiece{ text: 'See ' }, DraftPiece{ text: '@spec', mention: 'ref:7' }]
	}
}

fn test_withdrawal_never_uses_name_or_unknown_reader_and_is_single_use() ! {
	mut rows := QueuedRows{}
	input := queued_words(42, 'anna')
	labels := TranscriptLabels{}
	for view in [Readership{ withdraw: true }, Readership{ reader: 'anna' },
		Readership{ reader: 'ben', withdraw: true }] {
		change := rows.update(view, [input], labels)!
		assert !change.render.any(it.markup.contains('data-queued-edit'))
		if _ := rows.take_back(42, true) {
			assert false
		}
	}
	view := Readership{ reader: 'anna', withdraw: true }
	first := rows.update(view, [input], labels)!
	assert first.render.len == 1
	assert first.render.first().markup.contains('data-queued-edit')
	assert !first.render.first().markup.contains('ref:7')
	for edit in [true, false] {
		ticket := rows.take_back(42, edit)!
		assert ticket > 0 && rows.take_back(42, edit)! == 0
		busy := rows.update(view, [input], labels)!
		assert rows.lines[42].busy
		assert busy.render.len == 1
		assert busy.render.first().markup.contains(' disabled')
		assert rows.resolve(42, ticket, 'busy', '', [])! == TakeBack{}
		assert rows.resolve(42, ticket - 1, 'withdrawn', '', [])! == TakeBack{}
		assert rows.take_back(42, false)! == 0
		assert rows.update(view, [], labels)!.remove == [i64(42)]
		result := rows.resolve(42, ticket, 'withdrawn', '', [DraftPiece{ text: 'local' }])!
		assert result.focus && result.failure == ''
		assert result.draft.map(it.text).join('') == 'See @spec\nlocal'
		assert result.draft[1].mention == 'ref:7'
		assert rows.resolve(42, ticket, 'withdrawn', '', [])! == TakeBack{}
		rows.update(view, [input], labels)!
	}
	gone := rows.resolve(42, rows.take_back(42, true)!, 'gone', '', [])!
	assert gone.failure == labels.gone && !gone.focus
	failed := rows.resolve(42, rows.take_back(42, false)!, 'failed', 'Offline', [])!
	assert failed.failure == 'Offline' && !failed.focus
	late := rows.take_back(42, false)!
	rows.update(Readership{ reader: 'ben', withdraw: true }, [input], labels)!
	assert rows.resolve(42, late, 'withdrawn', '', [])! == TakeBack{}
}

fn test_drawn_body_only_cancels_and_does_not_restore_prompt() ! {
	mut rows := QueuedRows{}
	input := QueuedInput{ ...queued_words(6, 'anna'), drawn: true, body: '<safe>', parts: [DraftPiece{ text: 'model-private' }] }
	change := rows.update(Readership{ reader: 'anna', withdraw: true }, [input], TranscriptLabels{})!
	markup := change.render.first().markup
	assert markup.contains('&lt;safe&gt;') && markup.contains('data-queued-cancel')
	assert !markup.contains('data-queued-edit') && !markup.contains('model-private')
	assert rows.lines[6].item.parts.len == 0
	if _ := rows.take_back(6, true) {
		assert false
	}
	assert rows.resolve(6, rows.take_back(6, false)!, 'withdrawn', '', [])! == TakeBack{}
}

fn test_note_neighbours_are_visible_and_same_author_only() ! {
	mut rows := QueuedRows{}
	view := Readership{ reader: 'ben' }
	l := TranscriptLabels{}
	one := queued_words(0, 'anna')
	hide := QueuedInput{ id: 1, mode: 'steer', kind: 'pi.things.reply', parts: [DraftPiece{ text: 'private' }] }
	two := queued_words(2, 'anna')
	three := queued_words(3, 'ben')
	first := rows.update(view, [one, hide, two, three], l)!
	assert first.order == [i64(0), 2, 3]
	assert !first.render[0].markup.contains('data-queued-note')
	assert first.render[1].markup.contains('data-queued-note')
	assert first.render[2].markup.contains('data-queued-note')
	assert rows.update(view, [one, two, three], l)!.render.len == 0
	if _ := rows.update(view, [one, two, two], l) {
		assert false
	}
	assert rows.update(view, [one, two, three], l)!.render.len == 0
	renamed := Readership{
		reader: 'ben'
		names:  {
			'anna': 'Anne'
		}
	}
	rename := rows.update(renamed, [one, two, three], l)!
	assert rename.render.map(it.id) == [i64(0), 2]
	steer := rows.update(renamed, [one, QueuedInput{ ...two, mode: 'steer' }, three], l)!
	assert steer.render.map(it.id) == [
		i64(0),
		2,
	]
}

fn test_tail_withdrawal_cost_and_render_budget() ! {
	mut rows := QueuedRows{}
	input := []QueuedInput{len: 20, init: queued_words(index, 'anna')}
	view := Readership{ reader: 'ben' }
	l := TranscriptLabels{}
	mut samples := []i64{}
	for _ in 0 .. 101 {
		rows.update(view, input, l)!
		timer := time.new_stopwatch()
		delta := rows.update(view, input[..19], l)!
		samples << timer.elapsed().nanoseconds()
		assert delta.render.map(it.id) == [i64(18)] && delta.remove == [i64(19)]
	}
	samples.sort()
	println('Transcript 101 withdrawals from 20 rows in ns ${samples}')
}

fn test_chat_preference_is_per_reader_per_session_and_version() ! {
	empty := ChatSlot{}
	assert empty.decide('s', '', 3, [], true) == empty
	assert empty.decide('s', 'me', 1, ['other'], false).value == ''
	assert empty.decide('s', 'me', 4, ['a', 'b', 'c', 'd'], false).value == ''
	on := empty.decide('s', 'me', 5, ['a', 'b', 'c', 'd'], false)
	assert on.value == 'chat'
	assert on.decide('s', 'me', 1, ['me'], false).value == 'chat'
	assert on.decide('s', 'me', 1, ['me'], true).value == 'direct'
	assert on.decide('other', 'me', 1, ['me'], false).value == 'direct'
	assert on.decide('s', 'other', 1, ['other'], false).value == 'direct'
	assert ChatSlot{ ...on, version: 2 }.decide('s', 'me', 1, ['me'], false).value == 'direct'
	assert ChatSlot{ ...on, value: 'edited' }.decide('s', 'me', 0, [], false).value == ''
	for access in ['loading', 'failed', ''] {
		assert on.composer(access, true).pending
		for to in ['agent', 'people', 'invalid'] {
			if _ := on.submit(access, true, to) {
				assert false
			}
		}
	}
	if _ := on.submit('shared', false, 'people') {
		assert false
	}
	if _ := on.submit('solo', true, 'people') {
		assert false
	}
	assert on.submit('shared', true, 'people')! == 'people'
	assert on.submit('solo', true, 'agent')! == 'agent'
}

fn test_chat_answer_only_for_the_callers_live_agent_and_person_tick() ! {
	scope := ChatScope{'room', 'agent', 'me', true, [ChatParty{'group', 'team'},
		ChatParty{'person', 'ben'}], {
		'team': ['me', 'ben', 'lee']
	}, {
		'me':  true
		'ben': false
		'lee': true
	}}
	q := ChatQuestion{'room', 'agent', 0, 'team', 2}
	assert scope.answer(q)! == ChatAnswer{true, 3}
	assert scope.answer(ChatQuestion{ ...q, index: 0 })! == ChatAnswer{false, 3}
	assert scope.answer(ChatQuestion{ ...q, index: 1 })! == ChatAnswer{false, 3}
	assert scope.answer(ChatQuestion{ ...q, index: 3 })! == ChatAnswer{false, 3}
	assert scope.answer(ChatQuestion{ ...q, row: 1, group: '', index: 0 })! == ChatAnswer{false, 1}
	for stale in [ChatQuestion{ ...q, row: -1 }, ChatQuestion{ ...q, group: 'other' },
		ChatQuestion{ ...q, row: 1 }, ChatQuestion{ ...q, session: 'other' },
		ChatQuestion{ ...q, thing: 'other' }] {
		assert scope.answer(stale)! == ChatAnswer{}
	}
	assert ChatScope{ ...scope, grant: false }.answer(q)! == ChatAnswer{}
	if _ := ChatScope{ ...scope, reader: '' }.answer(q) {
		assert false
	}
	assert json2.encode(scope.answer(q)!) == '{"sends":true,"size":3}'
}

fn test_group_checks_double_stop_at_witness_and_release_shrunk_prefixes() ! {
	mut checks := ChatChecks{}
	parties := [ChatParty{'person', 'me'}, ChatParty{'agent', 'agent'}, ChatParty{'group', 'team'}]
	mut answers := map[i64]ChatAnswer{}
	for width in [1, 2, 4, 5] {
		p := checks.plan('room', 'agent', 'me', parties, answers)!
		assert p.access == 'loading'
		assert checks.held().len == width
		for h in p.hold { answers[h.id] = ChatAnswer{false, 5} }
	}
	assert checks.plan('room', 'agent', 'me', parties, answers)!.access == 'solo'
	old := checks.held()
	answers[old[2].id] = ChatAnswer{true, 5}
	partial := checks.plan('room', 'agent', 'me', parties, answers)!
	assert partial.release == [old[3].id, old[4].id]
	assert checks.plan('room', 'agent', 'me', parties, answers)!.access == 'shared'
	answers[old[0].id] = ChatAnswer{false, 1}
	shrunk := checks.plan('room', 'agent', 'me', parties, answers)!
	assert shrunk.release == [old[1].id, old[2].id]
	assert checks.plan('room', 'agent', 'me', parties, answers)!.access == 'solo'
	swapped := checks.plan('other', 'agent', 'me', parties, answers)!
	assert swapped.hold.first().id > old.last().id
	assert swapped.release == [old[0].id]
	assert checks.plan('other', 'agent', 'me', parties, answers)!.access == 'loading'
}

fn test_replaced_share_row_and_logout_invalidate_in_flight_checks() ! {
	mut checks := ChatChecks{}
	ben := [ChatParty{'person', 'ben'}]
	lee := [ChatParty{'person', 'lee'}]
	initial := checks.plan('room', 'agent', 'anna', ben, {})!
	first := initial.hold.first().id
	answers := {
		first: ChatAnswer{true, 1}
	}
	assert checks.plan('room', 'agent', 'anna', ben, answers)!.access == 'shared'
	changed := checks.plan('room', 'agent', 'anna', lee, answers)!
	assert changed.release == [first]
	assert changed.access == 'loading' && changed.hold.len == 1
	assert checks.plan('room', 'agent', 'anna', lee, answers)!.access == 'loading'
	assert checks.plan('room', 'agent', '', lee, answers)!.release == [changed.hold.first().id]
	assert checks.held().len == 0
}
