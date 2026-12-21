module catalog

import hashish.internal.model { sha }
import json2
import toml

// Parse the checked-in manifest as data only. No mise tasks, hooks or local overrides.
fn mise_pins(source string) ![]json2.Any {
	manifest := toml.parse_text(source) or { return error('Cannot parse mise.toml: ${err}') }
	tools := manifest.value('tools')
	if tools !is map[string]toml.Any || tools.as_map().len == 0 {
		return error('No [tools] declared in mise.toml')
	}
	hash := sha(source)
	mut pins := []json2.Any{}
	for tool, config in tools.as_map() {
		value := if config is map[string]toml.Any { config.value('version') } else { config }
		tool_version := if value is string { value.string() } else { '' }
		parts := tool_version.split('.')
		if parts.len != 3 || parts.any(it == '' || !it.bytes().all(it.is_digit())) {
			return error('Expected an exact X.Y.Z version for ${tool} in mise.toml')
		}
		name := if tool == 'node' { 'Node.js' } else { tool }
		pins << json2.Any({
			'name':    json2.Any(name)
			'version': tool_version
			'pinFile': 'mise.toml'
			'pinHash': hash
		})
	}
	return pins
}
