module extensions

import hashish.internal.model { field, parse_json, str_field }
import json2

// Native turns use the SDK's model wire format but never resolve or
// execute a path. The calling host has already bound the implementation.
// Retry is disabled. An approved pending job can only resume by polling.
pub fn summary_worker(name string, id string, api string, polls int) Manifest {
	return Manifest{
		name:name
		kind:'tool'
		model_ids:[id]
		deferred_api:api
		max_polls:polls
		retry:{'enabled':json2.Any(false),'maxRetries':0,'baseDelayMs':1,'maxAgentDelayMs':1}
		input:{'requestId':json2.Any('string'),'modelId':'string','prompt':'string','context':'object'}
		output:{'text':json2.Any('string'),'model':'string','inputTokens':'integer','outputTokens':'integer'}
	}
}

// Accept the SDK's four-field answer or its explicit stop form. Reuse
// the model protocol checks for duplicate keys, counts and deferrals.
pub fn (worker Manifest) summary_reply(raw string) !json2.Any {
	if raw.len > 16384 || raw.contains_any('\r\n') || !worker.model_interface()
		|| worker.model_ids.len != 1 { return error(invalid_response) }
	parsed := parse_json(raw) or { return error(invalid_response) }
	if parsed !is map[string]json2.Any { return error(invalid_response) }
	mut fields := worker.output.clone()
	output := field(parsed.as_map(),'output')
	if output is map[string]json2.Any && 'stopReason' in output {
		if str_field(output,'stopReason') != 'stop' { return error(invalid_response) }
		fields['stopReason'] = 'string'
	}
	current := Manifest{...worker,output:fields}
	result := current.response(raw)!
	row := result.as_map()
	if str_field(row,'model') != worker.model_ids[0] { return error(invalid_response) }
	return {
		'kind':json2.Any('answer')
		'text':field(row,'text')
		'inputTokens':field(row,'inputTokens')
		'outputTokens':field(row,'outputTokens')
	}
}
