module chord

// Native implementations of Chord MessageValue. Only the trusted host can
// supply functions. The formatting locale is explicit, including in nested calls.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field }
import json2
import math
import time

pub type MessageFunction = fn (string, []json2.Any) !string

pub struct LocalCatalog {
pub:
	plugin    string
	namespace string
	locale    string
	messages  map[string]string
	functions map[string]MessageFunction
	patch     bool
	override  bool
}

fn catalog_slot(plugin string, namespace string, locale string) string {
	return plugin + '\x00' + namespace + '\x00' + locale
}

// A function occupies a real key in its catalog. Composition and conflict
// resolution therefore use exactly the same order as literal messages.
pub fn local_messages(items []LocalCatalog) !TranslationIndex {
	if items.len > 256 { return error('Too many catalogs') }
	mut compiled := map[string]map[string]MessageFunction{}
	mut groups := map[string]int{}
	mut sources := []TranslationSource{}
	mut patches := []TranslationPatch{}
	mut total := 0
	for item in items {
		tag := canonical_locale(item.locale) or { return error('Invalid catalog locale') }
		slot := catalog_slot(item.plugin, item.namespace, tag)
		if !registry_name(item.plugin) || !registry_name(item.namespace) || slot in compiled
			|| (!item.patch && item.override) || item.messages.len > 256 || item.functions.len > 256 {
			return error('Invalid local catalog')
		}
		total += item.messages.len + item.functions.len
		if total > 4096 { return error('Too many messages') }
		mut texts := item.messages.clone()
		for key, _ in item.functions {
			if key in texts { return error('Duplicate message') }
			texts[key] = ''
		}
		for key, value in texts {
			if key.len > 256 || value.len > 4096 { return error('Oversized message') }
		}
		compiled[slot] = item.functions.clone()
		if item.patch {
			patches << TranslationPatch{ plugin: item.plugin, namespace: item.namespace, locale: tag, messages: texts, override: item.override }
			continue
		}
		group := catalog_slot(item.plugin, item.namespace, '')
		if group !in groups {
			groups[group] = sources.len
			sources << TranslationSource{ plugin: item.plugin, namespace: item.namespace }
		}
		pos := groups[group]
		mut catalogs := sources[pos].catalogs.clone()
		catalogs << TranslationCatalog{ locale: tag, messages: texts }
		sources[pos] = TranslationSource{ ...sources[pos], catalogs: catalogs }
	}
	index := compose_translations(sources, patches)!
	return TranslationIndex{ ...index, functions: compiled }
}

// Chord contracts/message.ts. Bound the count and individual string lengths
// before copying a payload into page state or giving it to a callback.
pub fn valid_message_data(data map[string]json2.Any) bool {
	if data.len != 3 { return false }
	for key in ['namespace', 'key'] {
		value := field(data, key)
		if value !is string { return false }
		if value.len > 256 || !utf8.validate_str(value) { return false }
	}
	if field(data, 'params') !is []json2.Any { return false }
	args := field(data, 'params').as_array()
	if !contracts.surface_message(true, true, true, args.len) { return false }
	return valid_arguments(args, false)
}

fn valid_arguments(args []json2.Any, local bool) bool {
	for param in args {
		match param {
			map[string]json2.Any, time.Time { return false }
			[]json2.Any {
				if !contracts.catalog_list(local, param.len, true, 0) { return false }
				mut bytes := 0
				for item in param {
					if item !is string { return false }
					if item.len > 4096 || !utf8.validate_str(item) { return false }
					bytes += item.len
					if !contracts.catalog_list(local, param.len, true, bytes) { return false }
				}
			}
			string {
				if param.len > 4096 || !utf8.validate_str(param) { return false }
			}
			f32, f64 {
				if math.is_nan(param.f64()) || math.is_inf(param.f64(), 0) { return false }
			}
			else {}
		}
	}
	return true
}

// Local callbacks can also receive flat lists of strings. Never use this
// entry point to decode untrusted MessageData on a transport.
pub fn (l &Language) render_local(namespace string, key string, args []json2.Any) !RenderedMessage {
	if namespace.len > 256 || key.len > 256 || !utf8.validate_str(namespace) || !utf8.validate_str(key)
		|| !contracts.surface_message(true, true, true, args.len) || !valid_arguments(args, true) {
		return error('Invalid local message')
	}
	return l.lookup(namespace, key, namespace, args, true)
}

fn (l &Language) evaluate(plugin string, namespace string, tag string, key string, literal string, args []json2.Any) !string {
	callback := l.translations.functions[catalog_slot(plugin, namespace, tag)][key] or { return literal }
	rendered := callback(l.formats, args.clone())!
	if rendered.len > 4096 || !utf8.validate_str(rendered) {
		return error('Invalid message output')
	}
	return rendered
}

fn (l &Language) lookup(namespace string, key string, expected string, args []json2.Any, plain bool) RenderedMessage {
	source := l.translations.own[namespace] or { return unknown_translation(namespace, key, expected) }
	first := source.catalogs[source.first]
	if !contracts.surface_message(key in first, namespace == expected, plain, args.len) {
		return unknown_translation(namespace, key, expected)
	}
	mut reports := []MessageReport{}
	catalogs := l.translations.catalogs[namespace]
	for i, tag in l.chain {
		mut failed := false
		mut missing := true
		mut same := false
		if winner := catalogs[tag] {
			if literal := winner.messages[key] {
				missing = false
				same = winner.plugin == source.plugin
				text := l.evaluate(winner.plugin, namespace, tag, key, literal, args) or {
					failed = true
					reports << MessageReport{ kind: 'failed', namespace: namespace, key: key, locale: tag, plugin: winner.plugin }
					''
				}
				if !failed { return l.found(namespace, key, text, i, mut reports) }
			}
		}
		own := source.catalogs[tag]
		if contracts.surface_original(key in own, same, failed, missing) {
			text := l.evaluate(source.plugin, namespace, tag, key, own[key], args) or {
				return l.failed(namespace, key, mut reports)
			}
			return l.found(namespace, key, text, i, mut reports)
		}
	}
	text := l.evaluate(source.plugin, namespace, source.first, key, first[key], args) or {
		return l.failed(namespace, key, mut reports)
	}
	return l.found(namespace, key, text, l.chain.len, mut reports)
}
