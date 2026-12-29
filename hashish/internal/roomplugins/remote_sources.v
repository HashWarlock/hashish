module roomplugins

// Remote metadata is untrusted. Only a verified, host-approved declaration
// can cross into the installed-source planner. No package code is loaded.
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field, unique_json_keys }
import hashish.internal.pluginorigin
import hashish.internal.roomfs
import json2
import semver
import time

const remote_invalid = 'Invalid remote plugin source'
const remote_denied = 'Remote plugin source is not approved'
const remote_unavailable = 'Remote plugin source unavailable'
const remote_missing = 'No matching remote plugin version'
const remote_incompatible = 'No compatible remote plugin version'
const remote_ambiguous = 'Specify heads/ or tags/ for this plugin source'

pub struct RemoteScope {
pub:
	principal    string
	product      string
	room         string
	request      string
	roam_version string
}

pub struct RemoteGrant {
pub:
	member     bool
	active     bool
	approved   bool
	generation i64
	expires_ms i64
	allow      []string
}

pub struct RemoteQuery {
pub:
	origin   string
	npm_name string
	want     string
	url      string
	refs     []string
}

pub struct RemoteCandidate {
pub:
	origin   string
	request  string
	version  string
	artifact json2.Any
}

// declaration is one exact source entry accepted by the installed planner.
pub fn (candidate RemoteCandidate) declaration() json2.Any {
	return {
		'request':  json2.Any(candidate.request)
		'artifact': candidate.artifact
	}
}

struct RemoteSpec {
	query    RemoteQuery
	request  string
	pin      string
	range    string
	ref_kind int
	ref_name string
}

fn remote_spec(request string) !RemoteSpec {
	if request.len !in 5 .. 1025 || request.bytes().any(it < 32 || it == 127) {
		return error(remote_invalid)
	}
	text := request.trim_space()
	if text.starts_with('npm:') {
		pkg := text[4..]
		if pkg.len == 0 { return error(remote_invalid) }
		marker := pkg[1..].index('@') or { -1 }
		name := if marker == -1 { pkg } else { pkg[..marker + 1] }
		want := if marker == -1 { 'latest' } else { pkg[marker + 2..].trim_space() }
		origin := 'npm:' + name
		if name.len > 214 || !pluginorigin.admits(origin, none, false) || !source_npm_want(want) {
			return error(remote_invalid)
		}
		pinned := if version := semver.from(want) { version.str() == want } else { false }
		range := if !pinned && semver.is_valid_range(want) { want } else { '' }
		selector := if want in ['*', 'x', 'X'] { '>=0.0.0' } else { want }
		return RemoteSpec{
			query:   RemoteQuery{ origin: origin, npm_name: name, want: selector }
			request: if want == 'latest' { origin } else { origin + '@' + want }
			pin:     if pinned { want } else { '' }
			range:   range
		}
	}
	if !text.starts_with('git:') && !text.starts_with('https://') { return error(remote_invalid) }
	address := text.trim_string_left('git:').trim_string_left('https://')
	if !address.contains('/') || address.count('@') > 1 || address.contains_any('?#\\') {
		return error(remote_invalid)
	}
	host := address.all_before('/').to_lower_ascii()
	path := address.all_after('/').all_before('@').trim_right('/').trim_string_right('.git')
	origin := 'git:' + host + '/' + path
	if !pluginorigin.admits(origin, none, false) { return error(remote_invalid) }
	url := 'https://' + origin[4..]
	ref := if address.contains('@') { address.all_after('@') } else { 'HEAD' }
	if !source_ref(ref) || ref.starts_with('-') { return error(remote_invalid) }
	mut kind := 0
	mut name := ref
	mut pin := ''
	mut refs := []string{}
	if ref == 'HEAD' {
		kind = 1
		refs << 'HEAD'
	} else if ref.len == 40 && ref.bytes().all(it.is_hex_digit()) {
		pin = ref.to_lower_ascii()
	} else {
		if ref.starts_with('heads/') {
			kind = 2
			name = ref[6..]
		} else if ref.starts_with('tags/') {
			kind = 3
			name = ref[5..]
		}
		if !source_ref(name) { return error(remote_invalid) }
		if kind != 3 { refs << 'refs/heads/' + name }
		if kind != 2 { refs << ['refs/tags/' + name, 'refs/tags/' + name + '^{}'] }
	}
	suffix := if kind == 1 {
		''
	} else if pin != '' {
		'@' + pin
	} else {
		'@' + ref
	}
	return RemoteSpec{
		query:    RemoteQuery{ origin: origin, url: url, refs: refs }
		request:  'git:' + url + suffix
		pin:      pin
		ref_kind: kind
		ref_name: name
	}
}

// Restrict metadata queries to literal npm wants, even for in-process readers.
fn source_npm_want(want string) bool {
	if want.len !in 1 .. 257 || want.starts_with('-') { return false }
	if want.bytes().all(it.is_alnum() || it in [`.`, `-`, `+`, `*`, `<`, `>`, `=`, `^`, `~`, ` `,
		`|`])
		&& semver.is_valid_range(want) {
		return true
	}
	return want[0].is_alnum() && want.bytes().all((it.is_alnum() && !it.is_capital())
		|| it in [`.`, `-`, `_`])
}

fn peer_admits(entry map[string]json2.Any, version semver.Version) bool {
	if 'peerDependencies' !in entry { return true }
	peers := field(entry, 'peerDependencies')
	if peers !is map[string]json2.Any { return false }
	key := '@earendil-works/pi-roam'
	if key !in peers.as_map() { return true }
	value := field(peers.as_map(), key)
	if value !is string || value.str().len > 1024 || !semver.is_valid_range(value.str()) {
		return false
	}
	if version.prerelease == '' { return version.satisfies(value.str()) }
	// V excludes prereleases unless the set names one on the same core.
	// Include the least prerelease on the caller's core in each conjunction.
	core := '${version.major}.${version.minor}.${version.patch}'
	for part in value.str().split('||') {
		if version.satisfies(part.trim_space() + ' >=' + core + '-0') { return true }
	}
	return false
}

fn (s RemoteSpec) npm_version(text string, host semver.Version) !string {
	if s.pin != '' { return s.pin }
	if !discovery_json(text, 16777216, 12) { return error(remote_unavailable) }
	value := parse_json(text) or { return error(remote_unavailable) }
	if !unique_json_keys(text, value) { return error(remote_unavailable) }
	rows := if value is []json2.Any { value.as_array() } else { [value] }
	if rows.len > 16384 { return error(remote_unavailable) }
	mut found := false
	mut matched := false
	mut best := semver.Version{}
	for row in rows {
		if row !is map[string]json2.Any { return error(remote_missing) }
		entry := row.as_map()
		ver := str_field(entry, 'version')
		if str_field(entry, 'name') != s.query.npm_name || ver.len > 256 {
			return error(remote_missing)
		}
		actual := semver.from(ver) or { return error(remote_missing) }
		if actual.str() != ver { return error(remote_missing) }
		accept := s.range == '' || actual.satisfies(s.range)
		matched = matched || accept
		if contracts.source_take(accept, peer_admits(entry, host), found, actual > best) {
			best = actual
			found = true
		}
	}
	if found { return best.str() }
	if matched { return error(remote_incompatible) }
	return error(remote_missing)
}

fn (s RemoteSpec) git_revision(text string) !(string, json2.Any) {
	if s.pin != '' {
		return s.pin, json2.Any({
			'kind': json2.Any('commit')
		})
	}
	mut refs := map[string]string{}
	for line in text.split_into_lines() {
		if line.len > 4096 { return error(remote_unavailable) }
		pair := line.split('\t')
		if pair.len != 2 || pair[1] !in s.query.refs { continue }
		hash := pair[0].trim_space().to_lower_ascii()
		if hash.len !in [40, 64] || !hash.bytes().all(it.is_hex_digit())
			|| (pair[1] in refs && refs[pair[1]] != hash) {
			return error(remote_unavailable)
		}
		refs[pair[1]] = hash
	}
	branch := 'refs/heads/' + s.ref_name
	tag := 'refs/tags/' + s.ref_name
	peeled := tag + '^{}'
	choice := contracts.source_ref_choice(s.ref_kind, 'HEAD' in refs, branch in refs, tag in refs, peeled in refs)
	if choice == 0 { return error(remote_missing) }
	if choice == 5 { return error(remote_ambiguous) }
	if choice == 1 {
		return refs['HEAD'], json2.Any({
			'kind': json2.Any('head')
		})
	}
	key := if choice == 2 {
		branch
	} else if choice == 4 {
		peeled
	} else {
		tag
	}
	return refs[key], json2.Any({
		'kind': json2.Any(if choice == 2 { 'branch' } else { 'tag' })
		'name': json2.Any(s.ref_name)
	})
}

fn (s RemoteSpec) resolve(text string, version semver.Version) !RemoteCandidate {
	mut artifact := map[string]json2.Any{}
	mut chosen := ''
	if s.query.npm_name != '' {
		chosen = s.npm_version(text, version)!
		artifact = {
			'kind':    json2.Any('npm')
			'name':    json2.Any(s.query.npm_name)
			'version': json2.Any(chosen)
		}
	} else {
		commit, ref := s.git_revision(text)!
		chosen = commit
		artifact = {
			'kind':   json2.Any('git')
			'url':    json2.Any(s.query.url)
			'ref':    ref
			'commit': chosen
		}
	}
	pin := source_pin(s.request, artifact) or { return error(remote_invalid) }
	return RemoteCandidate{pin.source, pin.request, chosen, json2.Any(artifact)}
}

fn (g RemoteGrant) live(first RemoteGrant, issued i64) bool {
	return contracts.facet_grant(g.member, g.active, g.approved, issued, time.now().unix_milli(),
		first.generation, g.generation, first.expires_ms, g.expires_ms)
}

pub fn resolve_remote(scope RemoteScope, authorize fn (RemoteScope) RemoteGrant,
	read fn (RemoteQuery) !string) !RemoteCandidate {
	if !model.valid_principal(scope.principal) || !roomfs.valid_product(scope.product)
		|| !roomfs.valid_room(scope.room) || scope.roam_version.len > 256 {
		return error(remote_denied)
	}
	host := semver.from(scope.roam_version) or { return error(remote_invalid) }
	if host.str() != scope.roam_version { return error(remote_invalid) }
	spec := remote_spec(scope.request)!
	checked := RemoteScope{ ...scope, request: spec.request }
	issued := time.now().unix_milli()
	first := authorize(checked)
	mode := contracts.source_lookup(first.live(first, issued), pluginorigin.admits(spec.query.origin, first.allow, false), spec.pin != '')
	if mode == 0 { return error(remote_denied) }
	timer := time.new_stopwatch()
	mut failure := ''
	mut answer := ''
	if mode == 2 {
		answer = read(RemoteQuery{ ...spec.query, refs: spec.query.refs.clone() }) or {
			failure = remote_unavailable
			''
		}
	}
	if !contracts.source_readable(timer.elapsed().milliseconds(), 0, 0, answer.len) {
		failure = remote_unavailable
		answer = ''
	}
	candidate := spec.resolve(answer, host) or {
		if failure == '' { failure = err.msg() }
		RemoteCandidate{}
	}
	last := authorize(checked)
	if !contracts.source_export(mode, last.live(first, issued), pluginorigin.admits(spec.query.origin, last.allow, false),
		failure != '' || candidate.origin == spec.query.origin) {
		return error(remote_denied)
	}
	if failure != '' { return error(failure) }
	return candidate
}
