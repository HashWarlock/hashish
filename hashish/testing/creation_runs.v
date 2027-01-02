module testing

import context
import encoding.hex
import hashish.internal.contracts
import hashish.internal.model { encode, field, registry_entries, str_field }
import json2
import net.urllib

// A fixture for URL-running kinds. The preparation result is either
// {"url": ...} or an explicit null naming the kind's own address.
pub struct URLPreparation {
pub:
	own_url string
	prepare fn (MakePreparation, context.Context) !string @[required]
}

struct RunURL {
	origin string
	names  []string
}

fn normal_run_name(value string) !string {
	mut out := []u8{}
	mut i := 0
	for i < value.len {
		if value[i] != `%` {
			out << value[i]
			i++
			continue
		}
		if i + 3 > value.len { return error('invalid/url') }
		code := value[i + 1..i + 3]
		decoded := hex.decode(code) or { return error('invalid/url') }
		if decoded.len != 1 { return error('invalid/url') }
		c := decoded[0]
		if c.is_alnum() || c in [`-`, `.`, `_`, `~`] {
			out << c
		} else {
			out << u8(37)
			out << code.to_upper().bytes()
		}
		i += 3
	}
	name := out.bytestr()
	if name in ['.', '..'] { return error('invalid/url') }
	return name
}

// This device fixture accepts ASCII HTTP(S) origins and escaped paths.
// Fail closed on ambiguous paths, user info and credential-bearing URLs.
fn run_url(raw string) !RunURL {
	if raw.len !in 1 .. 4097 || raw.bytes().any(it <= 32 || it >= 127 || it in [`\\`, `?`, `#`])
		|| !raw.contains('://') || raw.all_after('://').all_before('/').contains('@') {
		return error('invalid/url')
	}
	u := urllib.parse(raw) or { return error('invalid/url') }
	name := u.hostname().to_lower()
	port := u.port()
	if u.scheme !in ['http', 'https'] || name.len !in 1 .. 254 || !name.bytes().all(it.is_alnum() || it in [
		`.`,
		`-`,
	])
		|| name.split('.').any(it.len !in 1 .. 64 || it.starts_with('-') || it.ends_with('-'))
		|| (port != '' && (port.len > 5 || !port.bytes().all(it.is_digit()) || port.int() !in 1 .. 65536))
		|| u.host.ends_with(':') {
		return error('invalid/url')
	}
	// Avoid disagreeing with browser normalization of legacy IPv4
	// spellings. A numeric host must already be dotted decimal.
	last := name.all_after_last('.')
	if last.bytes().all(it.is_digit()) || (last.starts_with('0x') && last[2..].bytes().all(it.is_hex_digit())) {
		parts := name.split('.')
		if parts.len != 4 || parts.any(it.len > 3 || !it.bytes().all(it.is_digit()) || it.int() > 255 || it.int().str() != it) {
			return error('invalid/url')
		}
	}
	standard := if u.scheme == 'https' { 443 } else { 80 }
	suffix := if port == '' || port.int() == standard { '' } else { ':' + port.int().str() }
	tail := raw.all_after('://')
	path := if tail.contains('/') { tail.all_after('/') } else { '' }
	mut names := []string{}
	for item in path.split('/') { names << normal_run_name(item)! }
	return RunURL{u.scheme + '://' + name + suffix, names}
}

fn (url RunURL) matches(prefix RunURL) bool {
	n := prefix.names.len - int(prefix.names.len > 0 && prefix.names.last() == '')
	mut common := 0
	for common < n && common < url.names.len && url.names[common] == prefix.names[common] {
		common++
	}
	return contracts.creation_url_match(url.origin == prefix.origin, url.names.len, n, common)
}

fn prepared_url(value string, own string) !string {
	v := thing_json(value)!
	if v == json2.Any(json2.null) {
		run_url(own)!
		return own
	}
	if v !is map[string]json2.Any || v.as_map().len != 1 { return error('invalid/args') }
	url := str_field(v.as_map(), 'url')
	run_url(url)!
	return url
}

fn prepare_run(kind MakeKind, p MakePreparation, given string, trusted bool, ctx context.Context) !(string, string) {
	declared := kind.runs != none
	mut supplied := ''
	if r := kind.runs {
		if given != '' && trusted {
			supplied = prepared_url(given, r.own_url) or { return error('invalid/args') }
		}
	}
	step := contracts.creation_prepared(declared, given != '', trusted, supplied != '')
	if step == 1 { return '', '' }
	if step == 3 { return encode(thing_json(given)!), supplied }
	if step != 2 || thing_cancelled(ctx) { return error('invalid/args') }
	r := kind.runs or { return error('invalid/args') }
	raw := r.prepare(p, ctx)!
	url := prepared_url(raw, r.own_url) or { return error('invalid/args') }
	return encode(thing_json(raw)!), url
}

const run_rules_key = 'makeURLs'

fn url_matchers(raw json2.Any) ![]RunURL {
	if raw !is []json2.Any || raw.as_array().len > 256 { return error('invalid/policy') }
	mut result := []RunURL{}
	for item in raw.as_array() {
		if item !is map[string]json2.Any || item.as_map().len != 1 {
			return error('invalid/policy')
		}
		result << run_url(str_field(item.as_map(), 'url'))!
	}
	return result
}

fn validate_run_rules(kinds map[string]json2.Any) ! {
	if kinds.len > 512 { return error('invalid/policy') }
	for name, raw in kinds {
		if !make_kind_name(name) || workspace_maker(name) || raw !is map[string]json2.Any {
			return error('invalid/policy')
		}
		for op, values in raw.as_map() {
			if op !in ['allow', 'deny'] { return error('invalid/policy') }
			url_matchers(values)!
		}
	}
}

// The caller supplies the contents of an admin policy snapshot. The
// complete snapshot is validated before replacing the prior one.
pub fn (t TestThings) install_make_urls(raw string, ctx context.Context) ! {
	input := thing_args(raw)!
	kinds := field(input, 'kinds')
	if input.len != 1 || kinds !is map[string]json2.Any { return error('invalid/policy') }
	validate_run_rules(kinds.as_map())!
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.settings.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	if registry_entries(v.docs, run_rules_key) == kinds.as_map() { return }
	v.advance_policy()!
	if kinds.as_map().len == 0 {
		v.docs.delete(run_rules_key)
	} else {
		v.docs[run_rules_key] = kinds
	}
	v.validate()!
	d.publish(v, ctx)!
}

fn (v &PeopleView) allow_run(kind string, raw string, server bool) ! {
	limit := v.make_limit(kind)
	mut denied := false
	mut matched := false
	mut restricted := false
	rules := registry_entries(v.docs, run_rules_key)
	if policy := rules[kind] {
		row := policy.as_map()
		if raw == '' { return error('forbidden/policyNotAllowed') }
		url := run_url(raw)!
		if deny := row['deny'] { denied = url_matchers(deny)!.any(url.matches(it)) }
		if allow := row['allow'] {
			restricted = true
			matched = url_matchers(allow)!.any(url.matches(it))
		}
	}
	if !contracts.creation_run_allowed(limit.code, server, true, denied, restricted, matched) {
		if limit.code > 0 && !(server && limit.code == 4) {
			return error('forbidden/' + ['', 'policyInvalid', 'policyNoMake', 'policyNotListed',
				'policyLocked'][limit.code])
		}
		return error('forbidden/policyNotAllowed')
	}
}

// Trusted test inspection. The fact survives restart and is removed
// with the item. No preparation input or secret material is returned.
pub fn (t TestThings) judged_row(id string, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || !item_id(id) { return error(unavailable) }
	v := d.question_snapshot()!
	if 'thing/' + id !in v.docs { return 'null' }
	row := v.row('thing/' + id)!
	url := str_field(row, 'runs')
	if url == '' { return 'null' }
	return encode(json2.Any({
		'thing':     json2.Any(id)
		'runsState': 1
		'runs':      json2.Any({
			'kind': json2.Any('url')
			'url':  url
		})
		'keptBy':    ''
		'keptFile':  ''
	}))
}
