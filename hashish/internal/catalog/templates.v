module catalog

import hashish.internal.model { field, str_field }
import json2
import strings

// Normalize runs of CR/LF in a Markdown heading without changing the rest of it.
fn heading_name(name string) string {
	mut result := strings.new_builder(name.len)
	mut newline := false
	for ch in name {
		if ch == `\n` || ch == `\r` {
			if !newline {
				result.write_u8(` `)
			}
			newline = true
		} else {
			newline = false
			result.write_u8(ch)
		}
	}
	return result.str()
}

fn templates(product map[string]json2.Any) map[string]string {
	id := str_field(field(product, 'meta').as_map(), 'id')
	identity := field(product, 'identity').as_map()
	name := heading_name(str_field(identity, 'name'))
	description := str_field(identity, 'description')
	stack := str_field(product, 'stack')
	execution := match stack {
		'catalog' { 'No runtime selected. Record deployment constraints before choosing one.' }
		'v-cli' {
			'Compile `cmd/${id}` with [[technology:vlang]]. Review `mise.toml`, then run `mise trust` and `mise install`.
Use `mise run test`, `mise run build` and `mise run start`. Distribute the native executable `bin/${id}`.
Keep argument handling and console I/O at the command boundary. Test the command logic directly.'
		}
		else {
			'Runtime: [[technology:Node.js]]. Review `mise.toml`, then run `mise trust` and `mise install`. Use `mise run test` and `mise run start`.'
		}
	}
	route := if stack == 'node-http' {
		'\n\nThe HTTP boundary exposes [[api:exposes:GET /health]] on loopback.'
	} else {
		''
	}
	connections := if stack == 'node-http' {
		'    client["Local client"] -->|HTTP GET /health| product'
	} else {
		'    %% Add callers, protocols, stores and trust boundaries as they are identified.'
	}
	outcome := if description == '' {
		'Who uses this product and what outcome should change?'
	} else {
		description
	}
	// Resolve slots in one pass. Text in a product name or description stays literal.
	return {
		'docs/SAD.md':           $embed_file('@VMODROOT/templates/docs/SAD.md.tmpl').to_string().replace_each([
			'{{name}}',
			name,
			'{{id}}',
			id,
			'{{description}}',
			outcome,
		])
		'docs/TAD.md':           $embed_file('@VMODROOT/templates/docs/TAD.md.tmpl').to_string().replace_each([
			'{{name}}',
			name,
			'{{execution}}',
			execution + route,
		])
		'docs/network.mmd':      $embed_file('@VMODROOT/templates/docs/network.mmd.tmpl').to_string().replace_each([
			'{{id}}',
			id,
			'{{connections}}',
			connections,
		])
		'docs/templates/ADR.md': $embed_file('@VMODROOT/templates/docs/ADR.md').to_string()
		'docs/templates/DDR.md': $embed_file('@VMODROOT/templates/docs/DDR.md').to_string()
	}
}
