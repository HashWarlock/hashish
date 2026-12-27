module pluginworker

// Roam's canonical source keys and allowSources decision, adapted for
// prebuilt V workers. See docs/vroom/PI-LICENSE. Nothing here resolves a
// URL or installs a package. The trusted operator supplies the provenance.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { digest }
import json2
import os

pub struct OriginPolicy {
pub:
	source      string @[required]
	allow       ?[]string
	own_folders bool = true
}

struct Origin {
	kind   string
	host   string
	port   int
	parts  []string
	folder string
}

// An origin-bound approval is distinct from a direct worker grant, even
// when both installations contain the very same bytes.
fn scoped_binding(source string, principal string, product string, room string, spec Spec) !string {
	key := binding(principal, product, room, spec)!
	return digest(json2.Any({
		'protocol': json2.Any('hashish.vroom.host.1')
		'origin':   source
		'worker':   key
	}))
}

pub fn host_binding(policy OriginPolicy, principal string, product string, room string, spec Spec) !string {
	if !policy.admits() { return error(unavailable) }
	return scoped_binding(policy.source, principal, product, room, spec)!
}

// Compile every rule, even after a match. An invalid trailing entry must
// not turn a rejected policy into a partial allowlist.
pub fn (policy OriginPolicy) admits() bool {
	input := parse_origin(policy.source, false) or { return false }
	if rules := policy.allow {
		if rules.len > 64 { return false }
		mut matched := false
		for text in rules {
			rule := parse_origin(text, true) or { return false }
			if rule.matches(input) { matched = true }
		}
		return contracts.plugin_origin(true, input.kind == 'dir', policy.own_folders, true, matched)
	}
	return contracts.plugin_origin(true, input.kind == 'dir', policy.own_folders, false, false)
}

// Use full local folder names, as placed on this machine. No path from a
// source key is ever passed to the executable loader.
fn placed_folder(path string) !string {
	if !os.is_abs_path(path) || os.norm_path(path) != path { return error(unavailable) }
	$if windows {
		// Do not probe network shares, device paths or drive-relative names.
		if path.len < 3 || !path[0].is_letter() || path[1..3] != ':\\' || path[2..].contains(':') {
			return error(unavailable)
		}
	}
	if !os.is_dir(path) || os.real_path(path) != path { return error(unavailable) }
	mut current := path
	for {
		if os.is_link(current) { return error(unavailable) }
		parent := os.dir(current)
		if current == parent || parent.len >= current.len { break }
		current = parent
	}
	return path
}

fn origin_part(part string, npm bool, pattern bool) bool {
	if part == '' || part in ['.', '..'] || (npm && part[0] in [`-`, `.`, `_`]) { return false }
	for ch in part {
		if (ch >= `a` && ch <= `z`) || ch.is_digit() || ch in [`-`, `.`, `_`, `~`] { continue }
		if (!npm && ch >= `A` && ch <= `Z`) || (pattern && ch == `*`) { continue }
		return false
	}
	return true
}

fn parse_origin(text string, pattern bool) !Origin {
	if text.len !in 5 .. 1025 || !utf8.validate_str(text) || text.bytes().any(it < 32 || it == 127) {
		return error(unavailable)
	}
	value := text[4..]
	match text[..4] {
		'dir:' {
			return Origin{ kind: 'dir', folder: placed_folder(value)! }
		}
		'npm:' {
			mut parts := value.split('/')
			if value.starts_with('@') {
				if parts.len != 2 { return error(unavailable) }
				parts[0] = parts[0][1..]
			} else if parts.len != 1 {
				return error(unavailable)
			}
			if !parts.all(origin_part(it, true, pattern)) { return error(unavailable) }
			return Origin{ kind: 'npm', parts: parts }
		}
		'git:' {
			segments := value.split('/')
			if segments.len < 2 || !segments[1..].all(origin_part(it, false, pattern)) {
				return error(unavailable)
			}
			address := segments[0].split(':')
			host := address[0].to_lower()
			if address.len > 2 || (!pattern && host != address[0]) || host == '' || host.len > 253
				|| host.split('.').any(it == '' || it.starts_with('-') || it.ends_with('-')) {
				return error(unavailable)
			}
			for ch in host {
				if !ch.is_digit() && !(ch >= `a` && ch <= `z`) && ch !in [`-`, `.`] {
					return error(unavailable)
				}
			}
			mut port := 0
			if address.len == 2 {
				part := address[1]
				if part.len !in 1 .. 6 || !part.bytes().all(it.is_digit()) {
					return error(unavailable)
				}
				port = part.int()
				if port !in 1 .. 65536 || (!pattern && part != port.str()) {
					return error(unavailable)
				}
			}
			return Origin{ kind: 'git', host: host, port: port, parts: segments[1..].clone() }
		}
		else { return error(unavailable) }
	}
}

fn (rule Origin) matches(input Origin) bool {
	if rule.kind != input.kind { return false }
	if rule.kind == 'dir' {
		if rule.folder == input.folder { return true }
		prefix := if rule.folder.ends_with(os.path_separator) {
			rule.folder
		} else {
			rule.folder + os.path_separator
		}
		return input.folder.starts_with(prefix)
	}
	if rule.kind == 'git' && !contracts.plugin_git_target(rule.host == input.host, rule.port,
		input.port, rule.parts.len, input.parts.len) {
		return false
	}
	if rule.parts.len != input.parts.len { return false }
	for i, part in rule.parts {
		if !part_matches(part, input.parts[i]) { return false }
	}
	return true
}

// '*' never spans a separator or changes an npm package's scope. Match
// the literal boundaries first, then find interior pieces in order.
fn part_matches(pattern string, value string) bool {
	pieces := pattern.split('*')
	if pieces.len == 1 { return pattern == value }
	first, last := pieces[0], pieces.last()
	if first.len + last.len > value.len || !value.starts_with(first) || !value.ends_with(last) {
		return false
	}
	mut inner := value[first.len..value.len - last.len]
	for piece in pieces[1..pieces.len - 1] {
		if piece == '' { continue }
		at := inner.index(piece) or { return false }
		inner = inner[at + piece.len..]
	}
	return true
}
