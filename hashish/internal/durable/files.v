module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, sha, sorted_keys, str_field, strings_any, valid_digest }
import hashish.internal.roomfs
import hashish.internal.security { outcome_matches }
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
	if !text_ok(content, 4096, true) {
		return error('Expected nonblank UTF-8 file content up to 4096 bytes without credentials')
	}
	// Check decoded JSON too. Escapes can conceal credential names and
	// values from a scan of the original bytes. Preserve the original text.
	// A JSON document saved with a text extension gets the same scan.
	value := parse_json(content) or {
		if path.ends_with('.json') { return error('Invalid Vroom JSON file') }
		return
	}
	if !outcome_matches('noCredentials', json2.Any(json2.null), value) {
		return error('Vroom files cannot contain credentials')
	}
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

fn edit_files(snapshot chord.Snapshot, args map[string]json2.Any, mut put map[string]json2.Any) ! {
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
		manifest[path] = file_metadata(next, content)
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

fn fork_files(root string, product string, source chord.Snapshot, mut put map[string]json2.Any) ! {
	manifest := file_manifest(source)!
	if manifest.len == 0 { return }
	names := manifest.keys().map(file_key(it))
	bodies := chord.select_at(root, product, source.id, source.revision, names)!
	mut child := map[string]json2.Any{}
	for path, record in manifest {
		content := file_content(bodies, path, record.as_map())!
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
