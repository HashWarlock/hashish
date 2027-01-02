module roomregistry

// Pi plugins/commands/own.server.ts (MIT, docs/vroom/PI-LICENSE).
// Whitelist labels here, even for rejected entries. A report never
// serializes the source tree, argument values or a parser exception.
import hashish.internal.model
import json2
import os

struct KeyDiagnostics {
	name   string
	looked []string
mut:
	paths    []string
	broken   []string
	issues   []string
	kept     bool
	sources  []json2.Any
	leaves   []json2.Any
	problems []json2.Any
}

fn new_key_diagnostics(root string, name string) KeyDiagnostics {
	mut looked := []string{}
	if root != '' {
		looked << os.join_path(root, keys_main)
		if name == 'admin' { looked << os.join_path(root, keys_dir) + os.path_separator }
	}
	return KeyDiagnostics{name: name, looked: looked}
}

fn (mut d KeyDiagnostics) source(src KeySource, action int, published bool) {
	file := json2.Any({'kind': json2.Any('file'), 'path': src.path})
	state := if action == 1 { 'read' } else if action == 2 { 'kept' } else { 'unreadable' }
	d.paths << src.path
	d.sources << json2.Any({'source': file, 'state': state})
	if action == 1 { return }
	if action == 2 { d.kept = true }
	text := if src.read { 'Expected a JSON object' } else { 'Cannot read key settings' }
	d.broken << src.path
	d.issues << text
	d.problems << json2.Any({
		'layer': json2.Any(d.name)
		'source': file
		'kind': if src.read { 'schema' } else { 'unreadable' }
		'text': text
		'applied': if action == 2 { 'last-good' } else if published { 'held' } else { 'left-out' }
	})
}

fn key_pointer(name string) string {
	return '/' + name.replace('~', '~0').replace('/', '~1')
}

fn key_label(item json2.Any, addition bool) string {
	if item is string { return shortcut_text(item) or { '(not a key)' } }
	if !addition || item !is map[string]json2.Any { return '(not a key)' }
	obj := item.as_map()
	text := shortcut_text(model.str_field(obj, 'key')) or { return '(not a key)' }
	return if 'args' in obj { text + ' (with args)' } else { text }
}

fn (mut d KeyDiagnostics) display(rows map[string]json2.Any) {
	for name, value in rows {
		if value !is map[string]json2.Any { continue }
		base := key_pointer(name)
		for field, list in value.as_map() {
			if field == 'add' && list is []json2.Any {
				for i, item in list.as_array() {
					d.leaves << json2.Any({
						'at': json2.Any(base + '/add/' + i.str())
						'value': key_label(item, true)
					})
				}
			} else if field == 'remove' {
				mut label := json2.Any('(not a key)')
				if list is []json2.Any { label = model.strings_any(list.as_array().map(key_label(it, false))) }
				d.leaves << json2.Any({'at': json2.Any(base + '/remove'), 'value': label})
			}
		}
	}
}

fn (d KeyDiagnostics) finish(action int, skipped map[string]string) string {
	kind := if action == 0 { 'absent' } else if action == 1 { 'read' } else { 'unreadable' }
	mut status := {'kind': json2.Any(kind)}
	mut entries := []json2.Any{}
	mut reasons := map[string]json2.Any{}
	for name, reason in skipped {
		reasons[name] = reason
		entries << json2.Any({
			'reporter': json2.Any(keys_reporter)
			'at': key_pointer(name)
			'layer': d.name
			'status': 'not-applied'
			'text': 'skipped: ' + reason
		})
	}
	if action == 1 {
		status['paths'] = model.strings_any(d.paths)
		status['kept'] = d.kept
		status['skipped'] = reasons
	} else if action in [2, 3] {
		status['paths'] = model.strings_any(d.broken)
		status['problems'] = model.strings_any(d.issues)
		status['held'] = action == 3
		if action == 3 {
			entries << json2.Any({
				'reporter': json2.Any(keys_reporter)
				'at': '/'
				'layer': d.name
				'status': 'held'
				'text': 'its last good keys apply'
			})
		}
	}
	layer := json2.Any({
		'layer': json2.Any(d.name)
		'state': kind
		'looked': model.strings_any(d.looked)
		'sources': d.sources
		'leaves': d.leaves
	})
	return model.encode({
		'status': json2.Any(status)
		'layer': layer
		'entries': entries
		'problems': d.problems
	})
}

fn (now KeySnapshot) report() !KeyReport {
	mut statuses := map[string]json2.Any{}
	mut layers := []json2.Any{}
	mut entries := []json2.Any{}
	mut problems := []json2.Any{}
	for name, data in {'admin': now.admin.diagnostic, 'pi': now.pi.diagnostic} {
		value := model.parse_json(data) or { return error(refused) }
		row := value.as_map()
		statuses[name] = model.field(row, 'status')
		layers << model.field(row, 'layer')
		entries << model.field(row, 'entries').as_array()
		problems << model.field(row, 'problems').as_array()
	}
	file := json2.Any({
		'name': json2.Any(keys_main)
		'declaredBy': 'pi.commands'
		'layers': layers
		'problems': problems
		'entries': entries
		'pending': []json2.Any{}
	})
	return KeyReport{now.generation, json2.Any(statuses), file}
}
