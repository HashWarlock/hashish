module roomregistry

import json2
import os
import time

struct ShortcutAccess {
mut:
	read      bool = true
	invoke    bool = true
	callbacks int
}

fn (mut policy ShortcutAccess) registry() !Registry {
	return open('sha256:' + 'a'.repeat(64), 'billing', '00000000-0000-0000-0000-000000000001',
		.commands, fn [mut policy] (q Check) Grant {
			active := match q.action {
				'read' { policy.read }
				'invoke' { policy.invoke }
				'register' { true }
				else { false }
			}
			return Grant{true, true, active, 1, time.now().unix_milli() + 60000}
		})
}

struct KeyNameFixture {
	input string
	text  string
	mac   string
	other string
}

struct PressFixture {
	key     string
	code    string
	held    string
	apple   bool
	elapsed int
	kind    string
	text    string
	pending bool
}

struct LayerFixture {
	apple    bool
	commands map[string][]string
	rules    KeyRules
	keys     [][]string
	problems [][]string
}

struct KeyFixture {
	revision string
	tests    []string
	names    []KeyNameFixture
	presses  []PressFixture
	layers   []LayerFixture
}

fn key_fixture() !KeyFixture {
	return json2.decode[KeyFixture]($embed_file('testdata/pi-shortcuts.json').to_string())
}

fn keyboard_cases(example LayerFixture) ! {
	mut entries := []Entry{}
	for command in ['split', 'move', 'open', 'empty'] {
		entries << Entry{ item: Item{ key: command, reference: command, keys: example.commands[command] } }
	}
	table := key_table(View{ entries: entries }, example.rules, example.apple)!
	assert table.keys.map([it.command, it.layer, it.text, it.label]) == example.keys
	assert table.problems.map([it.command, it.layer]) == example.problems
}

fn test_shortcuts_replay_names_recording_and_bindings() ! {
	ref := key_fixture()!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.tests.len == 19 && ref.names.len == 66 && ref.presses.len == 156 && ref.layers.len == 14
	for sample in ref.names {
		if sample.text == '' {
			assert !valid_binding(sample.input)
			continue
		}
		assert shortcut_text(sample.input)! == sample.text
		assert shortcut_label(sample.input, true)! == sample.mac
		assert shortcut_label(sample.input, false)! == sample.other
	}
	for ex in ref.presses {
		previous := if ex.elapsed < 0 {
			ShortcutRecording{}
		} else {
			ShortcutRecording{'recorded', 'mod+k', true, 10}
		}
		event := ShortcutPress{ex.key, ex.code, ex.held.contains('M'), ex.held.contains('C'), ex.held.contains('A'), ex.held.contains('S'), ex.held.contains('I'), false, ex.elapsed + 10}
		rec := record_shortcut(previous, event, ex.apple)!
		assert [rec.kind, rec.text, rec.pending.str()] == [ex.kind, ex.text, ex.pending.str()], ex.str()
	}
	for example in ref.layers { keyboard_cases(example)! }
}

fn test_shortcut_rechecks_authority_after_key_preview_and_before_releasing_output() ! {
	mut policy := &ShortcutAccess{}
	r := policy.registry()!
	defer { r.close() or {} }
	owner := Owner{'tiles', ''}
	first := Item{ key: 'open', reference: 'open', keys: ['mod+k'] }
	move := Item{ key: 'move', reference: 'move', keys: ['mod+k m'] }
	handle := r.register(owner, [first, move])!
	rules := KeyRules{
		person: {
			'move': KeyChange{ add: ['mod+[KeyK]'] }
		}
	}
	assert r.bindings(rules, false)!.keys[0].command == 'move'
	start := ShortcutPress{ key: 'k', code: 'KeyK', ctrl: true, at_ms: 100 }
	finish := ShortcutPress{ key: 'm', code: 'KeyM', at_ms: 1100 }
	run := fn (entry Entry) !json2.Any { return entry.item.reference }
	assert r.shortcut(rules, false, [start], run)!.str() == 'move'
	assert r.shortcut(KeyRules{}, false, [start], run)!.str() == 'open'
	assert r.shortcut(rules, false, [start, finish], run)!.str() == 'move'
	assert r.shortcut(rules, false, [ShortcutPress{ ...start, key: 'ж' }], run)!.str() == 'move'
	for presses in [[ShortcutPress{ ...start, composing: true }],
		[ShortcutPress{ ...start, prevented: true }], [ShortcutPress{ ...start, shift: true }],
		[start, ShortcutPress{ ...finish, at_ms: 1101 }],
		[start, ShortcutPress{ ...finish, at_ms: 99 }], [start, finish, finish]] {
		if _ := r.shortcut(rules, false, presses, run) {
			assert false
		}
	}
	if _ := r.shortcut(rules, true, [start], run) {
		assert false
	}
	policy.invoke = false
	if _ := r.shortcut(rules, false, [start], fn [mut policy] (_ Entry) !json2.Any {
		policy.callbacks++
		return 'denied'
	}) {
		assert false
	}
	assert policy.callbacks == 0
	policy.invoke = true
	if _ := r.shortcut(rules, false, [start], fn [handle, first] (_ Entry) !json2.Any {
		handle.replace([first])!
		return 'stale output'
	}) {
		assert false
	}
	assert r.shortcut(rules, false, [start], run)!.str() == 'open'
	policy.read = false
	if _ := r.shortcut(rules, false, [start], run) {
		assert false
	}
	if _ := r.bindings(rules, false) {
		assert false
	}
	policy.read = true
	assert r.shortcut(rules, false, [start], run)!.str() == 'open'
}

fn test_shortcut_ignores_stale_prefixes_and_recovers_from_invalid_overrides() ! {
	p := ShortcutPress{ key: 's', code: 'KeyS', at_ms: 2 }
	before := ShortcutRecording{'recorded', 'mod+k', true, 3}
	assert record_shortcut(before, p, false)!.kind == 'leave'
	for text in ['a'.repeat(129), 'a b c', 'k\x00', 'mod+[Key/1]', 'ctrl+ctrl+k'] {
		if _ := shortcut_text(text) {
			assert false
		}
		if _ := record_shortcut(ShortcutRecording{ ...before, text: text }, p, false) {
			assert false
		}
	}
	mut policy := &ShortcutAccess{}
	r := policy.registry()!
	defer { r.close() or {} }
	r.register(Owner{'tiles', ''}, [Item{ key: 'open', reference: 'open', keys: ['mod+k'] }])!
	rules := KeyRules{
		admin: {
			'open': KeyChange{ remove: ['mod+k'], add: []string{len: 33, init: 'alt+k'} }
		}
	}
	checked := r.bindings(rules, false)!
	assert checked.keys[0].text == 'mod+k'
	assert checked.problems == [KeyProblem{'open', 'admin'}]
}

fn test_shortcut_benchmark() ! {
	if os.getenv('HASHISH_SHORTCUT_BENCH') != '1' { return }
	ref := key_fixture()!
	mut times := []i64{}
	for i in 0 .. 110 {
		start := time.new_stopwatch()
		for layer in ref.layers { keyboard_cases(layer)! }
		elapsed := start.elapsed().nanoseconds()
		if i >= 10 { times << elapsed }
	}
	mut ordered := times.clone()
	ordered.sort()
	println(json2.encode({
		'tables': json2.Any(ref.layers.len)
		'p50Ns':  ordered[49]
		'p95Ns':  ordered[94]
		'p99Ns':  ordered[98]
		'ns':     times.map(json2.Any(it))
	}))
}
