module catalog

import hashish.internal.model { field, parse_json, sha, str_field }
import json2

fn test_catalog_is_runtime_free_and_unknown_stacks_fail() ! {
	files, pins, apis := starter('shop', 'catalog')!
	assert files.len == 0 && pins.len == 0 && apis.len == 0
	starter('shop', 'unlisted') or {
		assert err.msg().contains('Unknown stack')
		return
	}
	assert false
}

fn test_v_starter_emits_a_buildable_layout_for_digit_prefixed_ids() ! {
	files, pins, apis := starter('42-shop', 'v-cli')!
	assert files.keys().sorted() == ['cmd/42-shop/main.v', 'cmd/42-shop/main_test.v', 'mise.toml',
		'v.mod']
	assert files['v.mod'].contains("name: 'app_42_shop'")
	assert files['cmd/42-shop/main.v'].contains('Usage: 42-shop')
	assert files['mise.toml'].contains('v -o bin/42-shop cmd/42-shop')
	assert files['mise.toml'].contains('v test .')
	assert files['mise.toml'].contains('v run cmd/42-shop')
	assert apis.len == 0
	assert_starter_pin(pins, files['mise.toml'], 'vlang', '0.5.3')
}

fn assert_starter_pin(pins []json2.Any, manifest string, tool string, version string) {
	assert pins.len == 1
	pin := pins[0].as_map()
	assert str_field(pin, 'name') == tool
	assert str_field(pin, 'version') == version
	assert str_field(pin, 'pinFile') == 'mise.toml'
	assert str_field(pin, 'pinHash') == sha(manifest)
}

fn test_node_templates_keep_their_own_toolchain_and_http_contract() ! {
	for stack in ['node-cli', 'node-http'] {
		files, pins, apis := starter('shop', stack)!
		assert_starter_pin(pins, files['mise.toml'], 'Node.js', '24.22.3')
		assert files['mise.toml'].contains('npm test')
		assert files['mise.toml'].contains('npm start')
		pkg := parse_json(files['package.json'])!.as_map()
		assert str_field(pkg, 'name') == 'shop'
		assert 'dependencies' !in pkg
		if stack == 'node-cli' {
			assert apis.len == 0 && 'docs/openapi.json' !in files
			assert 'test/cli.test.mjs' in files
		} else {
			assert apis.len == 1
			endpoint := apis[0].as_map()
			assert str_field(endpoint, 'name') == 'GET /health'
			spec := parse_json(files[str_field(endpoint, 'contract')])!.as_map()
			assert '/health' in field(spec, 'paths').as_map()
			assert 'test/http.test.mjs' in files
		}
	}
}

fn test_catalog_drafts_match_legacy_bootstrap_and_keep_literal_text() ! {
	mut product := parse_json('{"meta":{"id":"shop"},"identity":{"name":"Shop"},"stack":"catalog"}')!.as_map()
	drafts := templates(product)
	// Bootstrap only refreshes files byte-identical to the original catalog templates.
	assert sha(drafts['docs/TAD.md']) == 'sha256:ef23c6d0b84231a7e542b8e4d48f0019ce670fda7124fb8eecdab15fa44a4fdd'
	assert sha(drafts['docs/network.mmd']) == 'sha256:35f24e77e740814898d2c8c22d94f1504e26cdd92d02be50b08cb403fba30604'
	product['stack'] = 'v-cli'
	product['identity'] = json2.Any({
		'name':        json2.Any('Shop\r\n{{id}}')
		'description': json2.Any('{{name}}')
	})
	design := templates(product)
	assert design['docs/TAD.md'].contains('[[technology:vlang]]')
	assert design['docs/SAD.md'].starts_with('# Shop {{id}} ·')
	assert design['docs/SAD.md'].contains('\n{{name}}\n')
}
