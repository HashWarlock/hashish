module durable

import hashish.internal.model { encode, field }
import json2
import math
import time

struct SignalSamples {
	revision    string
	definitions []SignalDefinitionSample
	deliveries  []SignalDeliverySample
	reads       []SignalReadSample
	sleeps      []SignalSleepSample
	submissions []SignalSubmissionSample
}

struct SignalDefinitionSample {
	name    string
	version int
	key     string
	defined bool
	listed  bool
}

struct SignalDeliverySample {
	state     TaskGraphState
	found     bool
	abort     bool
	signal    string
	key       string
	value     json2.Any = json2.null
	nonfinite string
	now       f64
	memos     map[string]json2.Any
	result    string
	changed   bool
	expected  map[string]json2.Any
}

struct SignalReadSample {
	migration string
	memos     map[string]json2.Any
	failed    bool
	kind      string
	value     json2.Any = json2.null
}

struct SignalSleepSample {
	state    TaskGraphState
	now      f64
	memos    map[string]json2.Any
	accepted bool
	due      bool
	reason   string
	signal   string
	key      string
	delta    map[string]json2.Any
}

struct SignalSubmissionSample {
	value   map[string]json2.Any
	settled bool
	result  string
}

// These callbacks match the two obj({text: str()}) schemas in the oracle.
// test.open and version 3 admit additional JSON fields, including arrays.
fn oracle_signal_open(value json2.Any) bool {
	return value is map[string]json2.Any && field(value.as_map(), 'text') is string
}

fn oracle_signal_answer(value json2.Any) bool {
	return oracle_signal_open(value) && value.as_map().len == 1
}

fn oracle_signal_value(sample SignalDeliverySample) json2.Any {
	if sample.nonfinite == '' { return sample.value }
	n := match sample.nonfinite {
		'NaN' { math.nan() }
		'Infinity' { math.inf(1) }
		'-Infinity' { math.inf(-1) }
		else { panic('Unexpected signal number') }
	}
	mut obj := sample.value.as_map().clone()
	obj['extra'] = [json2.Any(n)]
	return obj
}

fn oracle_signal_token(migration string) !SignalToken {
	base := SignalDefinition{
		name:     'test.answer'
		version:  3
		validate: oracle_signal_open
	}
	if migration == 'none' { return define_signal(base)! }
	return define_signal(SignalDefinition{
		...base
		migrate: fn [migration] (value json2.Any, from int) !json2.Any {
			match migration {
				'upgrade' { return {'text': json2.Any(value.str() + ' v' + from.str())} }
				'throws' { return error('migration rejected') }
				'wrong' { return {'text': json2.Any(from)} }
				'nonfinite' { return {'text': json2.Any('old'), 'other': math.inf(1)} }
				else { panic('Unexpected signal migration') }
			}
		}
	})!
}

fn test_signals_match_pinned_pi_decisions_and_memo_writes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-signals.json').to_string()
	samples := json2.decode[SignalSamples](raw, strict: true)!
	assert samples.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [samples.definitions.len, samples.deliveries.len, samples.reads.len, samples.sleeps.len,
		samples.submissions.len] == [14, 90, 35, 99, 101]
	timer := time.new_stopwatch()
	for i, sample in samples.definitions {
		token := define_signal(SignalDefinition{
			name:     sample.name
			version:  sample.version
			validate: oracle_signal_answer
		}) or {
			assert !sample.defined && !sample.listed, i.str()
			continue
		}
		assert sample.defined && token.name == sample.name && token.version == sample.version, i.str()
		listed := token.key(sample.key) or {
			assert !sample.listed, i.str()
			continue
		}
		assert sample.listed && listed == TaskGraphSignal{sample.name, sample.key}, i.str()
	}
	answer := define_signal(SignalDefinition{name: 'test.answer', version: 1, validate: oracle_signal_answer})!
	open := define_signal(SignalDefinition{name: 'test.open', version: 1, validate: oracle_signal_open})!
	for i, sample in samples.deliveries {
		token := if sample.signal == open.name { open } else { answer }
		assert token.name == sample.signal
		target := SignalTarget{
			found:           sample.found
			state:           sample.state
			abort_requested: sample.abort
			memos:           sample.memos
		}
		before := encode(sample.memos)
		out := deliver_signal(target, token, sample.key, oracle_signal_value(sample), sample.now)!
		assert out.result == sample.result && out.changed == sample.changed, i.str()
		assert encode(out.memos) == encode(sample.expected), i.str()
		assert encode(sample.memos) == before, i.str()
	}
	for i, sample in samples.reads {
		token := oracle_signal_token(sample.migration)!
		before := encode(sample.memos)
		read := read_signal(sample.memos, token, 'a') or {
			assert sample.failed && encode(sample.memos) == before, i.str()
			continue
		}
		assert !sample.failed && read.kind == sample.kind && read.value == sample.value, i.str()
		assert encode(sample.memos) == before, i.str()
	}
	for i, sample in samples.sleeps {
		before := encode(sample.memos)
		// Admission checks a new sleep. Due and wake also operate on an
		// existing sleep whose memo could have expired since admission.
		if _ := check_sleep(sample.state, sample.memos) {
			assert sample.accepted, i.str()
		} else {
			assert !sample.accepted, i.str()
		}
		assert sleep_due(sample.state, sample.memos, sample.now)! == sample.due, i.str()
		wake := sleep_wake(sample.state, sample.memos, sample.now)!
		assert wake.reason == sample.reason && wake.signal == sample.signal && wake.key == sample.key, i.str()
		assert encode(wake.memos) == encode(sample.delta), i.str()
		assert encode(sample.memos) == before, i.str()
	}
	settled := submission_settled()
	assert settled.name == 'pi.submission-settled' && settled.version == 1
	active := TaskGraphState{status: 'running'}
	for i, sample in samples.submissions {
		assert is_settled(sample.value) == sample.settled, i.str()
		out := deliver_signal(SignalTarget{state: active}, settled, 'notify', sample.value, 1700000000123)!
		assert out.result == sample.result && out.changed == (sample.result == 'delivered'), i.str()
		if !out.changed {
			assert out.memos.len == 0, i.str()
			continue
		}
		read := read_signal(out.memos, settled, 'notify')!
		assert read.kind == 'value' && read.value == json2.Any(sample.value), i.str()
		target := SignalTarget{state: active, memos: out.memos}
		assert deliver_signal(target, settled, 'notify', sample.value, 1700000000123)!.result == 'duplicate', i.str()
	}
	println('Vroom signals replayed 339 cases in ${timer.elapsed().nanoseconds()} ns')
}
