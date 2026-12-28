module chord

import hashish.internal.contracts

// Chord surfaces/language.ts and surfaces/translations.ts, MIT (docs/vroom/PI-LICENSE).
// This parser covers the catalog profile in docs/vroom/locale.md. It works
// independently of the process locale. Invalid and unsupported inputs are skipped.
pub fn canonical_locale(locale string) ?string {
	if locale.len < 2 || locale.len > 255 { return none }
	parts := locale.to_lower().split('-')
	for part in parts {
		if part.len == 0 || part.len > 8 || !part.bytes().all(it.is_alnum()) { return none }
	}
	lang := parts[0]
	if lang.len < 2 || lang.len == 4 || !lang.bytes().all(it.is_letter()) { return none }
	alias := locale_alias(lang)
	mut result := [alias]
	mut position := 1
	if position < parts.len && parts[position].len == 4 && parts[position].bytes().all(it.is_letter()) {
		result << if parts[position] == 'qaai' { 'Zinh' } else { parts[position].capitalize() }
		position++
	} else if lang in ['sh', 'hbs'] {
		result << 'Latn'
	}
	if position < parts.len && ((parts[position].len == 2 && parts[position].bytes().all(it.is_letter()))
		|| (parts[position].len == 3 && parts[position].bytes().all(it.is_digit()))) {
		result << locale_region(parts[position].to_upper())
		position++
	} else if lang == 'cnr' {
		result << 'ME'
	} else if lang in ['prs', 'tnf', 'drw'] {
		result << 'AF'
	} else if lang == 'swc' {
		result << 'CD'
	}
	mut variants := []string{}
	mut posix := false
	for position < parts.len && parts[position].len != 1 {
		part := parts[position]
		if part.len < 5 && !(part.len == 4 && part[0].is_digit()) { return none }
		if part == 'posix' {
			if posix { return none }
			posix = true
		} else {
			variant := if part == 'heploc' { 'alalc97' } else { part }
			if variant in variants { return none }
			variants << variant
		}
		position++
	}
	variants.sort()
	result << variants
	mut keywords := []string{}
	mut keys := []string{}
	if position < parts.len && parts[position] == 'u' {
		position++
		for position < parts.len && parts[position].len > 1 {
			keyword := parts[position]
			if keyword.len != 2 || !keyword[1].is_letter() || keyword in keys { return none }
			keys << keyword
			position++
			start := position
			for position < parts.len && parts[position].len > 2 { position++ }
			kind := parts[start..position].join('-')
			keywords << if kind in ['', 'true'] { keyword } else { keyword + '-' + kind }
		}
		if keywords.len == 0 { return none }
	}
	if posix && 'va' !in keys { keywords << 'va-posix' }
	if keywords.len > 0 {
		keywords.sort()
		result << 'u'
		result << keywords
	}
	if position < parts.len {
		if parts[position] != 'x' || position + 1 == parts.len { return none }
		result << parts[position..]
	}
	tag := result.join('-')
	if tag.len > 255 { return none }
	return tag
}

fn locale_chain(locale string) []string {
	mut result := [locale]
	for i := locale.len - 1; i > 0; i-- {
		if locale[i] == `-` { result << locale[..i] }
	}
	return result
}

fn related_locale(a string, b string) bool {
	return a.all_before('-') == b.all_before('-') && locale_script(a) == locale_script(b)
}

// match_locale receives canonical offered tags. Exact tags and successively
// shorter prefixes win before a same-language, same-script alternative.
pub fn match_locale(preferred []string, offered []string) ?string {
	for wanted in preferred {
		tag := canonical_locale(wanted) or { continue }
		for base in locale_chain(tag) {
			if base in offered { return base }
		}
		for candidate in offered {
			if related_locale(tag, candidate) { return candidate }
		}
	}
	return none
}

// resolve_locale interprets the empty pick as an unset user preference.
pub fn resolve_locale(pick string, preferred []string, offered []string) string {
	selected := if pick == '' { '' } else { match_locale([pick], offered) or { '' } }
	device := if selected != '' { '' } else { match_locale(preferred, offered) or { '' } }
	return match contracts.language_source(selected != '', device != '', 'en' in offered, offered.len == 0) {
		1 { selected }
		2 { device }
		3 { 'en' }
		else { offered[0] }
	}
}

// format_locale selects a format tag. Formatting dates or numbers is the host's job.
pub fn format_locale(locale string, preferred []string) string {
	for wanted in preferred {
		tag := canonical_locale(wanted) or { continue }
		if related_locale(locale, tag) { return tag }
	}
	return locale
}
