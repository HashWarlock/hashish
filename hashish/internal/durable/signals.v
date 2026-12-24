module durable

// Pi packages/durable/src/signals.ts (MIT, docs/vroom/PI-LICENSE).
// The host supplies trusted V validators and migrations. A stored memo
// carries only JSON and its schema version, never executable behavior.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import math

pub struct SignalDefinition {
pub:
	name     string
	version  int
	validate ?fn (json2.Any) bool
	migrate  ?fn (json2.Any, int) !json2.Any
}

pub struct SignalToken {
	definition SignalDefinition
pub:
	name    string
	version int
}

fn signal_name(name string) bool {
	return name != '' && !name.contains('/') && utf8.validate_str(name)
}

pub fn define_signal(definition SignalDefinition) !SignalToken {
	if !signal_name(definition.name) || definition.version < 1 || definition.validate == none {
		return error('Invalid signal definition')
	}
	return SignalToken{definition, definition.name, definition.version}
}

fn (token SignalToken) defined() bool {
	return token.version > 0 && token.name == token.definition.name
		&& token.version == token.definition.version && token.definition.validate != none
}

pub fn (token SignalToken) key(key string) !TaskGraphSignal {
	if !token.defined() || key == '' || !utf8.validate_str(key) { return error('Invalid signal key') }
	return TaskGraphSignal{token.name, key}
}

pub fn signal_memo_name(signal string, key string) string {
	return 'pi.signal.' + signal + '/' + key
}

fn (token SignalToken) accepts(value json2.Any) bool {
	check := token.definition.validate or { return false }
	mut budget := JsonlBudget{}
	return budget.accepts(value, 0) && check(tail_snapshot(value))
}

pub fn is_settled(record map[string]json2.Any) bool {
	return str_field(record, 'status') in ['done', 'unanswered']
}

fn signal_integer(value json2.Any) bool {
	return match value {
		f32, f64 { math.trunc(value.f64()) == value.f64() }
		i8, i16, i32, int, i64, u8, u16, u32, u64 { true }
		else { false }
	}
}

// The submission itself is open to additional fields. notify has a
// closed shape. The validator runs only after the finite JSON check.
fn settled_value(value json2.Any) bool {
	if value !is map[string]json2.Any { return false }
	record := value.as_map()
	kind := str_field(record, 'type')
	if kind !in ['input', 'write', 'continue'] || !is_settled(record)
		|| !signal_integer(field(record, 'id')) || !signal_integer(field(record, 'conversationId'))
		|| ('requestId' in record && field(record, 'requestId') !is string) {
		return false
	}
	if notify := record['notify'] {
		if notify !is map[string]json2.Any || notify.as_map().len != 2
			|| !signal_integer(field(notify.as_map(), 'taskId')) || field(notify.as_map(), 'key') !is string {
			return false
		}
	}
	if str_field(record, 'status') == 'unanswered' {
		return field(record, 'reason') is string
			&& (kind != 'input' || 'entry' !in record || signal_integer(field(record, 'entry')))
	}
	return (kind == 'continue' || signal_integer(field(record, 'entry')))
		&& (kind == 'write' || signal_integer(field(record, 'answer')))
}

pub fn submission_settled() SignalToken {
	definition := SignalDefinition{
		name:     'pi.submission-settled'
		version:  1
		validate: settled_value
	}
	return SignalToken{definition, definition.name, definition.version}
}

pub struct SignalTarget {
pub:
	found           bool = true
	state           TaskGraphState
	abort_requested bool
	memos           map[string]json2.Any
}

pub struct SignalDelivery {
pub:
	result  string
	changed bool
	// Full new memo set only when changed. Commit with the task record.
	memos map[string]json2.Any
}

pub struct SignalState {
pub:
	kind  string // Empty for absent, otherwise value or expired.
	value json2.Any = json2.null
}

struct SignalMemo {
	present  bool
	expired  bool
	consumed bool
	version  int
	value    json2.Any = json2.null
}

fn signal_memo(memos map[string]json2.Any, name string) !SignalMemo {
	raw := memos[name] or { return SignalMemo{} }
	mut budget := JsonlBudget{}
	if raw !is map[string]json2.Any || !budget.accepts(raw, 0) {
		return error('Invalid stored signal')
	}
	memo := raw.as_map()
	if memo.len == 1 && field(memo, 'expired') == json2.Any(true) {
		return SignalMemo{present: true, expired: true}
	}
	version := number(field(memo, 'version'))!
	consumed := field(memo, 'consumed') == json2.Any(true)
	if version < 1 || 'value' !in memo || memo.len != 2 + int(consumed) {
		return error('Invalid stored signal')
	}
	return SignalMemo{present: true, consumed: consumed, version: version, value: field(memo, 'value')}
}

fn signal_deadline(state TaskGraphState, now f64) !bool {
	if math.is_nan(now) || math.is_inf(now, 0) { return error('Invalid signal clock') }
	if until := state.until {
		if until < 0 || math.is_nan(until) || math.is_inf(until, 0) {
			return error('Invalid signal deadline')
		}
		return until <= now
	}
	return false
}

fn expired_signal() json2.Any {
	return {'expired': json2.Any(true)}
}

pub fn deliver_signal(target SignalTarget, token SignalToken, key string, value json2.Any, now f64) !SignalDelivery {
	state := target.state
	admission := contracts.signal_target(target.found, state.status, target.abort_requested)
	if admission == 0 { return SignalDelivery{result: 'not_found'} }
	if admission == 1 { return SignalDelivery{result: 'closed'} }
	if !token.defined() { return error('Undefined signal token') }
	valid := key != '' && utf8.validate_str(key) && token.accepts(value)
	name := signal_memo_name(token.name, key)
	stored := if valid { signal_memo(target.memos, name)! } else { SignalMemo{} }
	late := valid && !stored.present && state.status == 'sleeping'
		&& state.signals.any(it.signal == token.name && it.key == key) && signal_deadline(state, now)!
	decision := contracts.signal_delivery(valid, stored.expired, stored.present, late)
	if decision == 0 { return SignalDelivery{result: 'invalid'} }
	if decision == 1 { return SignalDelivery{result: 'closed'} }
	if decision == 2 { return SignalDelivery{result: 'duplicate'} }
	mut next := target.memos.clone()
	if decision == 3 {
		next[name] = expired_signal()
	} else {
		next[name] = {'version': json2.Any(token.version), 'value': value}
	}
	mut budget := JsonlBudget{}
	if !budget.accepts(next, 0) { return error('Invalid or oversized signal memos') }
	return SignalDelivery{
		result:  if decision == 3 { 'closed' } else { 'delivered' }
		changed: true
		memos:   tail_snapshot(next).as_map()
	}
}

// A consumed value remains readable. Migration never rewrites history.
pub fn read_signal(memos map[string]json2.Any, token SignalToken, key string) !SignalState {
	token.key(key)!
	stored := signal_memo(memos, signal_memo_name(token.name, key))!
	if !stored.present { return SignalState{} }
	if stored.expired { return SignalState{kind: 'expired'} }
	if stored.version > token.version { return error('Stored signal version is newer than the token') }
	if stored.version == token.version {
		if !token.accepts(stored.value) { return error('Invalid stored signal value') }
		return SignalState{kind: 'value', value: tail_snapshot(stored.value)}
	}
	migrate := token.definition.migrate or { return error('Missing signal migration') }
	value := migrate(tail_snapshot(stored.value), stored.version) or { return error('Signal migration failed') }
	if !token.accepts(value) { return error('Invalid migrated signal value') }
	return SignalState{kind: 'value', value: tail_snapshot(value)}
}

fn listed_memo(wait TaskGraphSignal) !string {
	if !signal_name(wait.signal) || wait.key == '' || !utf8.validate_str(wait.key) {
		return error('Invalid signal wait')
	}
	return signal_memo_name(wait.signal, wait.key)
}

pub fn check_sleep(state TaskGraphState, memos map[string]json2.Any) ! {
	if state.status != 'sleeping' || (state.until == none && state.signals.len == 0) {
		return error('Expected a sleep deadline or signal')
	}
	signal_deadline(state, 0)!
	for wait in state.signals {
		memo := signal_memo(memos, listed_memo(wait)!)!
		if memo.expired || memo.consumed { return error('Signal already expired or consumed') }
	}
}

pub struct SignalWake {
pub:
	reason string // Empty while waiting, otherwise signal, time or expired.
	signal string
	key    string
	// Delta only. Merge with existing memos in the waking transaction.
	memos map[string]json2.Any
}

fn wake_choice(state TaskGraphState, memos map[string]json2.Any, now f64) !(int, int) {
	if state.status != 'sleeping' { return error('Expected a sleeping task') }
	due := signal_deadline(state, now)!
	for i, wait in state.signals {
		memo := signal_memo(memos, listed_memo(wait)!)!
		if memo.present && !memo.expired && !memo.consumed {
			return contracts.signal_wake(true, due, true), i
		}
	}
	return contracts.signal_wake(false, due, state.signals.len > 0), -1
}

pub fn sleep_due(state TaskGraphState, memos map[string]json2.Any, now f64) !bool {
	choice, _ := wake_choice(state, memos, now)!
	return choice != 0
}

pub fn sleep_wake(state TaskGraphState, memos map[string]json2.Any, now f64) !SignalWake {
	choice, index := wake_choice(state, memos, now)!
	if choice == 0 { return SignalWake{} }
	if choice == 2 { return SignalWake{reason: 'time'} }
	if choice == 1 {
		wait := state.signals[index]
		name := listed_memo(wait)!
		mut consumed := tail_snapshot(memos[name]!).as_map()
		consumed['consumed'] = true
		return SignalWake{
			reason: 'signal'
			signal: wait.signal
			key:    wait.key
			memos:  {name: json2.Any(consumed)}
		}
	}
	mut expired := map[string]json2.Any{}
	for wait in state.signals {
		name := listed_memo(wait)!
		if name !in memos { expired[name] = expired_signal() }
	}
	return SignalWake{reason: 'expired', memos: expired}
}
