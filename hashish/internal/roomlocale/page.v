module roomlocale

// Device hints travel only on an interactive map read. Remove them before
// evaluating shared filters or computing any product data.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

pub struct Device {
pub:
	requested bool
	preferred []string
}

pub fn device(args map[string]json2.Any) !Device {
	raw := field(args, 'uiLanguages')
	count := if raw is []json2.Any { raw.len } else { 0 }
	match contracts.web_languages('uiLanguages' in args, raw is []json2.Any, count) {
		0 { return Device{} }
		1 {}
		else { return error('Invalid browser language list') }
	}
	mut preferred := []string{}
	for item in raw.as_array() {
		tag := if item is string { item } else { '' }
		if !contracts.web_language_tag(item is string, tag.len, tag.bytes().all(it.is_alnum() || it == `-`)) {
			return error('Invalid browser language')
		}
		if normalized := chord.canonical_locale(tag) {
			if normalized !in preferred { preferred << normalized }
		}
	}
	return Device{true, preferred}
}

// A snapshot is read by the trusted host in one private transaction. A
// revoked grant, missing store or incompatible version never leaks a pick.
pub fn page(device Device, authorized bool, snapshot map[string]json2.Any) !json2.Any {
	language := field(snapshot, 'pi.chrome.language').as_map()
	theme := field(snapshot, 'pi.chrome.theme').as_map()
	enabled := contracts.web_controls(authorized, snapshot.len > 0,
		field(language, 'version').i64(), field(theme, 'version').i64())
	pick := if enabled { str_field(language, 'value') } else { '' }
	selected := chord.canonical_locale(pick) or { pick }
	choice := contracts.web_choice(pick != '', selected in offered)
	scheme := str_field(theme, 'value')
	mode := contracts.web_scheme(enabled, scheme == 'light', scheme == 'dark')
	locale := chord.resolve_locale(pick, device.preferred, offered)
	view := localized(locale, device.preferred)!
	mut out := {
		'locale':  json2.Any(view.locale)
		'formats': json2.Any(view.formats)
		'dir':     json2.Any(view.dir)
		'labels':  json2.Any(view.labels)
		'scheme':  json2.Any(['system', 'light', 'dark'][mode])
	}
	if enabled {
		out['settings'] = {
			'selected':    json2.Any(selected)
			'unavailable': json2.Any(choice == 2)
			'language':    json2.Any(language)
			'theme':       json2.Any(theme)
			'options':     json2.Any(view.options)
		}
	}
	return out
}
