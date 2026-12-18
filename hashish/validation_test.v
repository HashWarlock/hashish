module hashish

import json2

fn schema_product() !map[string]json2.Any {
	source := $embed_file('@VMODROOT/defaults/product.json').to_string()
	mut product := parse_json(source)!.as_map()
	product['meta'] = parse_json('{"id":"test-2","status":"draft","lastGenerated":"","sources":[],"digest":""}')!
	product['identity'] = parse_json('{"name":"Test","aliases":[],"description":"","source":"manual"}')!
	return product
}

fn test_schema_shape_and_patterns() ! {
	standards := parse_json($embed_file('@VMODROOT/defaults/standards.json').to_string())!.as_map()
	mut product := schema_product()!
	product['components'] = parse_json('[{}]')!
	product['traits'] = strings_any(['api', 'api'])
	product['stack'] = 'unsupported'
	product['decisions'] = parse_json('{"count": -0.5, "examples":[], "location":"docs/decisions"}')!
	product['extra'] = true
	evaluate(product, standards) or {
		for part in ['components/0', 'traits', 'stack', 'decisions/count', 'extra'] {
			assert err.msg().contains(part)
		}
		return
	}
	assert false
}

fn test_schema_identifiers_are_safe_for_generated_filenames() ! {
	standards := parse_json($embed_file('@VMODROOT/defaults/standards.json').to_string())!.as_map()
	mut product := schema_product()!
	mut meta := field(product, 'meta').as_map()
	for bad in ['', ' ', '../name', 'a--b', 'a-', 'a\n', 'a\nb', 'X', 'a'.repeat(129)] {
		meta['id'] = bad
		product['meta'] = meta
		evaluate(product, standards) or {
			assert err.msg().contains('/meta/id')
			continue
		}
		assert false, 'invalid ID accepted'
	}
}

fn test_schema_requirements_and_trait_order() ! {
	mut product := schema_product()!
	product['traits'] = strings_any(['archive'])
	product['dataObjects'] = parse_json('[{"name":"A","description":"","retention":"30d"},{"name":"B","description":""}]')!
	standards := parse_json('{
		"philosophy": [],"apply":["metadata"],
		"traits": {"archive":{"description":"Storage","rules":["retention","metadata"]}},
		"rules":{
			"metadata":{"statement":"Describe the service","requires":["identity.description","components"]},
			"retention":{"statement":"Classify data","requires":["dataObjects.*.retention","identity.description","apis.exposes.*.contract"]}
		}
	}')!.as_map()
	active, missing := evaluate(product, standards)!
	assert active == ['metadata', 'retention']
	assert missing == ['identity.description', 'components', 'dataObjects.1.retention']
}

fn test_schema_checks_inactive_rules_too() ! {
	product := schema_product()!
	for path in ['identity.typographicalError', 'components.name', 'apis.exposes.*.missing',
		'quality.warnings', 'meta.digest', 'decisions.count'] {
		standards := parse_json('{"philosophy":[],"apply":[],"traits":{},
			"rules":{"inactive":{"statement":"Test","requires":["${path}"]}}}')!.as_map()
		evaluate(product, standards) or {
			assert err.msg().contains(path)
			continue
		}
		assert false, 'invalid rule accepted'
	}
}

fn test_mise_tool_order_and_hash() ! {
	source := '[tools]\nnode = "24.22.3"\n"a:tool" = { version = "1.2.3" }\n[tasks.test]\nrun = "exit 1"\n'
	pins := mise_pins(source)!
	assert pins.len == 2
	assert str_field(pins[0].as_map(), 'name') == 'Node.js'
	assert str_field(pins[1].as_map(), 'name') == 'a:tool'
	assert str_field(pins[1].as_map(), 'version') == '1.2.3'
	for pin in pins {
		assert str_field(pin.as_map(), 'pinHash') == sha(source)
		assert str_field(pin.as_map(), 'pinFile') == 'mise.toml'
	}
}

fn test_mise_rejects_missing_and_floating_versions() {
	for value in ['', '[tools]', '[tools]\nvlang = "latest"', '[tools]\nvlang = { version = 0.5 }',
		'[tools]\nvlang = "0.5.3-rc1"', '[tools]\nvlang = "0..3"', '[tools]\nvlang = ["0.5.3"]'] {
		mise_pins(value) or {
			assert err.msg().contains('mise.toml')
			continue
		}
		assert false, 'invalid tools accepted'
	}
}

fn test_schema_ecmascript_whitespace_and_timestamp() ! {
	assert catalog_blank('\u00a0\u2000\ufeff')
	assert !catalog_blank('\u0085')
	pattern := r'^$|^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*Z$'
	assert schema_pattern('', pattern)!
	assert schema_pattern('2026-12-10T08:07:02.000Z', pattern)!
	assert !schema_pattern('2026-12-10T\nZ', pattern)!
	assert !schema_pattern('2026-12-10T\u2028Z', pattern)!
}
