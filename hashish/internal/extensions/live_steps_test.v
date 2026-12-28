module extensions

import json2
import time

const thought_signal = '\x1e{"protocol":1,"name":"ext.model-local","model":"demo","thinking":true}\n'
const live_text = '\x1e{"protocol":1,"name":"ext.model-local","model":"demo","delta":"OK"}\n'

fn live_worker() ModelStream {
	return ModelStream{
		name:           'ext.model-local'
		expected_model: 'demo'
		offer_thinking: true
	}
}

fn test_signal_is_bound_single_coalesced_and_excluded_from_first_text() ! {
	seen := chan string{cap: 5}
	mut stream := ModelStream{
		...live_worker()
		thinking:    fn [seen] () ! { seen <- 'status' }
		publish:     fn [seen] (_ string, text string) ! { seen <- text }
		first_delta: fn [seen] () { seen <- 'first' }
	}
	for i in 0 .. thought_signal.len {
		assert stream.consume(thought_signal[i..i + 1], time.millisecond)! == ''
	}
	stream.consume('', 100 * time.millisecond)!
	assert stream.count == 0 && seen.len == 0
	stream.consume('', 101 * time.millisecond)!
	assert seen.len == 1
	one := <-seen
	assert one == 'status'
	stream.consume('', 300 * time.millisecond)!
	assert seen.len == 0
	stream.consume(live_text, 350 * time.millisecond)!
	stream.consume('', 450 * time.millisecond)!
	assert seen.len == 2 && stream.count == 1
	two := <-seen
	three := <-seen
	assert two == 'first' && three == 'OK'
	stream.check_final({
		'model': json2.Any('demo')
		'text':  'OK'
	})!
	mut fast := live_worker()
	assert fast.consume(thought_signal + '{}', time.millisecond)! == '{}'
	assert fast.consume('', time.second)! == ''
}

fn test_signal_rejects_payloads_misordering_wrong_providers_and_unauthorized_workers() ! {
	for bad in [thought_signal.replace('true', '"private"'), thought_signal.replace('true', '1'),
		thought_signal.replace('true', 'false'),
		thought_signal.replace('true', 'true,"thinking":true'),
		thought_signal.replace('true', 'true,"delta":"data"'), thought_signal.replace('demo', 'else'),
		thought_signal.replace('ext.model-local', 'ext.model-peer'),
		thought_signal.replace(':1,', ':2,'), thought_signal + thought_signal,
		live_text + thought_signal] {
		mut stream := live_worker()
		if _ := stream.consume(bad, 0) {
			assert false, bad
		}
	}
	mut closed := ModelStream{ ...live_worker(), offer_thinking: false }
	if _ := closed.consume(thought_signal, 0) {
		assert false
	}
	mut direct := ModelStream{
		name:             'ext.model-local'
		expected_model:   'demo'
		discard_thinking: true
	}
	direct.consume(thought_signal, 0)!
	direct.consume('', time.second)!
	assert direct.saw_thinking && direct.count == 0 && direct.due == 0
	if _ := direct.consume(thought_signal, time.second) {
		assert false
	}
	mut no_observer := live_worker()
	no_observer.consume(thought_signal, 0)!
	if _ := no_observer.consume('', time.second) {
		assert false
	}
	mut denied := ModelStream{ ...live_worker(), thinking: fn () ! { return error('revoked') } }
	denied.consume(thought_signal, 0)!
	if _ := denied.consume('', time.second) {
		assert false
	}
}

fn test_thinking_never_shortens_the_text_checkpoint_timer() ! {
	seen := chan string{cap: 3}
	mut stream := ModelStream{
		...live_worker()
		thinking: fn [seen] () ! { seen <- 'status' }
		publish:  fn [seen] (_ string, text string) ! { seen <- text }
	}
	stream.consume(thought_signal, 0)!
	stream.consume(live_text, 95 * time.millisecond)!
	stream.consume('', 100 * time.millisecond)!
	assert seen.len == 1
	status := <-seen
	assert status == 'status'
	stream.consume('', 194 * time.millisecond)!
	assert seen.len == 0
	stream.consume('', 195 * time.millisecond)!
	assert seen.len == 1
	text := <-seen
	assert text == 'OK'
}
