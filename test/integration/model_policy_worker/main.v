module main

// Synthetic worker for the signed-in CLI exercise. No provider call.
// Validate the private worker options independently of model context.
import json2
import os
import time
import sdk.extension

struct Input {
	request_id     string                @[json: 'requestId'; required]
	prompt         string                @[required]
	context        map[string]json2.Any  @[required]
	model_id       string                @[json: 'modelId'; required]
	thinking_level string                @[json: 'thinkingLevel'; required]
	cache          extension.PromptCache @[json: 'promptCache'; required]
}

struct Output {
	text   string
	model  string
	input  i64    @[json: 'inputTokens']
	output i64    @[json: 'outputTokens']
	stop   string @[json: 'stopReason']
}

// The synthetic test uses two acknowledgement files beside its own
// disposable executable. Avoid races with the reader on slow runners.
fn await_reader(stage string) ! {
	path := os.join_path(os.dir(os.executable()), stage)
	timer := time.new_stopwatch()
	for !os.exists(path) {
		if timer.elapsed() > 12 * time.second { return error('Viewer timeout') }
		time.sleep(20 * time.millisecond)
	}
}

fn review(input Input) !Output {
	if input.model_id != 'qwen3:1.7b' || input.thinking_level != 'high'
		|| input.cache.retention != 'long' || input.cache.warm
		|| json2.encode(input.context).contains('promptCache') {
		return error('Unexpected model policy')
	}
	extension.preview_thinking('ext.model-choice', input.model_id)!
	await_reader('seen-status')!
	extension.preview('ext.model-choice', input.model_id, 'Reviewed')!
	await_reader('seen-text')!
	return Output{'Reviewed release.', input.model_id, 15, 4, 'stop'}
}

fn main() {
	extension.serve[Input, Output](.tool, 'ext.model-choice', review) or { exit(1) }
}
