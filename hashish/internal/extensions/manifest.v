module extensions

import hashish.internal.contracts
import hashish.internal.model { field, plan_id, registry_entries, sorted_keys, str_field, strings_any, valid_digest, valid_model_id, valid_thinking_level }
import hashish.internal.schema
import json2

// Only reviewed registry data enters this descriptor. A worker is addressed
// by capability name, never by a path, command, URL or caller-supplied option.
pub struct Manifest {
pub:
	name            string
	kind            string
	input           map[string]json2.Any
	output          map[string]json2.Any
	digest          string
	retry           map[string]json2.Any
	context_window  int
	max_output_tokens int
	compaction      CompactionBudget
	allow_auto_compact bool
	max_polls       int
	max_tool_calls  int
	stream_tool_calls bool
	allow_tool_search bool
	cancel_deferred bool
	deferred_api string
	model_ids       []string
	thinking_levels map[string][]string
}

// A zero reserve means the reviewed worker did not opt into checks.
pub struct CompactionBudget {
pub:
	reserve    i64
	keep       i64
	background i64
}

fn approved_compaction(value json2.Any, window int) !CompactionBudget {
	if value !is map[string]json2.Any || value.as_map().len != 3 {
		return error('Expected a closed model compaction policy')
	}
	raw := value.as_map()
	reserve, a := schema.schema_integer(field(raw, 'reserveTokens'))
	keep, b := schema.schema_integer(field(raw, 'keepRecentTokens'))
	background, c := schema.schema_integer(field(raw, 'backgroundTokens'))
	if a != 0 || b != 0 || c != 0 || !contracts.summary_budget(window, reserve, keep, background) {
		return error('Invalid model compaction budget or context window')
	}
	return CompactionBudget{reserve, keep, background}
}

fn approved_model_ids(value json2.Any) ![]string {
	if value !is []json2.Any || value.as_array().len !in 1 .. 33 {
		return error('Expected 1 to 32 approved model IDs')
	}
	mut ids := []string{}
	for item in value.as_array() {
		if item !is string || !valid_model_id(item.str()) || item.str() in ids {
			return error('Invalid or duplicate model ID')
		}
		ids << item.str()
	}
	return ids
}

// The empty selector belongs only to the legacy three-field interface.
pub fn (worker Manifest) allows_model(id string) bool {
	return contracts.model_grant(worker.model_ids.len, id != '', id in worker.model_ids && valid_model_id(id))
}

// Each model must declare its own supported levels in increasing order.
// A missing model never inherits another model's budget.
fn approved_thinking_levels(value json2.Any, ids []string) !map[string][]string {
	if value !is map[string]json2.Any || ids.len == 0 || value.as_map().len != ids.len {
		return error('Expected thinking levels for every approved model')
	}
	mut choices := map[string][]string{}
	for id in ids {
		items := field(value.as_map(), id)
		if items !is []json2.Any || items.as_array().len < 1 || items.as_array().len > model.thinking_levels.len {
			return error('Expected a nonempty model thinking list')
		}
		mut previous := -1
		for item in items.as_array() {
			if item !is string || !valid_thinking_level(item.str()) {
				return error('Invalid thinking level')
			}
			rank := model.thinking_levels.index(item.str())
			if rank <= previous { return error('Expected distinct thinking levels in increasing order') }
			previous = rank
			choices[id] << item.str()
		}
	}
	return choices
}

pub fn (worker Manifest) allows_thinking(id string, level string) bool {
	if !worker.allows_model(id) { return false }
	if worker.thinking_levels.len == 0 { return level == '' }
	allowed := worker.thinking_levels[id] or { return false }
	return valid_thinking_level(level) && level in allowed
}

// The harness schema validates the protocol number, types and closed shape.
// Review must stay offline and cannot invoke or probe the declared programs.
pub fn registry(policy map[string]json2.Any, tools []string, chains []string) !map[string]Manifest {
	mut workers := map[string]Manifest{}
	for name, entry in registry_entries(policy, 'extensions') {
		data := entry.as_map()
		input := field(data, 'input').as_map()
		output := field(data, 'output').as_map()
		kind := str_field(data, 'kind')
		digest := str_field(data, 'digest')
		if !contracts.extension_registration('extension-v1' in chains, name in tools,
			name.starts_with('ext.') && plan_id(name[4..]), valid_digest(digest), kind,
			input.len, output.len, str_field(output, 'records') == 'array') {
			return error('Invalid or unapproved extension: ' + name)
		}
		retry := if 'retry' in data { field(data, 'retry').as_map() } else { map[string]json2.Any{} }
		mut window := 0
		if value := data['contextWindow'] {
			tokens, outside := schema.schema_integer(value)
			if outside != 0 || tokens < 1 || tokens > 10000000 {
				return error('Invalid model context window')
			}
			window = int(tokens)
		}
		mut max_output := 0
		if value := data['maxOutputTokens'] {
			tokens, outside := schema.schema_integer(value)
			if outside != 0 || !contracts.completion_budget(tokens, str_field(output, 'stopReason') == 'string') {
				return error('Expected a reviewed output limit and completion stop reason')
			}
			max_output = int(tokens)
		}
		mut polls := 0
		if value := data['maxPolls'] {
			limit, outside := schema.schema_integer(value)
			if outside != 0 || limit < 1 || limit > 256 || 'retry' !in data {
				return error('Model polling requires a bounded limit and a retry policy')
			}
			polls = int(limit)
		}
		mut calls := 0
		if value := data['maxToolCalls'] {
			limit, invalid := schema.schema_integer(value)
			if invalid != 0 || limit < 1 || limit > 4 || 'retry' in data || polls != 0 {
				return error('Expected one to four model tool calls without retries or polling')
			}
			calls = int(limit)
		}
		if value := data['allowAutoCompact'] {
			if value != json2.Any(true) || polls != 0 || 'compaction' !in data {
				return error('Automatic summaries require a synchronous worker with a reviewed budget')
			}
		}
		if value := data['streamToolCalls'] {
			if value != json2.Any(true) || calls == 0 {
				return error('Tool argument streaming requires a reviewed read budget')
			}
		}
		if value := data['allowToolSearch'] {
			if value != json2.Any(true) || calls < 2 {
				return error('Tool discovery requires an approved multi-read model')
			}
		}
		mut cancel_deferred := false
		if value := data['cancelDeferred'] {
			if value !is bool || polls == 0 {
				return error('Deferred cancellation requires a boolean and an approved poll limit')
			}
			cancel_deferred = value.bool()
		}
		ids := if value := data['modelIds'] { approved_model_ids(value)! } else { []string{} }
		api := str_field(data, 'deferredApi')
		if 'deferredApi' in data && (polls == 0 || ids.len == 0 || !plan_id(api)) {
			return error('A private job handle requires an approved API, polls and named models')
		}
		levels := if value := data['thinkingLevels'] {
			approved_thinking_levels(value, ids)!
		} else {
			map[string][]string{}
		}
		worker := Manifest{
			name: name
			kind: kind
			input: input
			output: output
			digest: digest
			retry: retry
			context_window: window
			max_output_tokens: max_output
			compaction: if value := data['compaction'] {
				approved_compaction(value, window)!
			} else { CompactionBudget{} }
			max_polls: polls
			max_tool_calls: calls
			stream_tool_calls: 'streamToolCalls' in data
			allow_tool_search: 'allowToolSearch' in data
			allow_auto_compact: 'allowAutoCompact' in data
			cancel_deferred: cancel_deferred
			deferred_api: api
			model_ids: ids
			thinking_levels: levels
		}
		// A malformed model declaration must not fall back to ordinary tool
		// execution, which would skip model-specific credential checks.
		if (name.starts_with('ext.model-') || window != 0 || max_output != 0 || calls != 0 || ids.len > 0) && !worker.model_interface() {
			return error('Expected an approved model interface: ' + name)
		}
		if 'retry' in data {
			if !worker.model_interface() { return error('Only a model worker can declare retries') }
			schema.retry_policy(field(data, 'retry'))!
		}
		workers[name] = worker
	}
	return workers
}

// Every deferred response and poll must use the reviewed model shape and
// an explicit retry policy, even if that policy disables retries.
fn (worker Manifest) can_poll() bool {
	if worker.max_polls < 1 || worker.max_polls > 256 || !worker.model_interface() {
		return false
	}
	schema.retry_policy(worker.retry) or { return false }
	return true
}

// The caller sees only declared fields. Product identity for a connector
// and scoped metrics for an exporter come exclusively from the engine.
pub fn fields_schema(fields map[string]json2.Any) map[string]json2.Any {
	mut properties := map[string]json2.Any{}
	for key, kind in fields {
		mut spec := {
			'type': kind
		}
		if kind.str() == 'integer' {
			spec['minimum'] = i64(-9007199254740991)
			spec['maximum'] = i64(9007199254740991)
		}
		properties[key] = json2.Any(spec)
	}
	return {
		'type':                 json2.Any('object')
		'properties':           json2.Any(properties)
		'required':             json2.Any(strings_any(sorted_keys(properties.keys())))
		'additionalProperties': json2.Any(false)
	}
}

// A model worker explicitly opts into this data boundary through its name
// and closed field signatures. No other tool can receive a Vroom packet.
pub fn (worker Manifest) model_interface() bool {
	thinking := worker.thinking_levels.len > 0
	return worker.name.starts_with('ext.model-') && worker.name.len > 'ext.model-'.len
		&& worker.kind == 'tool'
		&& (!thinking || (worker.thinking_levels.len == worker.model_ids.len
		&& str_field(worker.input, 'thinkingLevel') == 'string'))
		&& ((worker.model_ids.len == 0 && worker.input.len == 3)
		|| (worker.model_ids.len in 1 .. 33 && worker.input.len == 4 + int(thinking)
		&& str_field(worker.input, 'modelId') == 'string'))
		&& (worker.output.len == 4
		|| (worker.output.len == 5 && str_field(worker.output, 'stopReason') == 'string'))
		&& str_field(worker.input, 'requestId') == 'string'
		&& str_field(worker.input, 'prompt') == 'string'
		&& str_field(worker.input, 'context') == 'object'
		&& str_field(worker.output, 'text') == 'string'
		&& str_field(worker.output, 'model') == 'string'
		&& str_field(worker.output, 'inputTokens') == 'integer'
		&& str_field(worker.output, 'outputTokens') == 'integer'
}
