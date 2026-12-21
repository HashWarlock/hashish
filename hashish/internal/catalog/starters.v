module catalog

import json2

// Compile every starter into the binary so initialization needs neither a
// checkout of Hashstack nor an installed runtime for the chosen product.
fn starter(id string, stack string) !(map[string]string, []json2.Any, []json2.Any) {
	mut files := map[string]string{}
	mut apis := []json2.Any{}
	if stack == 'catalog' {
		return files, []json2.Any{}, apis
	}

	// The schema limits product IDs to slugs before interpolation into paths,
	// source, toolchain tasks, and JSON.
	match stack {
		'v-cli' {
			module_name := (if id[0].is_digit() { 'app_' } else { '' }) + id.replace('-', '_')
			files['mise.toml'] = $embed_file('@VMODROOT/templates/v-cli/mise.toml.tmpl').to_string().replace('{{id}}', id)
			files['v.mod'] = $embed_file('@VMODROOT/templates/v-cli/v.mod.tmpl').to_string().replace('{{module}}', module_name)
			files['cmd/${id}/main.v'] = $embed_file('@VMODROOT/templates/v-cli/main.v.tmpl').to_string().replace('{{id}}', id)
			files['cmd/${id}/main_test.v'] = $embed_file('@VMODROOT/templates/v-cli/main_test.v.tmpl').to_string()
		}
		'node-cli', 'node-http' {
			files['mise.toml'] = $embed_file('@VMODROOT/templates/node/mise.toml.tmpl').to_string()
			files['package.json'] = $embed_file('@VMODROOT/templates/node/package.json.tmpl').to_string().replace('{{id}}', id)
			if stack == 'node-cli' {
				files['src/index.mjs'] = $embed_file('@VMODROOT/templates/node-cli/index.mjs.tmpl').to_string()
				files['test/cli.test.mjs'] = $embed_file('@VMODROOT/templates/node-cli/cli.test.mjs.tmpl').to_string()
			} else {
				files['src/index.mjs'] = $embed_file('@VMODROOT/templates/node-http/index.mjs.tmpl').to_string()
				files['src/handler.mjs'] = $embed_file('@VMODROOT/templates/node-http/handler.mjs.tmpl').to_string()
				files['test/http.test.mjs'] = $embed_file('@VMODROOT/templates/node-http/http.test.mjs.tmpl').to_string()
				files['docs/openapi.json'] = $embed_file('@VMODROOT/templates/node-http/openapi.json.tmpl').to_string().replace('{{id}}', id)
				apis << json2.Any({
					'name':        json2.Any('GET /health')
					'protocol':    json2.Any('HTTP')
					'contract':    json2.Any('docs/openapi.json')
					'description': json2.Any('Service liveness check')
				})
			}
		}
		else { return error('Unknown stack: ' + stack) }
	}
	pins := mise_pins(files['mise.toml'])!
	return files, pins, apis
}
