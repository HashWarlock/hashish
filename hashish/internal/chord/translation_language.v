module chord

// Per-render data from packages/chord/src/surfaces/language.ts and the
// string-only subset of messages.ts. A language has no global side effects.
import hashish.internal.model { field, str_field }
import json2

pub struct Language {
pub:
	locale       string
	formats      string
	dir          string
	chain        []string
	translations TranslationIndex
}

pub struct MessageReport {
pub:
	kind      string
	namespace string
	key       string
	locale    string
	used      string
	expected  string
}

pub struct RenderedMessage {
pub:
	text    string
	reports []MessageReport
}

// Create a language for a particular canonical locale, including a locale
// for which the registry has no exact entry. Its bases are still candidates.
pub fn create_language(locale string, index TranslationIndex, preferred []string) !Language {
	tag := canonical_locale(locale) or { return error('Invalid language locale') }
	return Language{
		locale:       tag
		formats:      format_locale(tag, preferred)
		dir:          locale_direction(tag)
		chain:        locale_chain(tag)
		translations: index
	}
}

// Select one of the offered catalogs before building its fallback chain.
pub fn (index &TranslationIndex) language(pick string, preferred []string) !Language {
	return create_language(resolve_locale(pick, preferred, index.locales), index, preferred)
}

fn unknown_translation(namespace string, key string, expected string) RenderedMessage {
	return RenderedMessage{
		text:    key
		reports: [MessageReport{ kind: 'unknown', namespace: namespace, key: key, expected: expected }]
	}
}

fn (l &Language) found(namespace string, key string, text string, position int) RenderedMessage {
	if position == 0 { return RenderedMessage{ text: text } }
	return RenderedMessage{
		text:    text
		reports: [MessageReport{
			kind:      'fallback'
			namespace: namespace
			key:       key
			locale:    l.locale
			used:      l.chain[position] or { '' }
		}]
	}
}

// A partial override can replace some keys while the rest still come from
// the declaration at the same locale. An empty translation is a valid hit.
pub fn (l &Language) render(namespace string, key string) RenderedMessage {
	source := l.translations.own[namespace] or { return unknown_translation(namespace, key, namespace) }
	first := source.catalogs[source.first]
	if key !in first { return unknown_translation(namespace, key, namespace) }
	catalogs := l.translations.catalogs[namespace]
	for i, tag in l.chain {
		if contributed := catalogs[tag] {
			if text := contributed.messages[key] { return l.found(namespace, key, text, i) }
		}
		if own := source.catalogs[tag] {
			if text := own[key] { return l.found(namespace, key, text, i) }
		}
	}
	return l.found(namespace, key, first[key], l.chain.len)
}

// Empty expected allows any declared namespace. String messages ignore
// parameters, but a wire message still requires its parameter list.
pub fn (l &Language) render_data(expected string, data map[string]json2.Any) RenderedMessage {
	namespace := str_field(data, 'namespace')
	name := str_field(data, 'key')
	required := if expected == '' { namespace } else { expected }
	if namespace != required || field(data, 'params') !is []json2.Any
		|| field(data, 'namespace') !is string || field(data, 'key') !is string {
		return unknown_translation(namespace, name, required)
	}
	return l.render(namespace, name)
}
