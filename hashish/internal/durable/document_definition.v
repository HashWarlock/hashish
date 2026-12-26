module durable

// Chord's document schema vocabulary has more keywords than the catalog
// validator. Refuse everything we cannot enforce before opening a slot.
// See packages/chord/src/contracts/{snapshot,fingerprint}.ts and PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, render, sha, str_field, strings_any }
import hashish.internal.schema
import json2

const doc_invalid = 'Invalid Vroom document'
const doc_changed = 'Incompatible Vroom document declaration'

struct DocDefinition {
	version     int
	keyed       bool
	persist     bool
	initial     string
	shape       schema.CatalogSchema
	fingerprint string
	digest      string
}

fn doc_json(text string) !json2.Any {
	if text.len > 1048576 { return error(doc_invalid) }
	members := jsonl_members(text, true) or { return error(doc_invalid) }
	raw := parse_json(text) or { return error(doc_invalid) }
	mut budget := JsonlBudget{}
	if !budget.accepts(raw, 0) || members != budget.members { return error(doc_invalid) }
	return raw
}

// These two FNV lanes identify Pi schemas. The local declaration also
// binds the canonical schema's SHA-256 digest, independent of this label.
fn doc_fingerprint(normal string) string {
	return chord_hash64('{"normalFormVersion":2,"value":' + normal + '}')
}

fn chord_hash64(text string) string {
	mut low := u32(0x811c9dc5)
	mut high := u32(0xcbf29ce4)
	for b in text {
		low = (low ^ u32(b)) * u32(0x01000193)
		high = (high ^ u32(b)) * u32(0x01000197)
	}
	return '${high:08x}${low:08x}'
}

fn doc_normal(raw json2.Any) !json2.Any {
	if raw !is map[string]json2.Any { return error(doc_invalid) }
	kind := str_field(raw, 'type')
	if kind !in ['object', 'array', 'string', 'integer', 'number', 'boolean', 'null'] {
		return error(doc_invalid)
	}
	mut out := map[string]json2.Any{}
	for name, value in raw.as_map() {
		match name {
			'title', 'description', 'examples', r'$comment', 'deprecated' { continue }
			'type' { out[name] = value }
			'properties' {
				if kind != 'object' || value !is map[string]json2.Any { return error(doc_invalid) }
				mut props := map[string]json2.Any{}
				for prop, rule in value.as_map() { props[prop] = doc_normal(rule)! }
				out[name] = props
			}
			'additionalProperties' {
				if kind != 'object' { return error(doc_invalid) }
				if value is bool { out[name] = value } else { out[name] = doc_normal(value)! }
			}
			'items' {
				if kind != 'array' { return error(doc_invalid) }
				out[name] = doc_normal(value)!
			}
			'required', 'enum' {
				if (name == 'required' && kind != 'object') || (name == 'enum' && kind != 'string')
					|| value !is []json2.Any || !value.as_array().all(it is string) {
					return error(doc_invalid)
				}
				mut names := value.as_array().map(it.str())
				names.sort()
				out[name] = strings_any(names)
			}
			'minimum', 'maximum', 'minLength', 'maxLength', 'minItems', 'maxItems', 'minProperties',
			'maxProperties' {
				n, status := schema.schema_integer(value)
				if status != 0 || n < -jsonl_safe_max || n > jsonl_safe_max
					|| (kind != 'integer' && n < 0) {
					return error(doc_invalid)
				}
				expected := match name {
					'minimum', 'maximum' { 'integer' }
					'minLength', 'maxLength' { 'string' }
					'minItems', 'maxItems' { 'array' }
					else { 'object' }
				}
				if expected != kind { return error(doc_invalid) }
				out[name] = n
			}
			else { return error('Unsupported Vroom document schema keyword') }
		}
	}
	if kind == 'array' && 'items' !in out { return error(doc_invalid) }
	return out
}

fn (def DocDefinition) checked(value json2.Any) !string {
	if value !is map[string]json2.Any { return error(doc_invalid) }
	def.shape.validate(value, 'document') or { return error('Vroom document does not match its schema') }
	return render(value, .canonical)
}

fn doc_definitions(text string) !map[string]DocDefinition {
	raw := doc_json(text)!
	if raw !is []json2.Any || raw.as_array().len !in 1 .. 257 { return error(doc_invalid) }
	mut defs := map[string]DocDefinition{}
	for item in raw.as_array() {
		if item !is map[string]json2.Any { return error(doc_invalid) }
		query_keys(item, ['name', 'version', 'keyed', 'schema', 'initial', 'persist'])!
		name := str_field(item, 'name')
		version, status := schema.schema_integer(field(item, 'version'))
		if name.len !in 1 .. 129 || name in defs || !name.bytes().all(it.is_digit()
			|| (it >= 97 && it <= 122) || it in [45, 46, 47, 64, 95])
			|| status != 0 || version < 1 || version > 2147483647
			|| ('keyed' in item && field(item, 'keyed') !is bool)
			|| ('persist' in item && field(item, 'persist') !is bool) {
			return error(doc_invalid)
		}
		shape := doc_normal(field(item, 'schema'))!
		if str_field(shape.as_map(), 'type') != 'object' { return error(doc_invalid) }
		canonical := render(shape, .canonical)
		def := DocDefinition{
			version:     int(version)
			keyed:       field(item, 'keyed').bool()
			persist:     field(item, 'persist').bool()
			shape:       schema.catalog_schema(canonical)!
			digest:      sha(canonical)
			fingerprint: doc_fingerprint(canonical)
		}
		defs[name] = DocDefinition{ ...def, initial: def.checked(field(item, 'initial'))! }
	}
	return defs
}

fn doc_manifest(defs map[string]DocDefinition) map[string]json2.Any {
	mut result := map[string]json2.Any{}
	for name, def in defs {
		if !def.persist { continue }
		result[name] = {
			'version':     json2.Any(def.version)
			'keyed':       def.keyed
			'fingerprint': def.fingerprint
			'digest':      def.digest
		}
	}
	return result
}

fn doc_check_manifest(defs map[string]DocDefinition, raw json2.Any) ! {
	if raw !is map[string]json2.Any || raw.as_map().len != defs.values().filter(it.persist).len {
		return error(doc_changed)
	}
	for name, item in raw.as_map() {
		def := defs[name] or { return error(doc_changed) }
		if item !is map[string]json2.Any || item.as_map().len != 4 || field(item, 'keyed') !is bool {
			return error(doc_changed)
		}
		version, status := schema.schema_integer(field(item, 'version'))
		if status != 0 || version <= 0 || version > 2147483647
			|| !contracts.document_compatible(int(version), def.version,
				str_field(item, 'digest') == def.digest && str_field(item, 'fingerprint') == def.fingerprint,
				def.persist && field(item, 'keyed').bool() == def.keyed) {
			return error(doc_changed)
		}
	}
}
