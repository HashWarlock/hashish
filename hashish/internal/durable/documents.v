module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import json2

// Change coordinates are derived by the host inside the file's revision
// check. The entry carries no source, replacement, comment or file body.
fn anchor_change(meta map[string]json2.Any, to_hash string, change roomfs.DocumentChange) json2.Any {
	mut steps := []json2.Any{cap: change.steps.len}
	for step in change.steps {
		steps << json2.Any([json2.Any(step.start), json2.Any(step.end), json2.Any(step.inserted)])
	}
	return {
		'before':     field(meta, 'revision')
		'fromHash':   field(meta, 'digest')
		'toHash':     json2.Any(to_hash)
		'units':      json2.Any(change.units)
		'afterUnits': json2.Any(change.after_units)
		'steps':      json2.Any(steps)
	}
}

// The request never supplies rendered markup, a quote, an actor or a file
// body. Read the exact document protected by the same CAS as the entry.
fn review_document(product string, snapshot chord.Snapshot, args map[string]json2.Any,
	mut entry map[string]json2.Any, mut put map[string]json2.Any) ! {
	action := str_field(args, 'action')
	path := str_field(args, 'path')
	value := field(args, if action == 'edit_file' { 'edits' } else { 'comments' })
	if value !is []json2.Any { return error('Expected a document operation list') }
	items := value.as_array()
	mut manifest := file_manifest(snapshot)!
	record := manifest[path] or { return error('Unknown Vroom file') }
	meta := record.as_map()
	hash := str_field(args, 'hash')
	if !contracts.durable_document(action, path.ends_with('.md'), hash == str_field(meta, 'digest'),
		items.len) {
		return error('Expected the saved Markdown digest and a bounded list of changes')
	}
	source := file_content(snapshot, path, meta)!
	if action == 'edit_file' {
		mut edits := []roomfs.Edit{cap: items.len}
		for row in items {
			if row !is map[string]json2.Any { return error('Invalid document edit') }
			item := row.as_map()
			if item.len != 2 || field(item, 'old') !is string || field(item, 'new') !is string {
				return error('Each edit requires only old and new text')
			}
			old := str_field(item, 'old')
			replacement := str_field(item, 'new')
			// Empty replacement deletes the match. Whitespace is significant.
			if !safe_text(old, 4096, true) || !safe_text(replacement, 4096, true) {
				return error('Invalid Markdown replacement text')
			}
			edits << roomfs.Edit{ old: old, new: replacement }
		}
		updated, change := roomfs.replace_with_changes(source, edits)!
		validate_file_content(path, updated)!
		manifest[path] = file_metadata(snapshot.revision + 1, updated)
		put[manifest_key] = manifest
		put[file_key(path)] = updated
		digest := str_field(manifest[path]!.as_map(), 'digest')
		entry['editDigest'] = digest
		entry['anchorChange'] = anchor_change(meta, digest, change)
		return
	}
	mut comments := []roomfs.Comment{cap: items.len}
	mut bytes := 0
	for row in items {
		if row !is map[string]json2.Any { return error('Invalid document comment') }
		item := row.as_map()
		if field(item, 'text') !is string || (item.len != 1
			&& (item.len != 3 || 'start' !in item || 'end' !in item)) {
			return error('Expected comment text alone or with both selection offsets')
		}
		text := str_field(item, 'text')
		bytes += text.len
		if bytes > 4096 || !text_ok(text, 4096, true) {
			return error('Expected nonblank comment text within the Vroom message budget')
		}
		// As in Roam, absence of an anchor describes the reviewer's note.
		// It is not independent evidence of a file deletion.
		if item.len == 1 {
			comments << roomfs.Comment{ text: text, deleted: true }
			continue
		}
		comments << roomfs.Comment{
			start: number(field(item, 'start'))!
			end:   number(field(item, 'end'))!
			text:  text
		}
	}
	quoted := roomfs.quote_comments(source, comments)!
	uri := 'vroom://${product}/${snapshot.id}/file/${snapshot.revision}/${path}'
	message := roomfs.comments_text(uri, path, quoted)
	if !text_ok(message, 4096, true) {
		return error('Document comments and escaped quotes must fit one 4096-byte message')
	}
	mut sent := []json2.Any{cap: quoted.len}
	for comment in quoted {
		if comment.deleted {
			sent << json2.Any({
				'text':    json2.Any(comment.text)
				'quote':   ''
				'deleted': true
			})
			continue
		}
		sent << json2.Any({
			'start': json2.Any(comment.start)
			'end':   comment.end
			'quote': comment.quote
			'text':  comment.text
		})
	}
	// A review is one ordinary, untrusted message. Every consumer, including
	// watches, search, resets and forks, sees the same transcript ordinal.
	// Retain structured display data only on the entry, never in telemetry.
	entry.delete('hash')
	entry.delete('path')
	entry['action'] = 'message'
	entry['message'] = message
	entry['document'] = {
		'path':     json2.Any(path)
		'hash':     hash
		'revision': snapshot.revision
		'comments': sent
	}
}
