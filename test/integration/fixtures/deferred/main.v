module main

import json2
import net.http
import os
import sdk.extension

// Test-only loopback adapter. The two installed copies have different
// names but intentionally offer the same model. No prompt leaves the worker.
const port = int($d('fixture_port', 0))

struct Prompt {
	request_id string               @[json: 'requestId'; required]
	model_id   string               @[json: 'modelId'; required]
	prompt     string               @[required]
	context    map[string]json2.Any @[required]
}

struct Answer {
	text          string
	model         string
	input_tokens  i64 @[json: 'inputTokens']
	output_tokens i64 @[json: 'outputTokens']
}

fn name() string {
	return os.file_name(os.executable()).all_before('.exe')
}

fn send(stage string, request_id string) ! {
	if port !in 1 .. 65536 { return error('No fixture') }
	url := 'http://127.0.0.1:' + port.str() + '/' + name() + '/' + stage
	response := http.post(url, request_id)!
	if response.status_code != 200 { return error('Provider unavailable') }
}

fn start(input Prompt) !Answer {
	if input.model_id != 'demo.wait' { return error('Unexpected model') }
	send('start', input.request_id)!
	return extension.model_deferred(0)
}

fn poll_job(request_id string) !Answer {
	send('poll', request_id)!
	return Answer{
		text:          'Deferred review complete.'
		model:         'demo.wait'
		input_tokens:  10
		output_tokens: 3
	}
}

fn cancel(request_id string) ! {
	send('cancel', request_id)!
}

fn main() {
	extension.serve_deferred_with_cancel[Prompt, Answer](name(), start, poll_job, cancel) or { exit(1) }
}
