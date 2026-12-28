module extension

import encoding.utf8
import json2
import os
import sdk.extension.job

struct Deferred {
	Error
	after ?int
	handle ?job.Handle
}

fn (_ Deferred) msg() string {
	return 'Model answer pending'
}

// model_deferred asks the host to poll this request again. Pass none for
// the host's 5000 ms default. An explicit zero requests an immediate poll.
pub fn model_deferred(poll_after_ms ?int) IError {
	if delay := poll_after_ms {
		if delay < 0 || delay > 600000 { return error('Invalid model poll delay') }
	}
	return Deferred{after: poll_after_ms}
}

struct DeferredReply {
	protocol int = 1
	name     string
	deferred map[string]json2.Any
}

// model_deferred_job requests a private checkpoint. Each new wait may
// replace the previous handle. It must describe the same API and model.
pub fn model_deferred_job(handle job.Handle, poll_after_ms ?int) IError {
	handle.fields() or { return error('Invalid deferred job') }
	if delay := poll_after_ms {
		if delay < 0 || delay > 600000 { return error('Invalid model poll delay') }
	}
	return Deferred{after: poll_after_ms, handle: handle}
}

fn deferred_frame(name string, pending Deferred) !string {
	mut fields := map[string]json2.Any{}
	if handle := pending.handle { fields['handle'] = handle.fields()! }
	if delay := pending.after { fields['pollAfterMs'] = delay }
	return json2.encode(DeferredReply{name: name, deferred: fields})
}

// Match the host's lowercase UUID format, including separator positions.
// Poll and cancel requests never carry a provider locator, prompt or context.
fn model_request_id(value json2.Any) !string {
	if value !is string || value.str().len != 36 { return error('Invalid model request ID') }
	id := value.str()
	for i, c in id {
		if i in [8, 13, 18, 23] {
			if c != `-` { return error('Invalid model request ID') }
		} else if !c.is_digit() && (c < `a` || c > `f`) {
			return error('Invalid model request ID')
		}
	}
	return id
}

fn control_request_id(packet json2.Any) !string {
	if packet !is map[string]json2.Any || packet.as_map().len != 1 {
		return error('Expected only a model request ID')
	}
	return model_request_id(packet.as_map()['requestId']!)!
}

fn valid_model_text(text string) bool {
	return text.len <= 4096 && text.trim_space() != '' && utf8.validate_str(text)
		&& !text.bytes().any(it == 127 || (it < 32 && it !in [`\t`, `\n`, `\r`]))
}

fn model_label(id string) bool {
	return id.len in 1 .. 129 && id[0].is_alnum()
		&& id.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`, `/`, `:`, `@`])
}

fn deferred_start[I, O](frame map[string]json2.Any, start fn (I) !O) !O {
	packet := frame['input']!
	if packet !is map[string]json2.Any { return error('Invalid model input') }
	args := packet.as_map()
	mut declared := 0
	$for field in I.fields { declared++ }
	// The worker associates the model and optional effective level with
	// requestId before the first deferral. A poll carries only that ID.
	if id := args['modelId'] {
		if id !is string || !model_label(id.str()) { return error('Invalid model identifier') }
	}
	if level := args['thinkingLevel'] {
		if 'modelId' !in args || level !is string
			|| level.str() !in ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'] {
			return error('Invalid model thinking level')
		}
	}
	check_prompt_cache(args)!
	if declared != 3 + int('modelId' in args) + int('thinkingLevel' in args) + int('promptCache' in args)
		|| args.len != declared
		|| args['context']! !is map[string]json2.Any || 'initialToolCount' in args['context']!.as_map()
		|| args['prompt']! !is string || !valid_model_text(args['prompt']!.str()) {
		return error('Invalid model input')
	}
	model_request_id(args['requestId']!)!
	input := json2.decode_any[I](packet, strict: true)!
	return start(input)!
}

// The ordinary model answer has four fields, or five with stopReason.
// Reject extra output channels even if a worker chose the wrong struct.
fn deferred_output[O](name string, output O) !string {
	reply := encode_reply[O](name, output)!
	frame := json2.decode[map[string]json2.Any](reply, strict: true)!
	check_model_members(reply, true)!
	if frame.len != 3 || frame['output']! !is map[string]json2.Any {
		return error('Invalid model reply')
	}
	fields := frame['output']!.as_map()
	if fields.len != 4 + int('stopReason' in fields) || fields['text']! !is string
		|| fields['model']! !is string {
		return error('Invalid model answer')
	}
	model := fields['model']!.str()
	if !model_label(model) {
		return error('Invalid model answer')
	}
	for key in ['inputTokens', 'outputTokens'] {
		value := fields[key]!
		count := value.i64()
		if count < 0 || count > 10000000 || json2.encode(value) != count.str() {
			return error('Invalid model usage')
		}
	}
	reason := fields['stopReason'] or { json2.Any('stop') }
	text := fields['text']!.str()
	if reason != json2.Any('stop') && reason != json2.Any('length') {
		return error('Invalid model stop reason')
	}
	empty_length := reason == json2.Any('length') && text == '' && fields['outputTokens']!.i64() == 0
	if !empty_length && !valid_model_text(text) { return error('Invalid model text') }
	return reply
}

struct CancelledReply {
	protocol  int = 1
	name      string
	cancelled bool = true
}

fn reject_cancel(_ string) ! {
	return error('Model cancellation is disabled')
}

// respond_deferred validates one model tool frame before selecting a
// handler. Both handlers may finish, defer or report a typed model error.
pub fn respond_deferred[I, O](body string, name string, start fn (I) !O, poll fn (string) !O) !string {
	return respond_deferred_with_cancel[I, O](body, name, start, poll, reject_cancel)!
}

// respond_deferred_with_cancel adds an ID-only cancellation handler. Only
// a successful callback acknowledges cancellation. A failure has no reply.
pub fn respond_deferred_with_cancel[I, O](body string, name string, start fn (I) !O,
	poll fn (string) !O, cancel fn (string) !) !string {
	$if I !is $struct || O !is $struct {
		$compile_error('Extension inputs and outputs must be structs')
	}
	frame := deferred_request(body, name)!
	if 'cancel' in frame {
		id := control_request_id(frame['cancel']!)!
		cancel(id)!
		return json2.encode(CancelledReply{name: name})
	}
	output := if 'poll' in frame {
		poll(control_request_id(frame['poll']!)!) or { return deferred_error(name, err, false)! }
	} else {
		deferred_start[I, O](frame, start) or { return deferred_error(name, err, false)! }
	}
	return deferred_output[O](name, output)!
}

fn deferred_request(body string, name string) !map[string]json2.Any {
	if !model_name(name) || body.len > max_bytes || body.contains_any('\r\n') || !utf8.validate_str(body) {
		return error('Invalid deferred model request')
	}
	frame := json2.decode[map[string]json2.Any](body, strict: true)!
	if frame.len != 4 || json2.encode(frame['protocol']!) != '1' || frame['name']! != json2.Any(name)
		|| frame['kind']! != json2.Any('tool') {
		return error('Unexpected deferred model request')
	}
	check_model_members(body, true)!
	if 'input' !in frame && 'poll' !in frame && 'cancel' !in frame {
		return error('Unknown model request')
	}
	return frame
}

fn deferred_error(name string, err IError, handles bool) !string {
	if err is Deferred {
		if (err.handle != none) != handles { return error('Wrong deferred worker mode') }
		return deferred_frame(name, err)!
	}
	if err is ModelFailure { return failure_frame(name, err)! }
	return err
}

// serve_deferred reads one start or poll frame followed by EOF and writes
// one protocol reply. The host owns scheduling and request identity.
pub fn serve_deferred[I, O](name string, start fn (I) !O, poll fn (string) !O) ! {
	serve_deferred_with_cancel[I, O](name, start, poll, reject_cancel)!
}

// serve_deferred_with_cancel handles one start, poll or cancellation.
pub fn serve_deferred_with_cancel[I, O](name string, start fn (I) !O, poll fn (string) !O,
	cancel fn (string) !) ! {
	body := read_request(os.stdin())!
	write_reply(respond_deferred_with_cancel[I, O](body, name, start, poll, cancel)!)!
}

// respond_deferred_job is the opt-in private-handle interface. Legacy
// callers cannot supply a handle or silently downgrade this worker.
pub fn respond_deferred_job[I, O](body string, name string, start fn (I) !O,
	poll fn (string, job.Handle) !O, cancel fn (string, job.Handle) !) !string {
	$if I !is $struct || O !is $struct {
		$compile_error('Extension inputs and outputs must be structs')
	}
	frame := deferred_request(body, name)!
	if 'input' in frame {
		output := deferred_start[I, O](frame, start) or { return deferred_error(name, err, true)! }
		return deferred_output[O](name, output)!
	}
	key := if 'cancel' in frame { 'cancel' } else { 'poll' }
	packet := frame[key]!
	if body.len >= 4096 || packet !is map[string]json2.Any || packet.as_map().len != 2 {
		return error('Invalid job control')
	}
	id := model_request_id(packet.as_map()['requestId']!)!
	handle := job.read(packet.as_map()['handle']!)!
	if key == 'cancel' {
		cancel(id, handle)!
		return json2.encode(CancelledReply{name: name})
	}
	output := poll(id, handle) or { return deferred_error(name, err, true)! }
	return deferred_output[O](name, output)!
}

pub fn serve_deferred_job[I, O](name string, start fn (I) !O,
	poll fn (string, job.Handle) !O, cancel fn (string, job.Handle) !) ! {
	body := read_request(os.stdin())!
	write_reply(respond_deferred_job[I, O](body, name, start, poll, cancel)!)!
}
