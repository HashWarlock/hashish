module durable

// A host installs deterministic V continuations. Inputs, wait addresses
// and versioned tool bindings are fixed by the start commit. Nothing from
// a webhook can select a handler or change a task's checkpoint.
import hashish.internal.model { encode, str_field }
import json2

const task_invalid = 'Invalid private task operation'
const task_parent_kind = 'vroom.join'

pub struct TaskTool {
pub:
	name     string
	version  int
	signal   string
	key      string
	accept   fn (json2.Any) bool @[required]
	validate fn (json2.Any) bool @[required]
	finish   fn (json2.Any, json2.Any) !json2.Any @[required]
}

struct TaskBinding {
	tool  TaskTool
	token SignalToken
}

fn task_label(label string) bool {
	return label.len > 0 && label.len <= 128
		&& label.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

fn task_value(value json2.Any) bool {
	mut budget := JsonlBudget{bytes: 2048, values: 256}
	return budget.accepts(value, 12) && encode(value).len <= 2048
}

fn task_tools(tools []TaskTool) !map[string]TaskBinding {
	if tools.len == 0 || tools.len > 64 { return error(task_invalid) }
	mut bindings := map[string]TaskBinding{}
	for tool in tools {
		if !task_label(tool.name) || tool.name == task_parent_kind || tool.name in bindings
			|| !task_label(tool.key) || !task_label(tool.signal) { return error(task_invalid) }
		token := define_signal(SignalDefinition{name: tool.signal, version: tool.version, validate: tool.validate})!
		bindings[tool.name] = TaskBinding{tool, token}
	}
	return bindings
}

// The private CLI installs two data-only examples. A URL is a field in a
// build result. It is never opened or fetched.
fn task_text(obj json2.Any, key string) bool {
	if obj !is map[string]json2.Any { return false }
	value := str_field(obj.as_map(), key)
	return value.trim_space() != '' && encode(value).len <= 768
}

pub fn review_tools() []TaskTool {
	return [
		TaskTool{
			name: 'research'
			version: 1
			signal: 'example.report'
			key: 'report'
			accept: fn (input json2.Any) bool {
				return task_text(input, 'topic') && input.as_map().len == 1
			}
			validate: fn (payload json2.Any) bool {
				return task_text(payload, 'text') && payload.as_map().len == 1
			}
			finish: fn (input json2.Any, payload json2.Any) !json2.Any {
				return json2.Any(str_field(input.as_map(), 'topic') + ': ' + str_field(payload.as_map(), 'text'))
			}
		},
		TaskTool{
			name: 'build'
			version: 1
			signal: 'example.ci-result'
			key: 'done'
			accept: fn (input json2.Any) bool {
				return task_text(input, 'ref') && input.as_map().len == 1
			}
			validate: fn (payload json2.Any) bool {
				return task_text(payload, 'logUrl') && payload.as_map().len == 2
					&& str_field(payload.as_map(), 'status') in ['passed', 'failed']
			}
			finish: fn (_ json2.Any, payload json2.Any) !json2.Any {
				status := str_field(payload.as_map(), 'status')
				text := 'CI ' + status + ': ' + str_field(payload.as_map(), 'logUrl')
				return {'output': json2.Any([json2.Any({'type': json2.Any('text'), 'text': text})]),
					'isError': status != 'passed'}
			}
		},
	]
}
