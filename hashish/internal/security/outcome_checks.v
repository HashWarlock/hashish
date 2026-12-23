module security

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, plan_field, render, str_field, valid_principal }
import hashish.internal.schema { catalog_blank, schema_type }
import json2

// Selectors walk objects by field name and arrays by canonical index or '*'
// only. They cannot evaluate expressions, filters, or paths outside this result.
fn outcome_selector(path string) bool {
	if path == r'$' { return true }
	if path.len == 0 || path.len > 32 * 65 - 1 { return false }
	keys := path.split('.')
	if keys.len > 32 { return false }
	for key in keys {
		if key == '*' || plan_field(key) { continue }
		if key.len !in 1 .. 10 || !key.bytes().all(it.is_digit()) || key.int().str() != key {
			return false
		}
	}
	return true
}

// Restrict comparisons to the exact integer range shared across JSON runtimes.
pub fn outcome_integer(value json2.Any) bool {
	return schema_type(value, 'integer') && value.f64() >= -9007199254740991.0
		&& value.f64() <= 9007199254740991.0
}

fn validate_outcome_check(check map[string]json2.Any) ! {
	if !outcome_selector(str_field(check, 'path')) {
		return error('Invalid outcome check selector')
	}
	op := str_field(check, 'op')
	if op in ['nonempty', 'sha256', 'utf8', 'noCredentials', 'noControls'] {
		if check.len != 2 { return error('Unexpected outcome check property') }
		return
	}
	expected := check['value'] or { return error('Missing outcome check value') }
	if check.len != 3 { return error('Unexpected outcome check property') }
	match op {
		'maxBytes', 'minItems' {
			if !outcome_integer(expected) || !contracts.outcome_limit_valid(op, expected.i64()) {
				return error('Invalid outcome check limit')
			}
		}
		'equals' {
			if expected !is bool && expected !is string && !outcome_integer(expected) {
				return error('Expected a boolean, string or safe integer')
			}
		}
		'allowedFields' {
			if expected !is []json2.Any || expected.as_array().len !in 1 .. 129 {
				return error('Expected 1 to 128 allowed fields')
			}
			mut names := map[string]bool{}
			for name in expected.as_array() {
				if name !is string || !plan_field(name.str()) || name.str() in names {
					return error('Invalid or duplicate allowed field')
				}
				names[name.str()] = true
			}
		}
		else { return error('Unknown outcome check') }
	}
}

fn credential_key(key string) bool {
	name := key.to_lower_ascii().replace_each(['_', '', '-', '', ' ', ''])
	return name in ['authorization', 'proxyauthorization', 'cookie', 'setcookie', 'token', 'accesstoken',
		'refreshtoken', 'idtoken', 'bearertoken', 'devicecode', 'password', 'passwd', 'secret',
		'clientsecret', 'apikey', 'privatekey', 'secretaccesskey', 'githubtoken', 'ghtoken',
		'hashstackmongodburi', 'hashstackneo4jpassword', 'hashstackneo4juri']
}

// Keep the documentation phrases "bearer token" and "bearer access token"
// searchable. After a header delimiter even these literal values are blocked.
fn bearer_description(text string, start int, token int) bool {
	mut prior := start
	for prior > 0 && text[prior - 1].is_space() { prior-- }
	if prior > 0 && text[prior - 1] in [`:`, `=`] { return false }
	for noun in ['token', 'tokens', 'access token', 'access tokens', 'credentials'] {
		end := token + noun.len
		if end > text.len || text[token..end] != noun { continue }
		if end == text.len || text[end].is_space() || text[end] in [`,`, `;`, `)`, `:`] {
			return true
		}
		if text[end] == `.` && (end + 1 == text.len || text[end + 1].is_space()) { return true }
	}
	return false
}

// Detect pasted connection strings even without their environment keys.
// Stop at the authority boundary so an email in a path is harmless.
fn embedded_userinfo(text string, at int) bool {
	if at + 3 >= text.len || text[at..at + 3] != '://' { return false }
	for i := at + 3; i < text.len; i++ {
		c := text[i]
		if c == `@` { return true }
		if c.is_space() || c in [`/`, `?`, `#`, `"`, `'`, `<`, `>`] { break }
	}
	return false
}

// GitHub tokens have recognizable prefixes. Require a substantial payload
// to avoid blocking the literal prefix in operator documentation.
fn github_credential(text string, at int) bool {
	if at > 0 && text[at - 1].is_alnum() { return false }
	if at + 24 > text.len { return false }
	start := if text[at..at + 11] == 'github_pat_' {
		at + 11
	} else if text[at + 1] == `h` && text[at + 2] in [`p`, `o`, `u`, `s`, `r`] && text[at + 3] == `_` {
		at + 4
	} else {
		return false
	}
	if start + 20 > text.len { return false }
	for i in start .. start + 20 {
		if !text[i].is_alnum() && text[i] != `_` { return false }
	}
	return true
}

// Pages and snippets can contain serialized JSON, including incomplete objects.
// Detect credential markers without treating ordinary words as credentials.
// This heuristic is a backstop to explicit output allowlists.
fn credential_marker(text string) bool {
	lower := text.to_lower_ascii().replace(r'\"', '"')
	// A Vroom launcher fragment is a bearer secret even in quoted JSON.
	for prefix in ['://127.0.0.1:', '://localhost:'] {
		if !lower.contains(prefix) { continue }
		for part in lower.split(prefix)[1..] {
			port := part.all_before('/#')
			if port.len in 1 .. 6 && port.len < part.len && port.bytes().all(it.is_digit()) { return true }
		}
	}
	for i, ch in lower {
		if ch == `:` && embedded_userinfo(lower, i) { return true }
		if ch == `g` && github_credential(lower, i) { return true }
		if ch == `b` && (i == 0 || !lower[i - 1].is_alnum()) && i + 7 < lower.len
			&& lower[i..i + 6] == 'bearer' && lower[i + 6].is_space() {
			mut at := i + 7
			for at < lower.len && lower[at].is_space() { at++ }
			if at >= lower.len { continue }
			first := lower[at]
			if (first.is_alnum() || first in [`-`, `.`, `_`, `~`, `+`, `/`])
				&& !bearer_description(lower, i, at) {
				return true
			}
		}
		if ch !in [`:`, `=`] { continue }
		mut end := i
		for end > 0 && lower[end - 1].is_space() { end-- }
		if end == 0 { continue }
		mut start := end
		if lower[end - 1] == `"` || lower[end - 1] == `'` {
			end--
			start = end
			for start > 0 && lower[start - 1] != lower[end] && end - start < 64 { start-- }
			if start == 0 || lower[start - 1] != lower[end] { continue }
		} else {
			// Unquoted key/value pairs also occur in shell assignments,
			// HTTP headers and YAML fragments pasted into a room.
			for start > 0 && (lower[start - 1].is_alnum() || lower[start - 1] in [`_`, `-`]) {
				start--
			}
		}
		if credential_key(lower[start..end]) { return true }
	}
	return false
}

// Never serialize unbounded nesting or log the values that failed inspection.
fn outcome_scan(value json2.Any, credentials bool, depth int) bool {
	if depth > 64 { return false }
	match value {
		string { return utf8.validate_str(value) && (!credentials || !credential_marker(value)) }
		[]json2.Any {
			for child in value {
				if !outcome_scan(child, credentials, depth + 1) { return false }
			}
		}
		map[string]json2.Any {
			for key, child in value {
				if !utf8.validate_str(key) || (credentials && (credential_key(key) || credential_marker(key)))
					|| !outcome_scan(child, credentials, depth + 1) {
					return false
				}
			}
		}
		else {}
	}
	return true
}

pub fn outcome_matches(op string, expected json2.Any, value json2.Any) bool {
	if value is json2.Null { return false }
	return match op {
		'nonempty' {
			match value {
				string { !catalog_blank(value) }
				map[string]json2.Any { value.len > 0 }
				[]json2.Any { value.len > 0 }
				else { false }
			}
		}
		'sha256' { value is string && valid_principal(value.str()) }
		'noControls' { value is string && value.str().bytes().all(it >= 32 && it != 127) }
		'utf8', 'noCredentials' { outcome_scan(value, op == 'noCredentials', 0) }
		'maxBytes' {
			if !outcome_scan(value, false, 0) { return false }
			size := if value is string { value.len } else { render(value, .canonical).len }
			contracts.measured_outcome_matches(op, expected.i64(), size)
		}
		'minItems' {
			value is []json2.Any && contracts.measured_outcome_matches(op, expected.i64(), value.as_array().len)
		}
		'equals' {
			match expected {
				string { value is string && value.str() == expected }
				bool { value is bool && value.bool() == expected }
				else { outcome_integer(value) && value.f64() == expected.f64() }
			}
		}
		'allowedFields' {
			names := expected.as_array().map(it.str())
			value is map[string]json2.Any && value.as_map().len > 0
				&& value.as_map().keys().all(it in names)
		}
		else { false }
	}
}

fn outcome_walk(op string, expected json2.Any, value json2.Any, keys []string) bool {
	if keys.len == 0 { return outcome_matches(op, expected, value) }
	key := keys[0]
	if key == '*' {
		if value !is []json2.Any || value.as_array().len == 0 { return false }
		for item in value.as_array() {
			if !outcome_walk(op, expected, item, keys[1..]) { return false }
		}
		return true
	}
	if key[0].is_digit() {
		if value !is []json2.Any { return false }
		item := value.as_array()[key.int()] or { return false }
		return outcome_walk(op, expected, item, keys[1..])
	}
	if value !is map[string]json2.Any { return false }
	item := value.as_map()[key] or { return false }
	return outcome_walk(op, expected, item, keys[1..])
}

fn outcome_passes(check map[string]json2.Any, value json2.Any) bool {
	validate_outcome_check(check) or { return false }
	path := str_field(check, 'path')
	keys := if path == r'$' { []string{} } else { path.split('.') }
	return outcome_walk(str_field(check, 'op'), field(check, 'value'), value, keys)
}
