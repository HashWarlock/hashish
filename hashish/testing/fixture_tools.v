module testing

// Direct helpers for trusted V test parts, from Pi testing/kind-server.ts
// (MIT, docs/vroom/PI-LICENSE). Only the test can supply a part. No wire
// method may select or run an action through these functions.
import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import rand
import strings

pub struct PluginRefusal {
	Error
pub:
	reason      string
	message_key ?string
}

pub fn (e PluginRefusal) msg() string {
	return e.reason
}

@[params]
pub struct ExpectedRefusal {
pub:
	code string = 'forbidden'
	key  ?string
}

pub fn expect_refused(call fn () !, expected ExpectedRefusal) ! {
	call() or {
		if err is PluginRefusal {
			matches := if key := expected.key {
				if got := err.message_key { key == got } else { false }
			} else { false }
			if contracts.fixture_refused(true, true, expected.code == err.reason,
				expected.key != none, err.message_key != none, matches) { return }
		}
		return error('Unexpected fixture refusal')
	}
	return error('Expected a fixture refusal')
}

pub fn tool_names(part []Tool) []string {
	return model.sorted_keys(part.map(it.name))
}

// A V Tool returns the single-text shape used by the durable harness or
// a sequence of output pieces. Ignore metadata and non-text output.
fn fixture_output(value json2.Any) !string {
	if value !is map[string]json2.Any { return error(unavailable) }
	row := value.as_map()
	if 'output' !in row { return str_field(row, 'text') }
	output := field(row, 'output')
	if output is json2.Null { return '' }
	if output !is []json2.Any || output.len > 4096 { return error(unavailable) }
	mut text := strings.new_builder(128)
	for piece in output.as_array() {
		if piece !is map[string]json2.Any { return error(unavailable) }
		if str_field(piece, 'type') == 'text' {
			if field(piece, 'text') !is string { return error(unavailable) }
			data := str_field(piece, 'text')
			if data.len > 1_048_576 - text.len { return error(unavailable) }
			text.write_string(data)
		}
	}
	return text.str()
}

pub fn run_tool(part []Tool, name string, args json2.Any, ctx context.Context) !string {
	if !label(name) || args !is map[string]json2.Any || thing_cancelled(ctx) { return error(unavailable) }
	for tool in part {
		if tool.name != name { continue }
		raw := model.encode(args)
		if raw.len > 1_048_576 { return error(unavailable) }
		// The validator and action each get a detached value.
		valid := tool.accept(thing_json(raw)!)
		if !contracts.fixture_tool_run(true, tool.version > 0, !thing_cancelled(ctx), valid, raw.len) {
			return error(unavailable)
		}
		answer := tool.execute(rand.uuid_v4(), thing_json(raw)!)!
		if thing_cancelled(ctx) { return error(unavailable) }
		text := fixture_output(answer)!
		if !contracts.fixture_tool_run(true, tool.version > 0, !thing_cancelled(ctx), valid, text.len) {
			return error(unavailable)
		}
		return text
	}
	return error('no tool ' + name)
}
