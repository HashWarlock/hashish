module extension

import encoding.utf8
import json2
import os

struct ModelDelta {
	protocol int = 1
	name string
	model string
	delta string
}

// Send one UTF-8 text increment before the normal final response. The host
// joins deltas independently and decides when a prefix can be published.
pub fn preview(name string, model string, delta string) ! {
	frame := preview_frame(name, model, delta)!
	mut output := os.stdout()
	n := output.write_string(frame)!
	if n != frame.len { return error('Incomplete model progress write') }
	output.flush()
}

fn preview_frame(name string, model string, delta string) !string {
	if !name.starts_with('ext.model-') || name.len > 68 || model.len == 0 || model.len > 128
		|| delta.len == 0 || delta.len > 4096 || !utf8.validate_str(delta)
		|| !utf8.validate_str(name) || !utf8.validate_str(model)
		|| delta.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\t`, `\r`])) {
		return error('Invalid model progress')
	}
	return '\x1e' + json2.encode(ModelDelta{name: name, model: model, delta: delta}) + '\n'
}
