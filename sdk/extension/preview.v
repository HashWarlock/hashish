module extension

import encoding.utf8
import json2
import os

struct ModelDelta {
	protocol int = 1
	name string
	model string
	delta string
	first_text_ms ?i64 @[json: 'firstTextMs']
}

// Emit at most once, before the first public text or catalog fragment.
// This is a status signal for a named model running with thinking enabled.
// Never send summary bytes, provider internals or an opaque signature.
pub fn preview_thinking(name string, model string) ! {
	write_preview(thinking_frame(name, model)!)!
}

fn thinking_frame(name string, model string) !string {
	if !model_name(name) || !model_label(model) {
		return error('Invalid model thinking status')
	}
	return '\x1e' + json2.encode({
		'protocol': json2.Any(1)
		'name': name
		'model': model
		'thinking': true
	}) + '\n'
}

// Send one UTF-8 text increment before the normal final response. The host
// joins deltas independently and decides when a prefix can be published.
pub fn preview(name string, model string, delta string) ! {
	write_preview(preview_frame(name, model, delta)!)!
}

// Only the first public text delta may carry a provider duration. A
// measured zero is distinct from a worker with no provider clock.
pub fn timed_preview(name string, model string, delta string, elapsed_ms i64) ! {
	write_preview(progress_frame(name, model, delta, elapsed_ms)!)!
}

fn write_preview(frame string) ! {
	mut output := os.stdout()
	n := output.write_string(frame)!
	if n != frame.len { return error('Incomplete model progress write') }
	output.flush()
}

fn preview_frame(name string, model string, delta string) !string {
	return progress_frame(name, model, delta, none)!
}

fn progress_frame(name string, model string, delta string, elapsed_ms ?i64) !string {
	if !name.starts_with('ext.model-') || name.len > 68 || model.len == 0 || model.len > 128
		|| delta.len == 0 || delta.len > 4096 || !utf8.validate_str(delta)
		|| !utf8.validate_str(name) || !utf8.validate_str(model)
		|| delta.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\t`, `\r`])) {
		return error('Invalid model progress')
	}
	if ms := elapsed_ms {
		if !worker_first_text(ms) { return error('Invalid first text duration') }
	}
	frame := ModelDelta{name: name, model: model, delta: delta, first_text_ms: elapsed_ms}
	return '\x1e' + json2.encode(frame) + '\n'
}
