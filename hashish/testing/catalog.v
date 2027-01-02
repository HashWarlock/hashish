module testing

// Pi test/things/catalog.ts (MIT, docs/vroom/PI-LICENSE). V callbacks
// share one signature, so the author supplies arities explicitly.
import hashish.internal.chord
import json2

pub type MessageCatalog = chord.LocalCatalog
pub type CatalogFunction = fn (string, []json2.Any) !string

fn marker_callback(key string) chord.MessageFunction {
	return fn [key] (_ string, _ []json2.Any) !string {
		return 'xx ' + key
	}
}

// Exercise every original key with one per argument unless a list or
// another typed value is supplied. Check an independent replacement of
// each function and literal in the same namespace, through the real index.
pub fn check_catalog(base chord.LocalCatalog, arities map[string]int, samples map[string][]json2.Any) !int {
	if base.patch || base.override || base.functions.len != arities.len {
		return error('Expected one base catalog and an arity for every function')
	}
	index := chord.local_messages([base])!
	lang := chord.create_language(base.locale, index, [])!
	mut literals := map[string]string{}
	mut functions := map[string]chord.MessageFunction{}
	mut keys := base.messages.keys()
	for key in keys { literals[key] = 'xx ' + key }
	for key, _ in base.functions {
		count := arities[key] or { return error('Missing arity for ${key}') }
		if count < 0 || count > 32 { return error('Invalid arity for ${key}') }
		keys << key
		functions[key] = marker_callback(key)
	}
	if keys.len == 0 { return error('Expected at least one message') }
	for key, args in samples {
		if key !in arities || args.len != arities[key] { return error('Invalid sample for ${key}') }
	}
	tag := if lang.locale == 'de' { 'en' } else { 'de' }
	second := chord.LocalCatalog{
		plugin:    base.plugin
		namespace: base.namespace
		locale:    tag
		messages:  literals
		functions: functions
	}
	replaced := chord.create_language(tag, chord.local_messages([second, base])!, [])!
	for key in keys {
		args := samples[key] or { []json2.Any{len: arities[key], init: json2.Any(1)} }
		own := lang.render_local(base.namespace, key, args)!
		if own.reports.len > 0 || own.text.len == 0 || own.text == key {
			return error('Missing text for ${base.namespace}.${key}')
		}
		other := replaced.render_local(base.namespace, key, args)!
		if other.reports.len > 0 || other.text != 'xx ' + key {
			return error('Missing replacement for ${base.namespace}.${key}')
		}
	}
	return keys.len
}
