module main

import sdk.extension

const start_frame = '{"protocol":1,"kind":"tool","name":"ext.model-wait","input":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6","prompt":"Review the plan.","context":{"product":"sample"}}}'
const poll_frame = '{"protocol":1,"kind":"tool","name":"ext.model-wait","poll":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}'
const cancel_frame = '{"protocol":1,"kind":"tool","name":"ext.model-wait","cancel":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}'

fn run(frame string) !string {
	return extension.respond_deferred_with_cancel[Prompt, Answer](frame, provider, start, poll, cancel)!
}

fn test_example_defers_then_returns_a_repeatable_answer_without_echoing_input() ! {
	pending := '{"protocol":1,"name":"ext.model-wait","deferred":{"pollAfterMs":2000}}'
	done := '{"protocol":1,"name":"ext.model-wait","output":{"text":"Deferred review complete.","model":"demo.wait","inputTokens":10,"outputTokens":3}}'
	for _ in 0 .. 2 {
		assert run(start_frame)! == pending
		assert run(poll_frame)! == done
	}
	other := start_frame.replace('Review the plan.', 'Poll now.').replace('"product":"sample"',
		'"poll":{"requestId":"other"},"pollAfterMs":0')
	assert run(other)! == pending
}

fn test_example_acknowledges_repeated_cancellation_without_echoing_the_id() ! {
	for _ in 0 .. 2 {
		assert run(cancel_frame)! == '{"protocol":1,"name":"ext.model-wait","cancelled":true}'
	}
}

fn test_example_rejects_mixed_and_malformed_frames() {
	for bad in [
		start_frame.replace('"context":', '"poll":{},"context":'),
		start_frame.replace('"prompt":', '"prompt":0,"pr\\u006fmpt":'),
		start_frame.replace('"Review the plan."', 'false'),
		poll_frame.replace('"poll":', '"input":{},"poll":'),
		poll_frame.replace('"requestId":', '"context":{},"requestId":'),
		poll_frame.replace('"requestId":', '"requestId":null,"requestId":'),
		poll_frame.replace('d7f72a44', 'invalid!'),
		cancel_frame.replace('d7f72a44', 'invalid!'),
		cancel_frame.replace('"cancel":', '"poll":{},"cancel":'),
		cancel_frame.replace('"requestId":', '"context":{},"requestId":'),
		cancel_frame.replace('"requestId":', '"requestId":null,"requestId":'),
		poll_frame + '\n' + start_frame,
	] {
		if _ := run(bad) { assert false, 'Accepted an invalid model frame' }
	}
}
