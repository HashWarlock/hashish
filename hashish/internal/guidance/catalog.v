module guidance

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { sha }
import json2
import sync

struct Control {
	id        string
	publisher string
	family    string
	title     string
	url       string
	revision  string
}

struct Source {
	controls []Control
}

struct Index {
	controls []Control
	by_id    map[string]int
	search   []string
	families map[string]bool
}

const invalid_catalog = 'Invalid embedded standards catalog'

fn source_bytes() string {
	return $embed_file('@VMODROOT/security/standards/catalog.json').to_string()
}

const fingerprint = sync.new_lazy_lock(fn () string {
	return sha(source_bytes())
})

pub fn catalog_digest() string {
	mut cell := fingerprint
	return cell.get()
}

// Build once on first use. The immutable index holds typed data only. Every
// API call returns fresh JSON so clients cannot modify a later citation.
const library = sync.new_lazy_lock(fn () Index {
	return build_index(source_bytes()) or { Index{} }
})

fn build_index(raw string) !Index {
	source := json2.decode[Source](raw) or { return error(invalid_catalog) }
	if source.controls.len == 0 { return error(invalid_catalog) }
	mut controls := source.controls.clone()
	controls.sort(a.id < b.id)
	mut by_id := map[string]int{}
	mut search := []string{cap: controls.len}
	mut families := map[string]bool{}
	for i, c in controls {
		if c.id == '' || c.id in by_id || c.id != c.id.to_lower_ascii() || c.publisher == ''
			|| c.family == '' || c.title == '' || c.revision == '' || !c.url.starts_with('https://') {
			return error(invalid_catalog)
		}
		by_id[c.id] = i
		families[c.family.to_lower_ascii()] = true
		search << [c.id, c.publisher, c.family, c.title, c.revision].join(' ').to_lower_ascii()
	}
	return Index{controls, by_id, search, families}
}

fn standards() !Index {
	mut cell := library
	index := cell.get()
	if index.controls.len == 0 { return error(invalid_catalog) }
	return index
}

fn (c Control) citation() map[string]json2.Any {
	return {
		'id':        json2.Any(c.id)
		'publisher': c.publisher
		'family':    c.family
		'title':     c.title
		'url':       c.url
		'revision':  c.revision
	}
}

// Accept both AC-2(1) and the catalog's dotted enhancement notation.
fn search_text(query string) string {
	text := query.trim_space().to_lower_ascii()
	if text.ends_with(')') && text.contains('-') {
		name, enhancement := text.split_once('(') or { return text }
		number := enhancement[..enhancement.len - 1]
		if number != '' && number.bytes().all(it.is_digit()) {
			return name.trim_space() + '.' + number
		}
	}
	return text
}

// An exact ID selects the control and its enhancements. Other searches
// match every term. IDs are ordered bytewise within the result.
pub fn catalog(query string, limit int) !json2.Any {
	if !contracts.guidance_search(query.len, limit) || !utf8.validate_str(query) {
		return error('Expected a UTF-8 search of up to 256 bytes and a limit from 1 to 100')
	}
	index := standards()!
	text := search_text(query)
	terms := text.fields()
	family_only := text in index.families
	code := if text in index.by_id { text } else { 'nist.' + text }
	exact := code in index.by_id
	prefix := code + '.'
	mut matches := 0
	mut items := []json2.Any{cap: limit}
	for i, control in index.controls {
		if exact {
			if control.id != code && !control.id.starts_with(prefix) { continue }
		} else if family_only {
			if control.family.to_lower_ascii() != text { continue }
		} else if !terms.all(index.search[i].contains(it)) {
			continue
		}
		matches++
		if items.len < limit { items << json2.Any(control.citation()) }
	}
	return {
		'catalogDigest': json2.Any(catalog_digest())
		'total':         index.controls.len
		'matches':       matches
		'truncated':     matches > items.len
		'items':         items
	}
}
