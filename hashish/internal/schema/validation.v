module schema

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, render }
import json2
import math
import regex

// Support the draft-07 subset used by bundled and generated Hashish schemas.
// Decoding, traversal, regex matching and diagnostic paths stay in this adapter.
pub struct CatalogSchema {
	definitions map[string]json2.Any
pub:
	root json2.Any
}

pub fn catalog_schema(source string) !CatalogSchema {
	root := parse_json(source)!
	return CatalogSchema{ root: root, definitions: field(root.as_map(), 'definitions').as_map() }
}

pub fn (schema CatalogSchema) resolve(spec json2.Any) !map[string]json2.Any {
	rule := spec.as_map()
	if reference := rule[r'$ref'] {
		name := reference.str().trim_string_left('#/definitions/')
		target := schema.definitions[name] or { return error('Unknown schema reference: ${reference}') }
		return target.as_map()
	}
	return rule
}

pub fn schema_type(value json2.Any, wanted string) bool {
	kind := match value {
		string { 'string' }
		map[string]json2.Any { 'object' }
		[]json2.Any { 'array' }
		json2.Null { 'null' }
		bool { 'boolean' }
		i8, i16, i32, int, i64, u8, u16, u32, u64 { 'integer' }
		f32, f64 {
			n := value.f64()
			// A fractional value is a JSON number. NaN and infinities
			// are never numbers that can be serialized as JSON.
			if math.is_nan(n) || math.is_inf(n, 0) { return false }
			return contracts.schema_type_matches(wanted, 'float', contracts.schema_float_range(n,
				math.trunc(n)))
		}
		else { '' }
	}
	return contracts.schema_type_matches(wanted, kind, 0)
}

// All bounded numbers in Hashish schemas are integers with signed i64 bounds.
// Avoid rounding integer inputs through f64 or casting an out-of-range float.
pub fn schema_integer(value json2.Any) (i64, int) {
	match value {
		u64 { return contracts.schema_unsigned(value) }
		f32, f64 {
			n := value.f64()
			outside := contracts.schema_float_range(n, math.trunc(n))
			if outside != 0 { return 0, outside }
			return i64(n), 0
		}
		i8, i16, i32, int, i64, u8, u16, u32 { return value.i64(), 0 }
		else { return 0, contracts.schema_non_integer }
	}
}

fn schema_count(rule map[string]json2.Any, count int, unit string, distinct int, path string,
	mut issues []string) bool {
	minimum := field(rule, 'min' + unit).i64()
	maximum := if limit := rule['max' + unit] { limit.i64() } else { max_i64 }
	unique := unit == 'Items' && field(rule, 'uniqueItems').bool()
	short, long, duplicates := contracts.schema_size(count, minimum, maximum, unique, distinct)
	if short || long {
		limit := if short { minimum } else { maximum }
		comparison := if short { 'fewer' } else { 'more' }
		label := match unit {
			'Length' { if limit == 1 { 'character' } else { 'characters' } }
			'Items' { if limit == 1 { 'item' } else { 'items' } }
			else { if limit == 1 { 'property' } else { 'properties' } }
		}
		issues << '${path} must NOT have ${comparison} than ${limit} ${label}'
		return false
	}
	if duplicates { issues << '${path} must NOT have duplicate items' }
	return true
}

fn schema_distinct(items []json2.Any) int {
	mut seen := map[string]bool{}
	for item in items {
		seen[render(item, .canonical)] = true
	}
	return seen.len
}

// ECMAScript trim and \S count the byte-order mark, but exclude Next Line.
pub fn catalog_blank(text string) bool {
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

pub fn (schema CatalogSchema) verify(spec json2.Any, value json2.Any, path string, mut issues []string) ! {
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
	if 'minimum' in rule || 'maximum' in rule {
		actual, outside := schema_integer(value)
		if minimum := rule['minimum'] {
			if !contracts.schema_integer_bound(actual, outside, minimum.i64(), true) {
				issues << '${path} must be >= ${minimum}'
			}
		}
		if maximum := rule['maximum'] {
			if !contracts.schema_integer_bound(actual, outside, maximum.i64(), false) {
				issues << '${path} must be <= ${maximum}'
			}
		}
	}
	match value {
		string {
			if ('maxLength' in rule || 'minLength' in rule)
				&& !schema_count(rule, value.runes().len, 'Length', 0, path, mut issues) {
				return
			}
			if pattern := rule['pattern'] {
				if !schema_pattern(value, pattern.str())! {
					issues << '${path} must match pattern "${pattern}"'
				}
			}
		}
		[]json2.Any {
			distinct := if field(rule, 'uniqueItems').bool() { schema_distinct(value) } else { 0 }
			if !schema_count(rule, value.len, 'Items', distinct, path, mut issues) { return }
			for i, item in value {
				schema.verify(field(rule, 'items'), item, '${path}/${i}', mut issues)!
			}
		}
		map[string]json2.Any {
			if !schema_count(rule, value.len, 'Properties', 0, path, mut issues) { return }
			if required := rule['required'] {
				for key in required.as_array() {
					if !contracts.schema_requirement(key.str() in value, false, false, false, false) {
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
				match contracts.schema_property(name in properties, extra is map[string]json2.Any,
					extra is bool && !extra) {
					contracts.property_declared {
						schema.verify(field(properties, name), item, subpath, mut issues)!
					}
					contracts.property_additional { schema.verify(extra, item, subpath, mut issues)! }
					contracts.property_unrestricted {}
					else { issues << '${path} must NOT have additional properties ${name}' }
				}
			}
		}
		else {}
	}
}

pub fn (schema CatalogSchema) validate(data map[string]json2.Any, file string) ! {
	mut issues := []string{}
	schema.verify(schema.root, data, file, mut issues)!
	if issues.len > 0 { return error(issues.join('\n')) }
}

pub fn (schema CatalogSchema) check_path(path string) ! {
	if !contracts.schema_path_allowed(path.all_before('.'), path) {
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

pub fn missing_fields(value json2.Any, keys []string, path string, mut missing map[string]bool) {
	if keys.len == 0 {
		if !contracts.schema_requirement(true, true, value is json2.Null,
			value is string && catalog_blank(value), value is []json2.Any && value.len == 0) {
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
pub fn evaluate(product map[string]json2.Any, standards map[string]json2.Any) !([]string, []string) {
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
