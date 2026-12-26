module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, sha, sorted_keys, str_field, strings_any, valid_digest }
import hashish.internal.roomfs
import json2

// A manifest maps logical paths to the last edit revision, byte length and
// digest. File bodies are separate versioned Chord documents. Paths never
// become host filesystem paths here.
const manifest_key = 'files'

fn file_key(path string) string {
	return 'file-' + path
}

fn validate_file_path(path string) ! {
	if !roomfs.valid_path(path) || !text_ok(path, 64, false) {
		return error('Invalid Vroom file path')
	}
}

fn validate_file_content(path string, content string) ! {
	validate_text(content, 4096, true, path.ends_with('.json'))!
}

fn file_metadata(revision int, content string) json2.Any {
	return {
		'revision': json2.Any(revision)
		'bytes':    content.len
		'digest':   sha(content)
	}
}

fn file_manifest(snapshot chord.Snapshot) !map[string]json2.Any {
	// Rooms created before this feature and rooms without a file edit have
	// the same empty filesystem. The stage directories are always present.
	value := snapshot.docs[manifest_key] or { return map[string]json2.Any{} }
	if value !is map[string]json2.Any || value.as_map().len > 64 {
		return error('Invalid Vroom file manifest')
	}
	manifest := value.as_map()
	for path, item in manifest {
		validate_file_path(path)!
		if item !is map[string]json2.Any { return error('Invalid Vroom file record') }
		meta := item.as_map()
		if meta.len != 3 || !valid_digest(str_field(meta, 'digest'))
			|| !contracts.durable_file_version(number(field(meta, 'revision'))!, snapshot.revision,
				number(field(meta, 'bytes'))!) {
			return error('Invalid Vroom file record')
		}
	}
	return manifest.clone()
}

fn file_content(snapshot chord.Snapshot, path string, meta map[string]json2.Any) !string {
	content := str_field(snapshot.docs, file_key(path))
	if content.len != number(field(meta, 'bytes'))! || sha(content) != str_field(meta, 'digest') {
		return error('Missing or inconsistent Vroom file')
	}
	validate_file_content(path, content)!
	return content
}

fn edit_files(snapshot chord.Snapshot, args map[string]json2.Any, mut entry map[string]json2.Any,
	mut put map[string]json2.Any) ! {
	mut manifest := file_manifest(snapshot)!
	action := str_field(args, 'action')
	path := str_field(args, 'path')
	destination := str_field(args, 'destination')
	if !contracts.durable_file_edit(action, manifest.len, path in manifest, destination in manifest) {
		return error('Vroom file missing, destination occupied or file limit reached')
	}
	next := snapshot.revision + 1
	if action == 'put_file' {
		content := str_field(args, 'content')
		updated := file_metadata(next, content)
		if path.ends_with('.md') && path in manifest {
			meta := manifest[path]!.as_map()
			source := file_content(snapshot, path, meta)!
			change := roomfs.whole_change(source, content)!
			entry['anchorChange'] = anchor_change(meta, str_field(updated.as_map(), 'digest'), change)
		}
		manifest[path] = updated
		put[file_key(path)] = content
	} else {
		// commit_entry retires the source document in this same transaction.
		content := file_content(snapshot, path, manifest[path]!.as_map())!
		manifest.delete(path)
		if action == 'move_file' {
			validate_file_content(destination, content)!
			manifest[destination] = file_metadata(next, content)
			put[file_key(destination)] = content
		}
	}
	put[manifest_key] = manifest
}

// A checkout and a fork both require *every* live file at one revision.
// Iterate the trusted manifest so a missing body fails the entire read.
fn verified_contents(snapshot chord.Snapshot, manifest map[string]json2.Any) !map[string]string {
	mut contents := map[string]string{}
	for path, record in manifest {
		contents[path] = file_content(snapshot, path, record.as_map())!
	}
	return contents
}

fn fork_files(root string, product string, source chord.Snapshot, mut put map[string]json2.Any) ! {
	manifest := file_manifest(source)!
	if manifest.len == 0 { return }
	names := manifest.keys().map(file_key(it))
	bodies := chord.select_at(root, product, source.id, source.revision, names)!
	mut child := map[string]json2.Any{}
	for path, content in verified_contents(bodies, manifest)! {
		child[path] = file_metadata(1, content)
		put[file_key(path)] = content
	}
	put[manifest_key] = child
}

fn file_snapshot(root string, product string, id string, revision int, names []string) !(chord.Snapshot, map[string]json2.Any) {
	validate_scope(product)!
	validate_id(id)!
	snapshot := if revision == 0 {
		chord.select_docs(root, product, id, names)!
	} else {
		chord.select_at(root, product, id, revision, names)!
	}
	summary := checked_summary(snapshot, product)!
	archived := field(summary, 'archived')
	if archived !is bool { return error('Invalid Vroom archive state') }
	return snapshot, {
		'product':  json2.Any(product)
		'id':       id
		'revision': snapshot.revision
		'archived': archived
	}
}

// files lists metadata without reading file bodies or transcript entries.
// Stages follow lifecycle order. Within each stage paths sort bytewise.
pub fn files(root string, product string, id string, revision int) !json2.Any {
	snapshot, mut result := file_snapshot(root, product, id, revision, ['summary', manifest_key])!
	manifest := file_manifest(snapshot)!
	paths := sorted_keys(manifest.keys())
	mut entries := []json2.Any{cap: paths.len}
	for stage in roomfs.stages {
		for path in paths {
			if !path.starts_with(stage + '/') { continue }
			mut item := manifest[path]!.as_map().clone()
			item['path'] = path
			entries << json2.Any(item)
		}
	}
	result['directories'] = strings_any(roomfs.stages)
	result['files'] = entries
	return result
}

// Read the complete checkout in one SQLite snapshot pinned to the revision
// returned by files(). Paths select documents, never their expected digests.
// The materializer also checks the bytes against the caller's original list.
pub fn checkout_files(root string, product string, id string, revision int, paths []string) !map[string]string {
	if revision <= 0 || paths.len > 64 { return error('Invalid Vroom checkout request') }
	mut names := ['summary', manifest_key]
	for path in paths {
		validate_file_path(path)!
		names << file_key(path)
	}
	snapshot, _ := file_snapshot(root, product, id, revision, names)!
	manifest := file_manifest(snapshot)!
	if manifest.len != paths.len { return error('Incomplete Vroom checkout') }
	return verified_contents(snapshot, manifest)!
}

// file returns a verified body from exactly one room snapshot. Revision
// zero selects the current head. The response revision is the room's.
pub fn file(root string, product string, id string, path string, revision int) !json2.Any {
	validate_file_path(path)!
	snapshot, mut result := file_snapshot(root, product, id, revision, ['summary', manifest_key,
		file_key(path)])!
	manifest := file_manifest(snapshot)!
	item := manifest[path] or { return error('Unknown Vroom file') }
	meta := item.as_map()
	result['path'] = path
	result['bytes'] = field(meta, 'bytes')
	result['digest'] = field(meta, 'digest')
	result['content'] = file_content(snapshot, path, meta)!
	return result
}

// A reference names a room snapshot, not the last change to this path.
// Validate the closed shape before fingerprinting the request or using the
// paths as document keys. No body or caller-supplied trust marker is valid.
fn validate_attachments(refs json2.Any, expected int) ! {
	if refs !is []json2.Any { return error('Expected a Vroom file reference list') }
	items := refs.as_array()
	if items.len == 0 { return error('Expected one to four Vroom file references') }
	mut paths := []string{cap: 4}
	for index, item in items {
		if item !is map[string]json2.Any { return error('Expected a Vroom file reference') }
		ref := item.as_map()
		if ref.len != 3 { return error('Expected a Vroom file path, revision and digest') }
		path := str_field(ref, 'path')
		validate_file_path(path)!
		// json2 decodes JSON numbers as f64. Require an exact bounded
		// integer, just as for the containing room revision.
		version := number(field(ref, 'revision'))!
		if !contracts.attachment_slot(index, version, expected, path in paths,
			valid_digest(str_field(ref, 'digest'))) {
			return error('Invalid Vroom file reference')
		}
		paths << path
	}
}

// Request these documents together with the summary in a single Chord
// read. On a retry, the transaction checks the receipt before projecting.
fn attachment_documents(refs json2.Any) []string {
	mut names := [manifest_key]
	for item in refs.as_array() {
		names << file_key(str_field(item.as_map(), 'path'))
	}
	return names
}

fn project_attachments(snapshot chord.Snapshot, refs json2.Any) ![]json2.Any {
	manifest := file_manifest(snapshot)!
	mut result := []json2.Any{}
	for item in refs.as_array() {
		ref := item.as_map()
		path := str_field(ref, 'path')
		record := manifest[path] or { return error('Unknown Vroom attachment') }
		meta := record.as_map()
		if str_field(ref, 'digest') != str_field(meta, 'digest') {
			return error('Vroom attachment digest mismatch')
		}
		content := file_content(snapshot, path, meta)!
		text := roomfs.attachment_text(content)!
		result << json2.Any({
			'path':      json2.Any(path)
			'revision':  snapshot.revision
			'digest':    field(meta, 'digest')
			'bytes':     content.len
			'content':   text.content
			'lines':     text.lines
			'truncated': text.truncated
			'trust':     'untrusted'
		})
	}
	return result
}

// The caller authorizes access before each use. Never fall back to the
// head or substitute a renamed file. Only the original references persist.
pub fn resolve_attachments(root string, product string, id string, revision int, refs json2.Any) ![]json2.Any {
	validate_attachments(refs, revision)!
	mut names := ['summary']
	names << attachment_documents(refs)
	snapshot, _ := file_snapshot(root, product, id, revision, names)!
	return project_attachments(snapshot, refs)!
}

// Use the same source for stored-reference validation and model dispatch.
// A caller may supply references, never a queue or recovery revision.
pub fn generation_source_revision(input int, task map[string]json2.Any) !int {
	queued := 'queuedRevision' in task
	resumed := 'overflowInputRevision' in task
	if resumed != ('resumeRequestId' in task) { return error('Incomplete recovery provenance') }
	if resumed { validate_id(str_field(task, 'resumeRequestId'))! }
	admission := if queued { number(field(task, 'queuedRevision'))! } else { 0 }
	original := if resumed { number(field(task, 'overflowInputRevision'))! } else { 0 }
	source := contracts.attachment_origin(input, queued, admission, resumed, original)
	if source == 0 { return error('Invalid Vroom attachment revision') }
	return source
}
