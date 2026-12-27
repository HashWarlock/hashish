module main

import json2
import net.http
import os
import sdk.extension
import sdk.extension.job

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

fn send(stage string, request_id string, token ?job.Handle) !string {
	if port !in 1 .. 65536 { return error('No fixture') }
	url := 'http://127.0.0.1:' + port.str() + '/' + name() + '/' + stage
	mut request := {'requestId': json2.Any(request_id)}
	if handle := token {
		if os.stat('/dev/stdin')!.get_filetype() != .fifo { return error('Expected anonymous input') }
		request['handle'] = handle.fields()!
	}
	response := http.post(url, json2.encode(request))!
	if response.status_code != 200 { return error('Provider unavailable') }
	return response.body
}

fn start(input Prompt) !Answer {
	if input.model_id != 'demo.wait' { return error('Unexpected model') }
	body := send('start', input.request_id, none)!
	handle := job.read(json2.decode[json2.Any](body, strict: true)!)!
	return extension.model_deferred_job(handle, 0)
}

fn poll_job(request_id string, handle job.Handle) !Answer {
	data := json2.decode[map[string]json2.Any](handle.data, strict: true)!
	body := send('poll', request_id, handle)!
	if body.starts_with('{') {
		next := job.read(json2.decode[json2.Any](body, strict: true)!)!
		return extension.model_deferred_job(next, 0)
	}
	if body != 'ok' || data['row']!.int() != 7 { return error('Invalid conversion') }
	return Answer{
		text:          'Deferred review complete.'
		model:         handle.model_id
		input_tokens:  10
		output_tokens: 3
	}
}

fn cancel(request_id string, handle job.Handle) ! {
	send('cancel', request_id, handle)!
}

fn main() {
	extension.serve_deferred_job[Prompt, Answer](name(), start, poll_job, cancel) or { exit(1) }
}
