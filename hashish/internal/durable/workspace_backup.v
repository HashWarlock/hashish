module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field, valid_digest }
import hashish.internal.roomfs
import json2

pub struct WorkspaceTotals {
pub:
	rooms     int
	revisions int
	files     int
}

// One consistent SQLite snapshot. UUIDs name the shared rooms. Drafts,
// metering objects, personal bookmarks and private sessions are not rooms.
pub fn workspace_history(root string, product string) ![]chord.HistoryRevision {
	validate_scope(product)!
	mut view := chord.read_view(root)!
	defer { view.close() }
	return view.copy_history(product, roomfs.valid_room)!
}

// Check each event against its receipt and its summary. Reconstruct the
// file set incrementally to check old uploads even after edits or removal.
pub fn check_workspace(product string, items []chord.HistoryRevision) !WorkspaceTotals {
	validate_scope(product)!
	mut heads := map[string]int{}
	mut finals := map[string]map[string]json2.Any{}
	mut seen := map[string]bool{}
	mut live_files := map[string]json2.Any{}
	mut file_counts := map[string]int{}
	mut total := 0
	mut previous := ''
	for item in items {
		id := item.id
		validate_id(id)!
		if id != previous {
			if id <= previous { return error('Invalid room order') }
			previous = id
			live_files.clear()
			seen.clear()
		}
		if item.request_id in seen || !valid_digest(item.fingerprint) {
			return error('Invalid room receipt')
		}
		seen[item.request_id] = true
		mut record := map[string]json2.Any{}
		entry_name := 'entry-' + item.revision.str()
		mut files_changed := false
		for doc in item.documents {
			if doc.len != 3 { return error('Invalid room record') }
			name := doc[0]
			if name == 'summary' || name == entry_name {
				if doc[1] != '0' || name in record { return error('Invalid room entry') }
				record[name] = parse_json(doc[2])!
			} else if name == manifest_key || name.starts_with('file-') {
				files_changed = true
				if doc[1] == '1' {
					live_files.delete(name)
				} else {
					live_files[name] = parse_json(doc[2])!
				}
			}
		}
		summary := checked_summary(chord.Snapshot{id, item.revision, record}, product)!
		entry := field(record, entry_name).as_map()
		if !contracts.backup_revision(heads[id], item.revision, number(field(summary, 'entryCount'))!,
			number(field(entry, 'revision'))!, str_field(entry, 'requestId') == item.request_id)
			|| str_field(entry, 'action') == '' {
			return error('Invalid room sequence')
		}
		if files_changed {
			total -= file_counts[id]
			snapshot := chord.Snapshot{id, item.revision, live_files}
			manifest := file_manifest(snapshot)!
			if live_files.len != manifest.len + 1 { return error('Unexpected room file') }
			verified_contents(snapshot, manifest)!
			file_counts[id] = manifest.len
			total += manifest.len
		}
		heads[id] = item.revision
		finals[id] = summary
		if !contracts.backup_count(heads.len, items.len) { return error('Workspace limit exceeded') }
	}
	if !contracts.backup_count(heads.len, items.len) { return error('Empty workspace') }
	for id, summary in finals {
		parent := str_field(summary, 'sourceId')
		forked := 'sourceId' in summary || 'sourceRevision' in summary
		point := if forked { number(field(summary, 'sourceRevision'))! } else { 0 }
		if parent == id || !contracts.backup_ready(number(field(summary, 'activeTasks'))!,
			'resetTaskId' in summary, forked, point, heads[parent]) {
			return error('Workspace has unfinished tasks or a missing fork source')
		}
		mut ancestor := parent
		for depth := 0; ancestor != ''; depth++ {
			if depth >= 16 || ancestor !in finals { return error('Invalid fork lineage') }
			ancestor = str_field(finals[ancestor], 'sourceId')
		}
	}
	return WorkspaceTotals{heads.len, items.len, total}
}
