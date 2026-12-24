module main

import json2
import sdk.extension

const provider = 'ext.model-wait'

struct Prompt {
	request_id string               @[json: 'requestId'; required]
	prompt     string               @[required]
	context    map[string]json2.Any @[required]
}

struct Answer {
	text          string
	model         string
	input_tokens  i64 @[json: 'inputTokens']
	output_tokens i64 @[json: 'outputTokens']
}

fn start(_ Prompt) !Answer {
	return extension.model_deferred(2000)
}

fn poll(_ string) !Answer {
	return Answer{
		text:          'Deferred review complete.'
		model:         'demo.wait'
		input_tokens:  10
		output_tokens: 3
	}
}

// This fixture has no external job to interrupt. Repeating a cancellation
// is harmless and never produces a model answer or a usage record.
fn cancel(_ string) ! {}

fn main() {
	extension.serve_deferred_with_cancel[Prompt, Answer](provider, start, poll, cancel) or { exit(1) }
}
