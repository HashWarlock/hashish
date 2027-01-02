module roomplugins

// Pi apps/roam/plugins/preferences (MIT, docs/vroom/PI-LICENSE).
// Declarations are trusted V code, fixed for this binary. No client,
// database row or plugin manifest supplies validators or migrations.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_principal }
import hashish.internal.roomregistry
import hashish.internal.schema { schema_integer }
import json2

pub const detail_key = 'pi.transcript.detail'
pub const commands_key = 'pi.commands.keys'
pub const personal_conflict = 'Personal preference changed'
const personal_invalid = 'Invalid personal preference'

struct PersonalDefinition {
	key      string
	version  i64
	fallback json2.Any = json2.null
	validate ?fn (json2.Any) bool
	migrate  ?fn (json2.Any, i64) !json2.Any
}

fn personal_key(key string) bool {
	return key.len in 1 .. 257 && dotted_identifier(key)
}

fn detail_value(value json2.Any) bool {
	level, outside := schema_integer(value)
	return contracts.personal_detail(level, outside == 0)
}

fn theme_value(value json2.Any) bool {
	return value is string && value in ['system', 'light', 'dark']
}

fn commands_value(value json2.Any) bool {
	if value !is map[string]json2.Any || '$schema' in value.as_map() { return false }
	roomregistry.read_key_entries(json2.encode(value)) or { return false }
	return true
}

fn language_value(value json2.Any) bool {
	if value is json2.Null { return true }
	if value !is string || value.str().len !in 2 .. 36 { return false }
	for i, part in value.str().split('-') {
		if part.len !in 1 .. 9 || (i == 0 && part.len < 2) { return false }
		for c in part {
			if !c.is_letter() && (i == 0 || !c.is_digit()) { return false }
		}
	}
	return true
}

fn (d PersonalDefinition) accepts(value json2.Any) bool {
	check := d.validate or { return false }
	return check(value)
}

fn (d PersonalDefinition) registered() bool {
	return contracts.personal_declaration(personal_key(d.key), d.version, d.migrate != none,
		d.accepts(d.fallback))
}

fn personal_lookup(key string, definitions []PersonalDefinition) ?PersonalDefinition {
	for item in definitions {
		if item.key == key && item.registered() { return item }
	}
	return none
}

fn personal_definitions() []PersonalDefinition {
	return [
		PersonalDefinition{ key: detail_key, version: 1, fallback: 2, validate: detail_value },
		PersonalDefinition{ key: 'pi.chrome.theme', version: 1, fallback: 'system', validate: theme_value },
		PersonalDefinition{ key: 'pi.chrome.language', version: 1, validate: language_value },
		PersonalDefinition{ key: commands_key, version: 1, fallback: map[string]json2.Any{}, validate: commands_value },
	]
}

fn (d PersonalDefinition) effective(row PersonalRow) json2.Any {
	mut candidate := row.value
	match contracts.personal_source(d.version, row.version) {
		1 {}
		2 {
			migrate := d.migrate or { return d.fallback }
			candidate = migrate(row.value, row.version) or { return d.fallback }
		}
		else { return d.fallback }
	}
	return d.wire(d.version, candidate)
}

fn (d PersonalDefinition) wire(version i64, value json2.Any) json2.Any {
	if contracts.personal_value(d.version, version, d.accepts(value)) { return value }
	return d.fallback
}

fn (d PersonalDefinition) response(row PersonalRow) json2.Any {
	return {
		'key':      json2.Any(d.key)
		'version':  d.version
		'value':    d.effective(row)
		'revision': row.revision
	}
}

fn personal_request(root string, user string, save bool, args map[string]json2.Any,
	definitions []PersonalDefinition) !json2.Any {
	key := str_field(args, 'key')
	if !valid_principal(user) || !personal_key(key) || (!save && args.len != 1)
		|| (save && (args.len != 4 || 'value' !in args)) {
		return error(personal_invalid)
	}
	d := personal_lookup(key, definitions) or {
		if save { return error(personal_invalid) }
		return PersonalDefinition{ key: key }.response(PersonalRow{})
	}
	scope := personal_scope(root, user, key)!
	if !save { return d.response(personal_read(root, scope)!) }
	version, bad_version := schema_integer(field(args, 'version'))
	revision, bad_revision := schema_integer(field(args, 'revision'))
	value := field(args, 'value')
	if bad_version != 0 || bad_revision != 0 || revision < 0 || revision >= 2147483647
		|| version != d.version || !d.accepts(value) {
		return error(personal_invalid)
	}
	return d.response(d.save(root, scope, version, value, revision)!)
}

pub fn personal_preference(root string, user string, save bool, args map[string]json2.Any) !json2.Any {
	return personal_request(root, user, save, args, personal_definitions())!
}
