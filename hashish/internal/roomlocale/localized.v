module roomlocale

// Only the pinned build can supply text and message forms. A reader owns
// the selected locale and the original English declarations. Catalogs
// are composed separately per namespace to retain Chord's input limits.
import hashish.internal.chord
import hashish.internal.contracts
import json2

pub struct PluginDescription {
pub:
	title       string
	description string
}

struct MessageForm {
	form  int
	words []string
	shape string
}

struct MessageSet {
	literals map[string]string
	calls    map[string]MessageForm
}

struct LocaleData {
	revision string
	locale   string
	plugins  map[string]PluginDescription
	formats  NativeFormats
	catalogs map[string]MessageSet
}

pub struct PluginReader {
	original LocaleData
	selected LocaleData
pub:
	locale string
}

fn load_plugin_locale(locale string) !LocaleData {
	input := match locale {
		'en' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/en.json').to_string() }
		'de' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/de.json').to_string() }
		'es' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/es.json').to_string() }
		'fr' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/fr.json').to_string() }
		'ja' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/ja.json').to_string() }
		'ko' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/ko.json').to_string() }
		'zh-Hans' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/zh-Hans.json').to_string() }
		'zh-Hant' { $embed_file('@VMODROOT/hashish/internal/roomlocale/localized/zh-Hant.json').to_string() }
		else { return error('Unsupported plugin locale') }
	}
	data := json2.decode[LocaleData](input, strict: true)!
	if data.locale != locale || data.plugins.len != 44 || data.catalogs.len != 41 {
		return error('Invalid plugin language pack')
	}
	return data
}

pub fn plugin_reader(pick string, preferred []string) !PluginReader {
	tag := chord.resolve_locale(pick, preferred, offered)
	base := load_plugin_locale('en')!
	selected := if tag == 'en' { base } else { load_plugin_locale(tag)! }
	if base.revision != selected.revision { return error('Incompatible plugin languages') }
	return PluginReader{base, selected, tag}
}

pub fn (r &PluginReader) namespaces() []string {
	return r.original.catalogs.keys().sorted()
}

pub fn (r &PluginReader) description(plugin string) !PluginDescription {
	base := r.original.plugins[plugin] or { return error('Unknown plugin') }
	return r.selected.plugins[plugin] or { base }
}

fn (r &PluginReader) bind(namespace string, patch bool) !chord.LocalCatalog {
	src := if patch { r.selected } else { r.original }
	words := src.catalogs[namespace] or { return error('Unknown plugin catalog') }
	mut functions := map[string]chord.MessageFunction{}
	for key, body in words.calls {
		functions[key] = bind_localized(body, src.formats)
	}
	return chord.LocalCatalog{
		plugin: if patch { 'pi.translations' } else { namespace }
		namespace: namespace
		locale: src.locale
		messages: words.literals
		functions: functions
		patch: patch
	}
}

pub fn (r &PluginReader) language(namespace string) !PluginLanguage {
	mut entries := [r.bind(namespace, false)!]
	if r.locale != 'en' && namespace in r.selected.catalogs {
		entries << r.bind(namespace, true)!
	}
	index := chord.local_messages(entries)!
	if index.conflicts.len > 0 { return error('Plugin translation conflict') }
	return PluginLanguage{namespace, chord.create_language(r.locale, index, [])!}
}

fn bind_localized(body MessageForm, formats NativeFormats) chord.MessageFunction {
	return fn [body, formats] (locale string, args []json2.Any) !string {
		values := local_values(locale, formats, body.shape, args)!
		return localized_phrase(body.form, values, body.words)!
	}
}

struct LocalValues {
	PhraseValues
	formats NativeFormats
}

fn local_values(locale string, formats NativeFormats, shape string, args []json2.Any) !LocalValues {
	rest := shape.ends_with('*')
	fixed := shape.len - int(rest)
	if !contracts.catalog_arguments(fixed, rest, args.len) { return error('Invalid message arity') }
	mut params := []json2.Any{cap: shape.len}
	for i in 0 .. fixed {
		v := args[i]
		valid := match shape[i] {
			`s` { v is string }
			`b` { v is bool }
			`l` { v is []json2.Any }
			`d` { v is string && v in ['time', 'date', 'year'] }
			`r` { v is string && v in ['first', 'later'] }
			`n`, `?` {
				if v is json2.Null {
					shape[i] == `?`
				} else {
					PhraseValues{locale, args}.num(i)!
					true
				}
			}
			else { false }
		}
		if !valid { return error('Invalid catalog parameter') }
		params << v
	}
	if rest {
		for v in args[fixed..] {
			if v !is string { return error('Expected a text argument') }
		}
		params << json2.Any(args[fixed..].clone())
	}
	return LocalValues{PhraseValues{locale, params}, formats}
}
