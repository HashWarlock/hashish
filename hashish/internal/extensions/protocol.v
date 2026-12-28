module extensions

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { ModelDeferred, ModelFailure, ModelToolCall, encode, field, json_member_count, parse_json, str_field, valid_uuid }
import hashish.internal.schema { CatalogSchema }
import json2
import sdk.extension.job
import time

const invalid_response = 'Invalid extension response'

// The optional handle has a closed shape. Conversion data is opaque
// JSON text, so number spellings are not changed by a host round trip.
fn (worker Manifest) model_deferred(raw string, reply map[string]json2.Any) IError {
	deferred := field(reply, 'deferred')
	if !contracts.extension_reply(reply.len, encode(field(reply, 'protocol')) == '1',
		str_field(reply, 'name') == worker.name, deferred is map[string]json2.Any) {
		return error(invalid_response)
	}
	detail := deferred.as_map()
	present := 'handle' in detail
	if detail.len != int(present) + int('pollAfterMs' in detail)
		|| json_member_count(raw, true) != 3 + detail.len + 5 * int(present)
		|| present != (worker.deferred_api != '') {
		return error(invalid_response)
	}
	mut ms := 5000
	if 'pollAfterMs' in detail {
		delay, invalid := schema.schema_integer(field(detail, 'pollAfterMs'))
		if invalid != 0 || delay < 0 || delay > 600000 { return error(invalid_response) }
		ms = int(delay)
	}
	if !present { return ModelDeferred{poll_after_ms: ms} }
	h := job.read(field(detail, 'handle')) or { return error(invalid_response) }
	if h.api != worker.deferred_api || !worker.allows_model(h.model_id) {
		return error(invalid_response)
	}
	return ModelDeferred{poll_after_ms: ms, private_job: encode(field(detail, 'handle'))}
}

// Check against the task's original model, even when one executable
// serves multiple models. No caller chooses a keychain account.
pub fn (worker Manifest) check_job(raw string, model_id string) !json2.Any {
	if raw.len !in 1 .. 3501 || json_member_count(raw, true) != 5 {
		return error(invalid_response)
	}
	packet := parse_json(raw) or { return error(invalid_response) }
	h := job.read(packet) or { return error(invalid_response) }
	bound := contracts.handle_route(worker.deferred_api != '', true, model_id != '',
		h.api == worker.deferred_api, h.model_id == model_id)
	if !contracts.handle_release(bound, worker.can_poll() && worker.allows_model(model_id),
		h.expires_at, time.now().unix_milli()) {
		return error(invalid_response)
	}
	return packet
}

// Check both raw and decoded member counts. Duplicate keys, even escaped
// ones, must never turn a limit into a transient HTTP failure.
fn model_failure(raw string, name string, reply map[string]json2.Any) IError {
	failure := field(reply, 'failure')
	if !contracts.extension_reply(reply.len,
		encode(field(reply, 'protocol')) == '1', str_field(reply, 'name') == name,
		failure is map[string]json2.Any) {
		return error(invalid_response)
	}
	mut detail := failure.as_map().clone()
	present := 'usage' in detail
	if json_member_count(raw, true) != 3 + detail.len + 3 * int(present) {
		return error(invalid_response)
	}
	mut usage := ?model.AttemptUsage(none)
	if present {
		row := field(detail, 'usage').as_map()
		id := str_field(row, 'model')
		input, bad_input := schema.schema_integer(field(row, 'inputTokens'))
		output, bad_output := schema.schema_integer(field(row, 'outputTokens'))
		if !contracts.failure_counts(row.len, model.valid_model_id(id), bad_input == 0 && bad_output == 0,
			input, output) { return error(invalid_response) }
		usage = model.AttemptUsage{id, input, output}
		detail.delete('usage')
	}
	if detail.len !in [1, 2] { return error(invalid_response) }
	if detail.len == 1 && field(detail, 'interrupted') == json2.Any(true) {
		return ModelFailure{interrupted: true, usage: usage}
	}
	status := field(detail, 'httpStatus')
	code, invalid := schema.schema_integer(status)
	if invalid != 0 || code < 400 || code > 599 { return error(invalid_response) }
	if detail.len == 1 { return ModelFailure{http_status: int(code), usage: usage} }
	if 'retryAfterMs' in detail {
		ms, bad := schema.schema_integer(field(detail, 'retryAfterMs'))
		if bad != 0 || !contracts.retry_hint_valid(int(code), ms) { return error(invalid_response) }
		return ModelFailure{http_status: int(code), retry_after_ms: int(ms), usage: usage}
	}
	// Both typed limits veto ordinary retries. Only one exact field is
	// allowed, so mixed signals cannot turn a quota into an overflow.
	transient := contracts.retry_http(int(code), false)
	overflow := field(detail, 'contextOverflow') == json2.Any(true)
	if overflow {
		if code !in [400, 413] && !transient { return error(invalid_response) }
	} else if !transient || field(detail, 'providerLimit') != json2.Any(true) {
		return error(invalid_response)
	}
	return ModelFailure{http_status: int(code), provider_limit: true, context_overflow: overflow, usage: usage}
}

// The closed output schema establishes the field types. Check the model
// semantics here for direct tool calls as well as durable generations.
fn valid_model_output(output map[string]json2.Any) bool {
	input, bad_input := schema.schema_integer(field(output, 'inputTokens'))
	produced, bad_output := schema.schema_integer(field(output, 'outputTokens'))
	if bad_input != 0 || bad_output != 0 || input < 0 || input > 10000000
		|| produced < 0 || produced > 10000000 {
		return false
	}
	reason := if 'stopReason' in output { str_field(output, 'stopReason') } else { 'stop' }
	text := str_field(output, 'text')
	valid := utf8.validate_str(text) && !schema.catalog_blank(text)
		&& !text.bytes().any(it == 127 || (it < 32 && it !in [`\t`, `\n`, `\r`]))
	return contracts.completion_text(reason, text.len, int(produced), valid)
}

// Keep worker diagnostics and unvalidated output out of CLI and MCP errors.
fn (worker Manifest) response(raw string) !json2.Any {
	if !utf8.validate_str(raw) {
		return error(invalid_response)
	}
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	reply := value.as_map()
	model_worker := worker.model_interface()
	if model_worker {
		if 'deferred' in reply {
			if !worker.can_poll() { return error(invalid_response) }
			return worker.model_deferred(raw, reply)
		}
		if 'failure' in reply { return model_failure(raw, worker.name, reply) }
		if json_member_count(raw, true) != 3 + worker.output.len { return error(invalid_response) }
	}
	output := field(reply, 'output')
	if !contracts.extension_reply(reply.len, encode(field(reply, 'protocol')) == '1',
		str_field(reply, 'name') == worker.name, output is map[string]json2.Any) {
		return error(invalid_response)
	}
	spec := CatalogSchema{ root: json2.Any(fields_schema(worker.output)) }
	spec.validate(output.as_map(), 'output') or { return error(invalid_response) }
	if model_worker && !valid_model_output(output.as_map()) { return error(invalid_response) }
	return output
}

// Also enforce the closed input at the process boundary. In particular an
// explicit empty modelId must never stand in for an omitted legacy field.
fn (worker Manifest) input_model(input map[string]json2.Any) !string {
	if !worker.name.starts_with('ext.model-') && worker.model_ids.len == 0 && worker.thinking_levels.len == 0 {
		return ''
	}
	if !worker.model_interface() { return error('Invalid model worker') }
	id := str_field(input, 'modelId')
	if !worker.allows_thinking(id, str_field(input, 'thinkingLevel')) { return error('Invalid model request') }
	spec := CatalogSchema{ root: json2.Any(fields_schema(worker.input)) }
	spec.validate(input, 'input') or { return error('Invalid model request') }
	return id
}

pub fn (worker Manifest) invoke(input map[string]json2.Any) !json2.Any {
	if worker.model_interface() && has_read_fields(field(input, 'context').as_map()) {
		return error('Model tool use requires a Vroom generation')
	}
	if worker.max_polls != 0 { return error('Deferred model requires a Vroom generation') }
	return worker.execute(input, .direct, worker.input_model(input)!, ignore_preview, ignore_delta)!
}

fn has_read_fields(packet map[string]json2.Any) bool {
	return 'toolSearchDigest' in packet || 'allowToolSearch' in packet || 'saveToolMatches' in packet
		|| 'includeSavedTools' in packet || 'initialToolCount' in packet
		|| 'toolMode' in packet || 'toolCallLimit' in packet || 'toolResults' in packet || 'toolResult' in packet
}

// A longer deadline is reserved for model inference after broker admission.
// Direct tool calls always retain the normal five-second bound.
pub fn (worker Manifest) generate(input map[string]json2.Any, publish PublishPreview, first_delta ObserveDelta, observer StreamObserver) !json2.Any {
	if !worker.model_interface() { return error('Invalid model worker') }
	if worker.max_polls != 0 && (!worker.can_poll() || !valid_uuid(str_field(input, 'requestId'))) {
		return error('Invalid deferred model request')
	}
	packet := field(input, 'context').as_map()
	if has_read_fields(packet) {
		worker.read_state(packet)!
	}
	return worker.execute(input, .generate, worker.input_model(input)!, publish, first_delta, observer)!
}

// Reuse the private host-generated request ID. Never resend the prompt or
// the context packet. Legacy workers still receive only the UUID.
pub fn (worker Manifest) poll(request_id string, publish PublishPreview, first_delta ObserveDelta) !json2.Any {
	return worker.poll_model(request_id, '', publish, first_delta)!
}

pub fn (worker Manifest) poll_model(request_id string, model_id string, publish PublishPreview, first_delta ObserveDelta, observer StreamObserver) !json2.Any {
	return worker.poll_job(request_id, model_id, '', publish, first_delta, observer)!
}

fn (worker Manifest) control(request_id string, model_id string, stored string) !map[string]json2.Any {
	if !worker.can_poll() || !valid_uuid(request_id) || (worker.deferred_api != '') != (stored != '') {
		return error('Invalid deferred model control')
	}
	mut packet := {'requestId': json2.Any(request_id)}
	if stored != '' { packet['handle'] = worker.check_job(stored, model_id)! }
	return packet
}

pub fn (worker Manifest) poll_job(request_id string, model_id string, stored string,
	publish PublishPreview, first_delta ObserveDelta, observer StreamObserver) !json2.Any {
	if !worker.allows_model(model_id) { return error('Invalid deferred model poll') }
	packet := worker.control(request_id, model_id, stored) or { return error('Invalid deferred model poll') }
	return worker.execute(packet, .poll, model_id,
		publish, first_delta, observer)!
}

pub fn (worker Manifest) cancel(request_id string) ! {
	worker.cancel_job(request_id, '', '')!
}

pub fn (worker Manifest) cancel_job(request_id string, model_id string, stored string) ! {
	if !worker.cancel_deferred { return error('Invalid deferred model cancellation') }
	envelope := {
		'protocol': json2.Any(1)
		'kind':     worker.kind
		'name':     worker.name
		'cancel':   worker.control(request_id, model_id, stored) or { return error('Invalid deferred model cancellation') }
	}
	mut stream := ModelStream{}
	raw := if stored == '' {
		exchange(worker.name, worker.digest, encode(envelope))!
	} else {
		exchange_private(worker, encode(envelope), false, mut stream)!
	}
	worker.cancellation_receipt(raw)!
}

fn (worker Manifest) cancellation_receipt(raw string) ! {
	if !utf8.validate_str(raw) || json_member_count(raw, true) != 3 {
		return error(invalid_response)
	}
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	reply := value.as_map()
	if !contracts.extension_reply(reply.len, encode(field(reply, 'protocol')) == '1',
		str_field(reply, 'name') == worker.name, field(reply, 'cancelled') == json2.Any(true)) {
		return error(invalid_response)
	}
}

enum WorkerMode {
	direct
	generate
	poll
}

fn (worker Manifest) execute(input map[string]json2.Any, mode WorkerMode, model_id string, publish PublishPreview, first_delta ObserveDelta, observer StreamObserver) !json2.Any {
	mut envelope := {
		'protocol': json2.Any(1)
		'kind':     worker.kind
		'name':     worker.name
	}
	envelope[if mode == .poll { 'poll' } else { 'input' }] = worker.model_input(input, mode)
	context := field(input, 'context').as_map()
	enabled := str_field(input, 'thinkingLevel') !in ['', 'off']
	summary := str_field(context, 'purpose') == 'summary'
	mut stream := ModelStream{
		offer_thinking: contracts.live_offer(mode == .generate, summary, model_id != '', enabled)
		discard_thinking: mode == .direct && !summary && model_id != '' && enabled
		thinking: observer.thinking
		name: if worker.model_interface() { worker.name } else { '' }
		expected_model: model_id
		publish: publish
		first_delta: first_delta
	}
	if mode == .generate && str_field(field(input, 'context').as_map(), 'toolMode') == 'read' {
		worker.configure_stream(mut stream, input, observer)!
	}
	defer {
		if stream.started && mode != .direct { observer.finish(stream.count, stream.provider_ms) }
	}
	raw := if mode == .poll && worker.deferred_api != '' {
		exchange_private(worker, encode(envelope), true, mut stream)!
	} else {
		exchange_bounded(worker.name, worker.digest, encode(envelope), mode != .direct, mut stream)!
	}
	if mode == .generate && worker.model_interface() && str_field(field(input, 'context').as_map(), 'toolMode') == 'read' {
		return worker.read_response(raw, stream, field(input, 'context').as_map())!
	}
	return worker.finish_response(raw, stream)!
}

fn (worker Manifest) finish_response(raw string, stream ModelStream) !json2.Any {
	if stream.fragment.len > 0 || !worker.allows_model(stream.expected_model) {
		return error(invalid_response)
	}
	output := worker.response(raw) or {
		// A provider status precedes the body. Once a delta is accepted
		// only interruption can describe an unfinished response.
		if err is ModelDeferred {
			if stream.count > 0 { return error(invalid_response) }
			if err.private_job != '' { worker.check_job(err.private_job, stream.expected_model)! }
		}
		if err is ModelFailure {
			if stream.count > 0 && !err.interrupted { return error(invalid_response) }
			if receipt := err.usage {
				if !contracts.attempt_matches(stream.expected_model != '', receipt.model == stream.expected_model,
					stream.count > 0, receipt.model == stream.model, false, false) {
					return error(invalid_response)
				}
			}
		}
		return err
	}
	stream.check_final(output.as_map())!
	return output
}

fn (worker Manifest) read_state(packet map[string]json2.Any) !(int, []string) {
	if !worker.model_interface() || str_field(packet, 'toolMode') != 'read'
		|| field(packet, 'modelTools') !is []json2.Any || field(packet, 'modelTools').as_array().len == 0
		|| worker.retry.len != 0 || worker.max_polls != 0 {
		return error(invalid_response)
	}
	limit := model.tool_call_limit(packet, worker.max_tool_calls) or { return error(invalid_response) }
	if 'saveToolMatches' in packet || 'allowToolSearch' in packet || 'includeSavedTools' in packet
		|| ('toolSearchDigest' in packet && !worker.allow_tool_search) {
		return error(invalid_response)
	}
	ids := model.read_result_ids(packet, limit) or { return error(invalid_response) }
	return limit, ids
}

// Per invocation, rebuild the closed offer and the prior ids. A private
// stream is possible only on an approved round with a remaining slot.
fn (worker Manifest) configure_stream(mut stream ModelStream, input map[string]json2.Any,
	observer StreamObserver) ! {
	stream.read_turn = true
	if !worker.stream_tool_calls { return }
	packet := field(input, 'context').as_map()
	limit, used := worker.read_state(packet)!
	if 'toolResult' in packet || !contracts.read_slot(limit, used.len, false) { return }
	request := str_field(input, 'requestId')
	if !valid_uuid(request) { return error(invalid_response) }
	stream.request = request
	stream.arguments = observer.arguments
	stream.allowed = field(packet, 'modelTools').as_array().map(str_field(it.as_map(), 'name'))
	stream.used = used
}

// A read is an alternative to a final answer while the prompt has budget.
// Do not relax the direct, streaming or ordinary completion protocol.
fn (worker Manifest) read_response(raw string, stream ModelStream, packet map[string]json2.Any) !json2.Any {
	limit, ids := worker.read_state(packet)!
	if stream.count != 0 || stream.fragment.len != 0 || !utf8.validate_str(raw)
		|| !worker.allows_model(stream.expected_model) {
		return error(invalid_response)
	}
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	reply := value.as_map()
	if 'toolCall' !in reply {
		if stream.prefix.frames > 0 { return error(invalid_response) }
		return worker.finish_response(raw, stream)!
	}
	call := field(reply, 'toolCall')
	if 'toolResult' in packet || !contracts.read_slot(limit, ids.len, false)
		|| !contracts.extension_reply(reply.len, encode(field(reply, 'protocol')) == '1',
		str_field(reply, 'name') == worker.name, call is map[string]json2.Any)
		|| json_member_count(raw, true) != 9 {
		return error(invalid_response)
	}
	detail := call.as_map()
	input, bad_input := schema.schema_integer(field(detail, 'inputTokens'))
	output, bad_output := schema.schema_integer(field(detail, 'outputTokens'))
	name := str_field(detail, 'model')
	if (stream.prefix.frames > 0 && (!worker.stream_tool_calls || !stream.prefix.accepts(detail)))
		|| detail.len != 6 || str_field(detail, 'id') in ids || !model.valid_model_id(name)
		|| (stream.expected_model != '' && name != stream.expected_model)
		|| bad_input != 0 || bad_output != 0 || input < 0 || input > 10000000
		|| output < 0 || output > 10000000 {
		return error(invalid_response)
	}
	if !field(packet, 'modelTools').as_array().any(str_field(it.as_map(), 'name') == str_field(detail, 'name')) {
		return error(invalid_response)
	}
	args := model.read_arguments(detail) or { return error(invalid_response) }
	if 'toolSearchDigest' in packet && str_field(detail, 'name') == 'tool_search' {
		model.discovery_arguments(args) or { return error(invalid_response) }
	}
	return ModelToolCall{detail: detail}
}
