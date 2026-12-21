module hashish

import json2
import math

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

fn schema_issues(spec json2.Any, value json2.Any) ![]string {
	mut issues := []string{}
	CatalogSchema{}.verify(spec, value, 'input', mut issues)!
	return issues
}

fn test_schema_type_and_exact_integer_limits() ! {
	for invalid in [json2.Any(math.inf(1)), math.inf(-1), math.nan(), 0.25, true, '1', json2.null] {
		assert !schema_type(invalid, 'integer')
	}
	assert schema_type(1.0, 'integer')
	assert !schema_type('text', 'unsupported')
	// These adjacent integers have the same f64 representation.
	bound := parse_json('{"type":"integer","minimum":9007199254740992,"maximum":9007199254740992}')!
	assert schema_issues(bound, i64(9007199254740992))!.len == 0
	assert schema_issues(bound, i64(9007199254740993))! == ['input must be <= 9007199254740992']
	assert schema_issues(bound, i64(9007199254740991))! == ['input must be >= 9007199254740992']
	assert schema_issues(bound, max_u64)! == ['input must be <= 9007199254740992']
	assert schema_issues(bound, 1e30)! == ['input must be <= 9007199254740992']
	assert schema_issues(bound, -1e30)! == ['input must be >= 9007199254740992']
}

fn test_schema_declared_and_additional_properties() ! {
	schema := parse_json('{"type":"object","required":["name"],
		"properties":{"name":{"type":["string","null"]}},
		"additionalProperties":{"type":"boolean"}}')!
	assert schema_issues(schema, parse_json('{"name":null,"flag":true}')!)!.len == 0
	assert schema_issues(schema, parse_json('{"flag":"true"}')!)! == [
		"input must have required property 'name'",
		'input/flag must be boolean',
	]
	closed := parse_json('{"properties":{"name":{"type":"string"}},"additionalProperties":false}')!
	assert schema_issues(closed, parse_json('{"name":false,"hidden":1}')!)! == [
		'input/name must be string',
		'input must NOT have additional properties hidden',
	]
}

fn test_schema_cardinality_and_distinctness() ! {
	spec := parse_json('{"type":"array","minItems":1,"maxItems":2,"uniqueItems":true,
		"items":{"type":"string","maxLength":1}}')!
	assert schema_issues(spec, strings_any(['é', '🍁']))!.len == 0
	assert schema_issues(spec, strings_any(['é🍁']))! == ['input/0 must NOT have more than 1 character']
	assert schema_issues(spec, strings_any(['x', 'x']))! == ['input must NOT have duplicate items']
	assert schema_issues(spec, []json2.Any{})! == ['input must NOT have fewer than 1 item']
	assert schema_issues(spec, strings_any(['x', 'y', 'z']))! == ['input must NOT have more than 2 items']
	open := parse_json('{"type":"array","maxItems":2}')!
	assert schema_issues(open, strings_any(['x', 'x']))!.len == 0
	props := parse_json('{"type":"object","minProperties":1,"maxProperties":2}')!
	assert schema_issues(props, parse_json('{}')!)! == ['input must NOT have fewer than 1 property']
	assert schema_issues(props, parse_json('{"x":1}')!)!.len == 0
	assert schema_issues(props, parse_json('{"x":1,"y":2}')!)!.len == 0
	assert schema_issues(props, parse_json('{"x":1,"y":2,"z":3}')!)! == [
		'input must NOT have more than 2 properties',
	]
}

fn test_schema_unique_items_compare_canonical_object_keys() ! {
	assert sorted_keys(['\ue000', '😀', '\ud7ff', 'a']) == ['a', '\ud7ff', '😀', '\ue000']
	spec := parse_json('{"type":"array","uniqueItems":true,"items":{"type":"object"}}')!
	items := parse_json('[{"😀":2,"a":1},{"a":1,"😀":2}]')!
	assert schema_issues(spec, items)! == ['input must NOT have duplicate items']
}
