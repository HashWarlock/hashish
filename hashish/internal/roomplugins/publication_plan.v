module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

// Source packages name one approved plugin.json. The resolver is a
// trusted host capability. It supplies only a path below the private
// root and the approved identity of a locally materialized package.
pub struct SourceReview {
pub:
	folder   string
	digest   string
	artifact string
	required bool
}

pub type SourceReviewer = fn (request string, target string) !SourceReview

fn (s &PublicationHost) package_for(request string, target json2.Any) !PublicationItem {
	key, normalized := s.identity(request, '')!
	if !s.authorized() { return error(publication_unavailable) }
	wanted := if target is json2.Null { '' } else { model.render(target, .canonical) }
	review := s.review(normalized, wanted)!
	local := key.starts_with('dir:')
	if !source_safe_text(review.folder) || !model.valid_digest(review.digest)
		|| !s.authorized() {
		return error(publication_unavailable)
	}
	mut pinned := false
	mut artifact := json2.Any(json2.null)
	if local {
		if review.artifact != '' || s.folder_key(review.folder, '')! != key {
			return error(source_invalid)
		}
		artifact = json2.Any({
			'kind': json2.Any('dir')
			'path': json2.Any(key[4..])
		})
	} else {
		artifact = source_body(review.artifact)!
		spec := remote_spec(normalized)!
		pinned = spec.pin != '' || source_kind(source_value(artifact, 'ref')) == 'tag'
	}
	text := source_file(s.root, review.folder + '/plugin.json', plugin_file_bytes)!
	meta := read_manifest(text, false)
	if !contracts.publication_package(s.authorized(), source_artifact(key, artifact),
		model.sha(text) == review.digest, meta.problem == '' && !reserved_name(meta.name),
		target is json2.Null || same_source_artifact(artifact, target)) {
		return error(publication_unavailable)
	}
	record := PublicationItem{
		key:      key
		request:  normalized
		artifact: model.render(artifact, .canonical)
		manifest: text
		digest:   review.digest
		name:     meta.name
		pinned:   pinned
		enabled:  review.required || meta.default_on
		required: review.required
	}
	record.validate()!
	return record
}

fn (snapshot PublicationSnapshot) offered(item PublicationItem) []string {
	mut names := []string{}
	for dep in read_manifest(item.manifest, false).requires {
		other := snapshot.by_name(dep) or { PublicationItem{} }
		if contracts.publication_offer(dep == item.name, other.name != '', other.enabled, dep in names) {
			names << dep
		}
	}
	return names
}

// Names are judged over the projected batch. Dropping a candidate brings
// its old claim back. Each unsuccessful pass discards at least one change.
fn (snapshot PublicationSnapshot) conflicts(batch []PublicationItem) map[string]bool {
	mut rejected := map[string]bool{}
	mut keys := map[string]bool{}
	for item in batch { keys[item.key] = true }
	for {
		mut held := map[string]bool{}
		for old in snapshot.items {
			if contracts.publication_reserved(old.name != '', old.key in keys, old.key in rejected) {
				held[old.name] = true
			}
		}
		mut claims := map[string]int{}
		for item in batch {
			if item.key !in rejected { claims[item.name]++ }
		}
		before := rejected.len
		for item in batch {
			if !contracts.publication_candidate(item.key !in rejected, item.name in held, claims[item.name]) {
				rejected[item.key] = true
			}
		}
		if rejected.len == before { break }
	}
	return rejected
}

fn (snapshot PublicationSnapshot) accepts(item PublicationItem, staged json2.Any, adding bool) bool {
	before := snapshot.by_key(item.key) or { PublicationItem{} }
	revision := source_value(source_value(staged, 'against'), 'revision')
	if !source_uint(revision) || revision.i64() > 2147483647 { return false }
	same := source_text(staged, 'review') == item.digest && source_flag(staged, 'required') == item.required
		&& source_key(staged) == item.key && source_text(staged, 'request') == item.request
		&& (adding || (before.request == item.request && !before.pinned && (!before.required || (item.required && before.name == item.name))))
	offered := source_names(source_value(staged, 'offered')) or { return false }
	return contracts.publication_fresh(adding, before.key != '', revision.int(), before.revision, same,
		offered == snapshot.offered(item))
}

fn (snapshot PublicationSnapshot) removable(change json2.Any) bool {
	item := snapshot.by_key(source_key(change)) or { PublicationItem{} }
	revision := source_value(change, 'revision')
	if !source_uint(revision) || revision.i64() > 2147483647 { return false }
	return contracts.publication_removed(!item.required, item.key != '', revision.int(), item.revision)
}

fn (snapshot PublicationSnapshot) switches(names []string, on bool, allowed []string) ![]PublicationItem {
	mut chosen := map[string]bool{}
	for name in names {
		item := snapshot.by_name(name) or { PublicationItem{} }
		if !contracts.publication_change(item.key != '', name in allowed, on || !item.required, name in chosen) {
			return error(publication_unavailable)
		}
		chosen[name] = true
	}
	mut result := []PublicationItem{cap: snapshot.items.len}
	for row in snapshot.items {
		if row.name in chosen {
			result << PublicationItem{ ...row, enabled: on }
		} else {
			result << row
		}
	}
	return result
}
