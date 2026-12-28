module roomplugins

import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field }
import hashish.internal.storage
import json2
import os

// Enumerate the installed copies once. Metadata is an assertion of the
// trusted installer. Only the selected repositories need a manifest scan.
struct LocalCopy {
	id          string
	pin         SourcePin
	installed   bool
	provisional bool
	load_failed bool
	stamp       string
}

struct InspectedCopy {
	pin     SourcePin
	id      string
	stamp   string
	names   []string
	failure string
}

struct CopyIndex {
	root   string
	copies map[string][]LocalCopy
mut:
	seen map[string]InspectedCopy
}

fn copy_name(name string) bool {
	return name.len in 1 .. 97 && folder_segment(name) && !name.starts_with('.')
}

fn installed_copy(root string, id string) !LocalCopy {
	dir := 'plugin-copies/' + id
	source_file(root, dir + '/.pi-roam-copy', 1024)!
	package := storage.local(root, dir + '/package')!
	if !os.is_dir(package) { return error(source_invalid) }
	raw := source_file(root, dir + '/copy.json', 16384)!
	row := source_object(raw, 16384)!
	pin := source_pin(str_field(row, 'request'), field(row, 'artifact'))!
	if row.len != 6 || field(row, 'provisional') !is bool || field(row, 'loadFailed') !is bool
		|| str_field(row, 'deps') !in ['installed', 'none'] || pin.source != str_field(row, 'source') {
		return error(source_invalid)
	}
	return LocalCopy{id, pin, str_field(row, 'deps') == 'installed', row['provisional']!.bool(), row['loadFailed']!.bool(), sha(raw)}
}

fn index_copies(root string) !CopyIndex {
	path := storage.local(root, 'plugin-copies')!
	before := os.lstat(path) or {
		if os.is_not_exist(err) { return CopyIndex{ root: root } }
		return err
	}
	if before.get_filetype() != .directory { return error(source_invalid) }
	mut names := os.ls(path)!
	if names.len > 128 { return error(source_invalid) }
	names.sort()
	mut folded := map[string]bool{}
	mut copies := map[string][]LocalCopy{}
	for name in names {
		if !copy_name(name) { continue }
		key := name.to_lower_ascii()
		if key in folded { return error(source_invalid) }
		folded[key] = true
		found := installed_copy(root, name) or { continue }
		copies[found.pin.source] << found
	}
	if !folder_unchanged(before, os.lstat(path)!) { return error(source_invalid) }
	return CopyIndex{ root: root, copies: copies }
}

// Only the copy's package/ subtree may contribute candidates. Use the same
// bounded Chord package listings, manifest and maker decisions as plugin-scan.
fn inspect_package(root string, copy LocalCopy) !InspectedCopy {
	folders := read_folders(root, 'plugin-copies/' + copy.id, 'own')!
	if folders.len == 0 || folders.len > 32 { return error(source_invalid) }
	mut candidates := []Candidate{cap: folders.len}
	for f in folders {
		if f.name != 'package' && !f.name.starts_with('package/') { return error(source_invalid) }
		candidates << observe(f)
	}
	verdicts := judge_folders(candidates, map[int]int{})
	mut names := []string{}
	mut stamps := [copy.stamp]
	for i, c in candidates {
		f := c.folder
		verdict := local_verdict(f, verdicts[i])
		if verdict.kind != 'chosen' { return error(source_invalid) }
		names << verdict.claim
		stamps << json2.encode([f.name, sha(f.manifest), sha(f.maker), f.provenance.digest,
			f.facets.join(',')])
	}
	return InspectedCopy{copy.pin, copy.id, sha(json2.encode(stamps)), names, ''}
}

fn (mut idx CopyIndex) inspect(copy LocalCopy) InspectedCopy {
	if inspected := idx.seen[copy.id] { return inspected }
	result := inspect_package(idx.root, copy) or { InspectedCopy{ failure: 'candidate' } }
	idx.seen[copy.id] = result
	return result
}

// Prefer the exact current installation. Multiple replacement copies are
// ambiguous. Never let directory enumeration order authorize a replacement.
fn (mut idx CopyIndex) choose(pin SourcePin, current string, current_only bool, except string) InspectedCopy {
	mut matches := []LocalCopy{}
	mut failure := 'missing'
	for copy in idx.copies[pin.source] {
		if copy.id == except || (current_only && current != copy.id) { continue }
		exact := copy.pin.artifact == pin.artifact
		whole := contracts.source_whole(copy.pin.source == pin.source, exact, copy.installed,
			copy.provisional, copy.load_failed)
		if !whole {
			if exact {
				failure = if copy.load_failed {
					'load'
				} else if copy.provisional {
					'provisional'
				} else {
					'dependencies'
				}
			}
			continue
		}
		if copy.id == current { return idx.inspect(copy) }
		matches << copy
	}
	if matches.len == 1 { return idx.inspect(matches[0]) }
	return InspectedCopy{ failure: if matches.len > 1 { 'ambiguous' } else { failure } }
}
