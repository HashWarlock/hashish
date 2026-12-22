module knowledge

import encoding.utf8
import hashish.internal.contracts
import json2
import net.urllib

pub fn slug(s string) bool {
	return s.len in 1 .. 65 && s[0] != `-` && !s.ends_with('-')
		&& s.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`)
}

fn valid_segment(s string, limit int) bool {
	return s.len > 0 && s.len <= limit && !s.contains('\x00') && utf8.validate_str(s)
		&& s.trim_space() != ''
}

fn valid_facet(name string, value string) bool {
	return match name {
		'topic', 'intent' { slug(value) }
		'stage', 'owner', 'outcome' { valid_segment(value, 16384) }
		'product' { valid_segment(value, 128) }
		'status' { value in ['open', 'decided', 'closed'] }
		else { false }
	}
}

// Escape each segment independently. Literal slashes and percent signs
// can never collide with separators or a second spelling of the same ID.
fn segment(s string) string {
	if s in ['.', '..'] { return '%2E'.repeat(s.len) }
	return urllib.query_escape(s).replace('+', '%20')
}

fn parse_prefix(value string) ![]string {
	parts := value.split('/')
	if parts.len !in 1 .. 7 || parts[0] != 'v1' {
		return error('Invalid knowledge prefix')
	}
	for i, part in parts {
		if i == 0 { continue }
		if i in [2, 3] {
			if !slug(part) { return error('Invalid classification in knowledge prefix') }
			continue
		}
		raw := urllib.path_unescape(part) or { return error('Invalid knowledge prefix escape') }
		if !valid_segment(raw, if i == 1 { 16384 } else { 128 }) || segment(raw) != part {
			return error('Invalid knowledge prefix segment')
		}
	}
	return parts
}

struct Query {
	prefix []string
	keys   []string
	text   string
}

fn parse_query(filters map[string]json2.Any) !Query {
	mut prefix := []string{}
	mut keys := []string{}
	mut text := ''
	for name, item in filters {
		if item !is string || !contracts.knowledge_filter_size(name, item.str().len) {
			return error('Invalid knowledge filter or length')
		}
		value := item.str()
		match name {
			'prefix' { prefix = parse_prefix(value)! }
			'query' {
				if !valid_segment(value, 256) { return error('Invalid knowledge search text') }
				text = value.to_lower()
			}
			else {
				if !valid_facet(name, value) { return error('Invalid knowledge filter value') }
				keys << name + '=' + value
			}
		}
	}
	return Query{prefix, keys, text}
}

// Literal substring search on the remaining authorized records. Do not
// turn field names, JSON punctuation or the generated hashes into hits.
fn contains_text(value json2.Any, text string) bool {
	match value {
		string { return value.to_lower().contains(text) }
		map[string]json2.Any {
			for _, child in value {
				if contains_text(child, text) { return true }
			}
		}
		[]json2.Any {
			for child in value {
				if contains_text(child, text) { return true }
			}
		}
		else {}
	}
	return false
}
