module hashish

import encoding.utf8
import json2
import math
import regex

// Both validation and requirement paths use the same bundled draft-07 definitions.
// Only the keywords and local references used by these two schemas are supported.
struct CatalogSchema {
	root        json2.Any
	definitions map[string]json2.Any
}

fn catalog_schema(source string) !CatalogSchema {
	root := parse_json(source)!
	return CatalogSchema{ root: root, definitions: field(root.as_map(), 'definitions').as_map() }
}

fn (schema CatalogSchema) resolve(spec json2.Any) !map[string]json2.Any {
	rule := spec.as_map()
	if reference := rule[r'$ref'] {
		name := reference.str().trim_string_left('#/definitions/')
		target := schema.definitions[name] or { return error('Unknown schema reference: ${reference}') }
		return target.as_map()
	}
	return rule
}

fn schema_type(value json2.Any, wanted string) bool {
	return match wanted {
		'string' { value is string }
		'object' { value is map[string]json2.Any }
		'array' { value is []json2.Any }
		'null' { value is json2.Null }
		'boolean' { value is bool }
		'integer' {
			match value {
				f32, f64 { math.is_finite(value.f64()) && math.trunc(value.f64()) == value.f64() }
				i8, i16, i32, int, i64, u8, u16, u32, u64 { true }
				else { false }
			}
		}
		else { false }
	}
}

// ECMAScript trim and \S count the byte-order mark, but exclude Next Line.
fn catalog_blank(text string) bool {
	for ch in text.runes_iterator() {
		if ch == 0x85 || (ch != 0xfeff && !utf8.is_space(ch)) {
			return false
		}
	}
	return true
}

fn schema_pattern(text string, pattern string) !bool {
	if pattern == r'\S' { return !catalog_blank(text) }
	// The only alternation in the shipped anchored patterns allows an empty value.
	if pattern.starts_with(r'^$|') && text == '' { return true }
	body := pattern.trim_string_left(r'^$|')
	// V's .* stops at the first trailing token and accepts line breaks.
	// The timestamp allows arbitrary single-line text up to the final Z.
	if body.ends_with(r'.*Z$') {
		if !text.ends_with('Z') || text.contains_any('\r\n') || text.contains('\u2028')
			|| text.contains('\u2029') {
			return false
		}
		prefix := regex.regex_opt(body.trim_string_right(r'.*Z$'))!
		return prefix.matches_string(text)
	}
	re := regex.regex_opt(body)!
	start, end := re.match_string(text)
	return start == 0 && end == text.len
}

fn (schema CatalogSchema) verify(spec json2.Any, value json2.Any, path string, mut issues []string) ! {
	rule := schema.resolve(spec)!
	if wanted := rule['type'] {
		types := wanted.as_array().map(it.str())
		if !types.any(schema_type(value, it)) {
			issues << '${path} must be ${types.join(' or ')}'
			return
		}
	}
	if choices := rule['enum'] {
		if value !is string || value.str() !in choices.as_array().map(it.str()) {
			issues << '${path} must be one of ${choices.as_array().map(it.str()).join(', ')}'
		}
	}
	if minimum := rule['minimum'] {
		if value.f64() < minimum.f64() { issues << '${path} must be >= ${minimum}' }
	}
	if maximum := rule['maximum'] {
		if value.f64() > maximum.f64() { issues << '${path} must be <= ${maximum}' }
	}
	match value {
		string {
			if limit := rule['maxLength'] {
				if value.runes().len > limit.int() {
					issues << '${path} must NOT have more than ${limit} characters'
					return
				}
			}
			if pattern := rule['pattern'] {
				if !schema_pattern(value, pattern.str())! {
					issues << '${path} must match pattern "${pattern}"'
				}
			}
		}
		[]json2.Any {
			mut seen := map[string]bool{}
			unique := field(rule, 'uniqueItems').bool()
			for i, item in value {
				if unique {
					key := encode(item)
					if key in seen { issues << '${path} must NOT have duplicate items' }
					seen[key] = true
				}
				schema.verify(field(rule, 'items'), item, '${path}/${i}', mut issues)!
			}
		}
		map[string]json2.Any {
			if required := rule['required'] {
				for key in required.as_array() {
					if key.str() !in value {
						issues << "${path} must have required property '${key}'"
					}
				}
			}
			properties := if props := rule['properties'] {
				props.as_map()
			} else {
				map[string]json2.Any{}
			}
			extra := field(rule, 'additionalProperties')
			for name, item in value {
				subpath := '${path}/${name}'
				if names := rule['propertyNames'] {
					schema.verify(names, name, subpath, mut issues)!
				}
				if child := properties[name] {
					schema.verify(child, item, subpath, mut issues)!
				} else if extra is map[string]json2.Any {
					schema.verify(extra, item, subpath, mut issues)!
				} else if extra is bool && !extra {
					issues << '${path} must NOT have additional properties ${name}'
				}
			}
		}
		else {}
	}
}

fn (schema CatalogSchema) validate(data map[string]json2.Any, file string) ! {
	mut issues := []string{}
	schema.verify(schema.root, data, file, mut issues)!
	if issues.len > 0 { return error(issues.join('\n')) }
}

fn (schema CatalogSchema) check_path(path string) ! {
	if path == 'quality' || path.starts_with('quality.') || path in ['meta.digest', 'meta.lastGenerated',
		'decisions.count', 'decisions.examples'] {
		return error('Cannot require generated field: ${path}')
	}
	mut spec := schema.root
	for segment in path.split('.') {
		rule := schema.resolve(spec)!
		if segment == '*' && 'items' in rule {
			spec = field(rule, 'items')
		} else if 'properties' in rule && segment in field(rule, 'properties').as_map() {
			spec = field(field(rule, 'properties').as_map(), segment)
		} else {
			return error('Unknown requirement in standards.json: ${path}')
		}
	}
}

fn missing_fields(value json2.Any, keys []string, path string, mut missing map[string]bool) {
	if keys.len == 0 {
		if value is json2.Null || (value is string && catalog_blank(value))
			|| (value is []json2.Any && value.len == 0) {
			missing[path] = true
		}
		return
	}
	key := keys[0]
	if key == '*' {
		for i, entry in value.as_array() {
			missing_fields(entry, keys[1..], '${path}.${i}', mut missing)
		}
	} else {
		next := if path == '' { key } else { '${path}.${key}' }
		missing_fields(field(value.as_map(), key), keys[1..], next, mut missing)
	}
}

// Preserve the order in standards.apply, followed by rules activated by traits.
// Validate all declarations, even those not selected by this product.
fn evaluate(product map[string]json2.Any, standards map[string]json2.Any) !([]string, []string) {
	product_spec := catalog_schema($embed_file('@VMODROOT/schemas/product.schema.json').to_string())!
	standards_spec := catalog_schema($embed_file('@VMODROOT/schemas/standards.schema.json').to_string())!
	product_spec.validate(product, 'product.json')!
	standards_spec.validate(standards, 'standards.json')!
	traits := field(standards, 'traits').as_map()
	rules := field(standards, 'rules').as_map()
	selected := field(product, 'traits').as_array().map(it.str())
	for key in selected {
		if key !in traits { return error('Unknown trait: ${key}') }
	}
	mut active := map[string]bool{}
	for id in field(standards, 'apply').as_array() {
		if id.str() !in rules { return error('Unknown rule: ${id}') }
		active[id.str()] = true
	}
	for _, trait in traits {
		for id in field(trait.as_map(), 'rules').as_array() {
			if id.str() !in rules { return error('Unknown rule: ${id}') }
		}
	}
	for _, rule in rules {
		for path in field(rule.as_map(), 'requires').as_array() {
			product_spec.check_path(path.str())!
		}
	}
	for key in selected {
		for id in field(field(traits, key).as_map(), 'rules').as_array() {
			active[id.str()] = true
		}
	}
	mut missing := map[string]bool{}
	for id, _ in active {
		for path in field(field(rules, id).as_map(), 'requires').as_array() {
			missing_fields(product, path.str().split('.'), '', mut missing)
		}
	}
	return active.keys(), missing.keys()
}
