module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import math
import time

fn signal_test_text(v json2.Any) bool {
	return v is string
}

fn signal_test_token() !SignalToken {
	return define_signal(SignalDefinition{name: 'example.answer', version: 1, validate: signal_test_text})!
}

fn test_signal_definitions_and_private_validator_identity() ! {
	for definition in [
		SignalDefinition{name: '', version: 1, validate: signal_test_text},
		SignalDefinition{name: 'one/two', version: 1, validate: signal_test_text},
		SignalDefinition{name: '\xc3', version: 1, validate: signal_test_text},
		SignalDefinition{name: 'n', version: 0, validate: signal_test_text},
		SignalDefinition{name: 'n', version: -1, validate: signal_test_text},
		SignalDefinition{name: 'n', version: 1},
	] {
		if _ := define_signal(definition) { assert false }
	}
	token := signal_test_token()!
	assert token.key('k/a')! == TaskGraphSignal{token.name, 'k/a'}
	assert signal_memo_name(token.name, 'k/a') == 'pi.signal.example.answer/k/a'
	for key in ['', '\xc3'] {
		if _ := token.key(key) { assert false }
	}
	for bad in [SignalToken{}, SignalToken{...token, name: 'other'}, SignalToken{...token, version: 2}] {
		if _ := bad.key('valid') { assert false }
		if _ := deliver_signal(SignalTarget{}, bad, 'valid', json2.Any('test'), 1) { assert false }
	}
}

fn test_signal_target_and_json_boundary_precede_validation() ! {
	calls := chan int{cap: 20}
	token := define_signal(SignalDefinition{
		name: 'typed'
		version: 1
		validate: fn [calls] (value json2.Any) bool {
			calls <- 1
			return value is string
		}
	})!
	for status in ['terminal', 'completing', 'running'] {
		state := TaskGraphState{status: status}
		target := SignalTarget{state: state, abort_requested: status == 'running'}
		missing := deliver_signal(SignalTarget{...target, found: false}, token, '', json2.null, 2)!
		assert missing.result == 'not_found' && !missing.changed
		closed := deliver_signal(target, token, 'k', json2.Any('abc'), 2)!
		assert closed.result == 'closed' && !closed.changed
	}
	target := SignalTarget{state: TaskGraphState{status: 'pending'}}
	for raw in [json2.Any(math.nan()), math.inf(1), math.inf(-1), time.now(), '\xc3'] {
		value := json2.Any([json2.Any({'nested': raw})])
		bad := deliver_signal(target, token, 'k', value, 0)!
		assert !bad.changed && bad.result == 'invalid' && bad.memos.len == 0
	}
	mut deep := json2.Any('leaf')
	for _ in 0 .. 65 { deep = json2.Any([deep]) }
	assert deliver_signal(target, token, 'k', deep, 0)!.result == 'invalid'
	assert deliver_signal(target, token, '', json2.Any('abc'), 0)!.result == 'invalid'
	assert calls.len == 0
	delivered := deliver_signal(target, token, 'k', json2.Any('abc'), 0)!
	assert delivered.result == 'delivered' && delivered.changed
	assert calls.len == 1
	duplicate := SignalTarget{...target, memos: delivered.memos}
	assert deliver_signal(duplicate, token, 'k', json2.Any(5), 0)!.result == 'invalid'
	assert deliver_signal(duplicate, token, 'k', json2.Any('other'), 0)!.result == 'duplicate'
	assert calls.len == 3
}

fn test_signal_order_deadline_coincidence_and_one_shot_memos() ! {
	token := signal_test_token()!
	a, b := token.key('first')!, token.key('second')!
	key_a := signal_memo_name(a.signal, a.key)
	key_b := signal_memo_name(b.signal, b.key)
	state := TaskGraphState{status: 'sleeping', until: f64(4.25), signals: [a, a, b]}
	other := {'unscheduled': json2.Any(true)}
	target := SignalTarget{state: TaskGraphState{status: 'pending'}, memos: other}
	// A value may arrive before installation of the wait. Signal order,
	// not delivery order, determines which value the wake consumes.
	second := deliver_signal(target, token, b.key, json2.Any('B'), 1)!
	first := deliver_signal(SignalTarget{state: state, memos: second.memos}, token, a.key,
		json2.Any('A'), 2)!
	assert other.len == 1 && second.memos.len == 2 && first.memos.len == 3
	assert field(first.memos, 'unscheduled') == json2.Any(true)
	check_sleep(state, first.memos)!
	assert sleep_due(state, first.memos, 2)!
	wake := sleep_wake(state, first.memos, 4.25)!
	assert wake.reason == 'signal' && wake.signal == a.signal && wake.key == a.key
	assert wake.memos.len == 1 && key_a in wake.memos
	assert 'consumed' !in field(first.memos, key_a).as_map()
	assert field(field(wake.memos, key_a).as_map(), 'consumed') == json2.Any(true)
	mut merged := first.memos.clone()
	merged[key_a] = field(wake.memos, key_a)
	if _ := check_sleep(state, merged) { assert false }
	assert read_signal(merged, token, a.key)!.value == json2.Any('A')
	again := deliver_signal(SignalTarget{state: state, memos: merged}, token, a.key, json2.Any('X'), 5)!
	assert again.result == 'duplicate' && !again.changed
	remaining := TaskGraphState{status: 'sleeping', signals: [b]}
	check_sleep(remaining, merged)!
	next := sleep_wake(remaining, merged, 5)!
	assert next.reason == 'signal' && next.key == b.key
	merged[key_b] = field(next.memos, key_b)
	assert !sleep_due(remaining, merged, 5)!
	assert sleep_wake(remaining, merged, 5)!.reason == ''
	elapsed := sleep_wake(state, merged, 5)!
	assert elapsed.reason == 'expired' && elapsed.memos.len == 0
}

fn test_signal_expiry_closes_only_listed_empty_keys() ! {
	token := signal_test_token()!
	empty := map[string]json2.Any{}
	if _ := check_sleep(TaskGraphState{status: 'sleeping'}, empty) { assert false }
	timer := TaskGraphState{status: 'sleeping', until: f64(0)}
	check_sleep(timer, empty)!
	assert sleep_wake(timer, empty, 0)!.reason == 'time'
	for bad in [f64(-1), math.nan(), math.inf(1)] {
		if _ := check_sleep(TaskGraphState{...timer, until: bad}, empty) { assert false }
	}
	state := TaskGraphState{status: 'sleeping', until: f64(9), signals: [token.key('a')!, token.key('b')!]}
	assert !sleep_due(state, empty, 8.9)!
	assert sleep_due(state, empty, 9)!
	target := SignalTarget{state: state}
	late := deliver_signal(target, token, 'a', json2.Any('late'), 9)!
	assert late.result == 'closed' && late.changed && late.memos.len == 1
	assert read_signal(late.memos, token, 'a')!.kind == 'expired'
	if _ := check_sleep(state, late.memos) { assert false }
	assert read_signal(late.memos, token, 'b')!.kind == ''
	copy := SignalTarget{...target, memos: late.memos}
	closed := deliver_signal(copy, token, 'a', json2.Any('later'), 10)!
	assert closed.result == 'closed' && !closed.changed
	outside := deliver_signal(copy, token, 'c', json2.Any('other'), 10)!
	assert outside.result == 'delivered' && outside.memos.len == 2
	wake := sleep_wake(state, outside.memos, 10)!
	assert wake.reason == 'expired' && wake.memos.len == 1
	assert read_signal(wake.memos, token, 'b')!.kind == 'expired'
	assert read_signal(outside.memos, token, 'b')!.kind == ''
}

fn test_signal_versions_checked_migrations_and_malformed_storage() ! {
	old := signal_test_token()!
	base := SignalDefinition{
		name: old.name
		version: 3
		validate: fn (v json2.Any) bool { return v is map[string]json2.Any && field(v.as_map(), 'n') is string }
	}
	current := define_signal(SignalDefinition{
		...base
		migrate: fn (v json2.Any, version int) !json2.Any {
			assert version == 1
			return {'n': v}
		}
	})!
	saved := deliver_signal(SignalTarget{}, old, 'k', json2.Any('3'), 1)!.memos
	before := encode(saved)
	value := read_signal(saved, current, 'k')!
	assert value.kind == 'value' && str_field(value.value.as_map(), 'n') == '3'
	assert encode(saved) == before
	newer := deliver_signal(SignalTarget{}, current, 'k', value.value, 1)!.memos
	if _ := read_signal(newer, old, 'k') { assert false }
	for bad in [
		base,
		SignalDefinition{...base, migrate: fn (_ json2.Any, _ int) !json2.Any { return error('private') }},
		SignalDefinition{...base, migrate: fn (_ json2.Any, _ int) !json2.Any { return json2.Any(1) }},
		SignalDefinition{...base, migrate: fn (_ json2.Any, _ int) !json2.Any { return {'n': json2.Any('x'), 'bad': time.now()} }},
	] {
		if _ := read_signal(saved, define_signal(bad)!, 'k') {
			assert false
		} else {
			assert !err.msg().contains('private')
		}
	}
	name := signal_memo_name(old.name, 'k')
	for invalid in ['null','{}','{"version":1}','{"version":0,"value":"a"}',
		'{"expired":false}','{"expired":true,"value":2}','{"version":1,"value":"a","consumed":false}',
		'{"version":1,"value":"a","extra":true}','{"version":4294967297,"value":"a"}'] {
		if _ := read_signal({name: parse_json(invalid)!}, old, 'k') { assert false, invalid }
	}
}

fn test_signal_json_null_is_a_value_and_submission_variants_are_open() ! {
	nullable := define_signal(SignalDefinition{
		name: 'null'
		version: 1
		validate: fn (v json2.Any) bool { return v is json2.Null }
	})!
	memos := deliver_signal(SignalTarget{}, nullable, 'toString', json2.null, 0)!.memos
	item := read_signal(memos, nullable, 'toString')!
	assert item.kind == 'value' && item.value is json2.Null
	token := submission_settled()
	assert token.name == 'pi.submission-settled' && token.version == 1
	for status in ['done', 'unanswered'] {
		for kind in ['input', 'write', 'continue'] {
			mut record := parse_json('{"id":0,"conversationId":-1,"notify":{"taskId":8,"key":"k"},"extra":true}')!.as_map()
			record['type'] = kind
			record['status'] = status
			assert is_settled(record)
			assert deliver_signal(SignalTarget{}, token, 'k', record, 0)!.result == 'invalid'
			if status == 'unanswered' {
				record['reason'] = 'withdrawn'
			} else {
				if kind != 'continue' { record['entry'] = 1 }
				if kind != 'write' { record['answer'] = 2 }
			}
			assert deliver_signal(SignalTarget{}, token, 'k', record, 0)!.result == 'delivered'
			record['notify'] = parse_json('{"taskId":8,"key":"k","extra":true}')!
			assert deliver_signal(SignalTarget{}, token, 'k', record, 0)!.result == 'invalid'
		}
	}
	assert !is_settled({'status': json2.Any('queued')})
}
