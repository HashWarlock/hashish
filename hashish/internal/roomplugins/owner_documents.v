module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2
import os

const owner_topic_page = 500

// Relative paths below the host's documentation root come exclusively
// from the trusted snapshot. Row keys are opaque, never path components.
fn panel_location(root string, row PanelRow) !(string, string) {
	relative := source_text(row.raw, 'location')
	if !source_safe_text(relative) || relative.split('/').any(it.starts_with('.')) {
		return error(owner_invalid)
	}
	path := storage.local(root, relative) or { return error(owner_invalid) }
	if !os.is_dir(path) || os.is_link(root) { return error(owner_invalid) }
	return relative, path
}

fn listed_topics(root string, folder string) ![]string {
	dir := storage.local(root, folder + '/docs') or { return error(owner_invalid) }
	if !os.exists(dir) { return []string{} }
	files := os.ls(dir) or { return error(owner_unavailable) }
	if files.len > 16384 { return error(owner_unavailable) }
	mut names := []string{}
	for f in files {
		if !f.ends_with('.md') { continue }
		topic := f[..f.len - 3]
		if storage.plugin_topic_name(topic) { names << topic }
	}
	names.sort()
	return names
}

fn topic_window(root string, folder string, after string, names []string) !json2.Any {
	mut topics := []json2.Any{}
	mut more := false
	for name in names {
		if name <= after { continue }
		if topics.len == owner_topic_page {
			more = true
			break
		}
		size, _ := storage.plugin_document(root, folder, 'docs/' + name + '.md', true) or { continue }
		topics << json2.Any({
			'topic':   json2.Any(name)
			'bytes':   size
			'unshown': json2.Any(json2.null)
		})
	}
	return {
		'topics': json2.Any(topics)
		'more':   more
	}
}

fn (mut h PanelHub) document(method string, args json2.Any) !json2.Any {
	plugin := source_text(args, 'plugin')
	key := source_text(args, 'root')
	fields := args.as_map()
	file := source_value(args, 'file')
	kind := source_kind(file)
	topic := source_text(file, 'topic')
	after := source_value(args, 'after')
	supported := match method {
		'details' { fields.len == 2 }
		'topics' {
			fields.len == 3 && 'after' in fields && (after is json2.Null || (after is string && after.str().len <= 255))
		}
		'file' {
			fields.len == 3 && file is map[string]json2.Any && ((kind in ['readme', 'changelog'] && file.as_map().len == 1)
				|| (kind == 'topic' && file.as_map().len == 2 && storage.plugin_topic_name(topic)))
		}
		else { false }
	}
	at := h.view.paths[key + '\x00' + plugin] or { -1 }
	if at < 0 || !supported || !source_safe_text(key) || !source_safe_text(plugin) {
		return error(owner_invalid)
	}
	row := h.view.rows[at]
	folder, path := if method == 'details' && 'location' !in row.raw.as_map() {
		'', ''
	} else {
		panel_location(h.root, row)!
	}
	names := if method == 'topics' || kind == 'topic' {
		listed_topics(h.root, folder)!
	} else {
		[]string{}
	}
	if !contracts.panel_document(h.live(), at >= 0, supported, kind == 'topic', topic in names) {
		return error(owner_invalid)
	}
	if method == 'details' {
		return {
			'warnings': source_value(row.raw, 'warnings')
			'requires': model.strings_any(row.data.requires)
			'needs':    model.strings_any(h.view.report.rows[at].needs)
			'neededBy': model.strings_any(h.view.dependents(row))
			'docs':     source_value(row.raw, 'docs')
			'folder':   path
		}
	}
	if method == 'topics' {
		return topic_window(h.root, folder, source_text(args, 'after'), names)!
	}
	leaf := match kind {
		'readme' { 'README.md' }
		'changelog' { 'CHANGELOG.md' }
		else { 'docs/' + topic + '.md' }
	}
	size, text := storage.plugin_document(h.root, folder, leaf, false) or { return error(owner_invalid) }
	if size > storage.panel_text_bytes {
		return {
			'kind':  json2.Any('unshown')
			'why':   'too_large'
			'bytes': size
		}
	}
	if !utf8.validate_str(text) {
		return {
			'kind':  json2.Any('unshown')
			'why':   'not_utf8'
			'bytes': json2.Any(json2.null)
		}
	}
	return {
		'kind': json2.Any('text')
		'text': text
	}
}
