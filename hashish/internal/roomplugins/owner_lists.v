module roomplugins

import hashish.internal.model
import json2

fn owner_state_words(kind string) string {
	return match kind {
		'refused_running' { 'refused, still running' }
		'off_pending' { 'not removed everywhere yet' }
		'on_pending' { 'not running everywhere yet' }
		'needs_install' { 'needs install' }
		'loaded', 'off' { '' }
		else { kind }
	}
}

fn (row PanelRow) entry(status ControlRow) json2.Any {
	verdict := source_value(row.raw, 'verdict')
	mut state := {
		'kind': json2.Any(status.kind)
	}
	match status.kind {
		'failed' { state['changedSince'] = json2.Any(status.since) }
		'needs_install' { state['next'] = json2.Any(status.next) }
		'shadowed' { state['by'] = source_value(verdict, 'by') }
		'refused', 'refused_running' { state['reason'] = source_value(verdict, 'reason') }
		else {}
	}
	info := source_value(row.raw, 'manifest')
	mut manifest := json2.Any(json2.null)
	if info !is json2.Null {
		mut fields := map[string]json2.Any{}
		for k in ['name', 'version', 'title', 'description', 'icon'] {
			fields[k] = source_value(info, k)
		}
		manifest = json2.Any(fields)
	}
	return {
		'plugin':       json2.Any(row.data.plugin)
		'root':         row.data.root
		'origin':       source_text(row.raw, 'origin')
		'rootRequired': source_flag(row.raw, 'rootRequired')
		'manifest':     manifest
		'warnings':     source_list(row.raw, 'warnings').len
		'needs':        status.needs.len
		'state':        state
		'switch':       row.current
	}
}

fn owner_list(rows []json2.Any, more bool) json2.Any {
	return {
		'rows':      json2.Any(rows)
		'moreAfter': more
	}
}

struct OwnerSort {
	key string
	at  int
}

fn (d PanelView) members(lists map[string]bool, window int) map[string]json2.Any {
	mut status := {
		'kind': json2.Any(d.report.kind)
	}
	if d.report.count > 0 { status['count'] = json2.Any(d.report.count) }
	mut view := {
		'status':  json2.Any(status)
		'toApply': json2.Any(d.report.changes.len)
	}
	for name in ['marks', 'lastApply', 'supervised', 'policy'] {
		view[name] = source_value(d.raw, name)
	}
	if 'plugins' in lists {
		mut order := []OwnerSort{}
		for at, row in d.rows { order << OwnerSort{row.data.plugin + '\x00' + row.data.root, at} }
		order.sort(a.key < b.key)
		mut entries := []json2.Any{}
		for item in order {
			if entries.len >= window { break }
			entries << d.rows[item.at].entry(d.report.rows[item.at])
		}
		view['plugins'] = owner_list(entries, order.len > window)
	}
	if 'failing' in lists { view['failing'] = owner_list(d.failing, false) }
	if 'pageErrors' in lists {
		view['pageErrors'] = owner_list(source_list(source_value(d.raw, 'pageErrors'), 'errors'), false)
	}
	if 'problems' in lists {
		mut problems := source_list(source_value(d.raw, 'discovery'), 'problems').clone()
		problems.sort_with_compare(fn (a &json2.Any, b &json2.Any) int {
			return compare_owner_paths(source_text(*a, 'path'), source_text(*b, 'path'))
		})
		view['problems'] = owner_list(problems, false)
	}
	return view
}

fn compare_owner_paths(a string, b string) int {
	if a == b { return 0 }
	return if a < b { -1 } else { 1 }
}

fn owner_column(value string, width int) string {
	n := width - source_width(value)
	return if n > 0 { value + ' '.repeat(n) } else { value }
}

fn (row PanelRow) line(status ControlRow) string {
	cur := row.current
	locked := source_kind(cur) == 'locked'
	always := locked && source_kind(source_value(cur, 'by')) == 'base'
	position := if cur is json2.Null {
		status.kind
	} else if source_kind(cur) == 'required' {
		'required'
	} else if always {
		'always on (' + source_text(source_value(cur, 'by'), 'reason') + ')'
	} else if source_flag(cur, 'on') {
		'on'
	} else {
		'off'
	}
	mut notes := []string{}
	if locked && !always {
		by := source_value(cur, 'by')
		notes << if source_kind(by) == 'denied' {
			'denied by device policy (' + policy_origin(by) + ')'
		} else {
			source_locked(cur)
		}
	}
	mut word := owner_state_words(status.kind)
	if status.kind in ['refused', 'refused_running'] {
		word += ': ' + source_text(source_value(row.raw, 'verdict'), 'reason')
	}
	if status.kind == 'needs_install' && status.next == 'restart' {
		word = 'dependencies installed: restart to load them'
	}
	if word != '' { notes << word }
	return [owner_column(source_text(row.raw, 'origin'), 10), owner_column(row.data.name, 24),
		owner_column(position, 10), owner_column(source_text(row.raw, 'label'), 24),
		owner_column(source_text(source_value(row.raw, 'manifest'), 'version'), 10), notes.join('; ')].join(' ').trim_right(' ')
}

fn (d PanelView) plugin_list() json2.Any {
	mut order := []OwnerSort{}
	for i, row in d.rows {
		if row.data.name != '' { order << OwnerSort{row.data.name, i} }
	}
	order.sort(a.key < b.key)
	mut plugins := []json2.Any{}
	mut lines := []string{}
	for pair in order {
		row := d.rows[pair.at]
		status := d.report.rows[pair.at]
		manifest := source_value(row.raw, 'manifest')
		plugins << json2.Any({
			'name':        json2.Any(row.data.name)
			'title':       source_text(manifest, 'title')
			'description': source_text(manifest, 'description')
			'origin':      source_text(row.raw, 'origin')
			'switch':      row.current
			'state':       status.kind
			'requires':    model.strings_any(row.data.requires)
			'needs':       model.strings_any(status.needs)
		})
		lines << row.line(status)
	}
	return {
		'plugins': json2.Any(plugins)
		'lines':   model.strings_any(lines)
	}
}
