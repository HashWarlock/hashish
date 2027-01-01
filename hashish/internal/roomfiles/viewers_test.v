module roomfiles

import hashish.internal.model { parse_json, str_field }
import json2

fn viewer_fixture() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-viewers.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut counts := []int{}
	for suite in data['suites']!.as_array() {
		counts << suite.as_map()['names']!.as_array().len
	}
	assert counts == [4, 8, 3]
	return data
}

fn test_pinned_hidden_names_and_restricted_components() ! {
	entries := viewer_fixture()!['hidden']!.as_array()
	assert entries.len == 23
	for entry in entries {
		row := entry.as_map()
		name := str_field(row, 'name')
		assert hidden(name) == row['value']!.bool(), name
	}
	// The display rule never authorizes a path.
	for name in ['.env', '.env.local', '.npmrc'] {
		assert !hidden(name)
		assert !component(name)
	}
}

fn test_pinned_file_types_and_groups() ! {
	f := viewer_fixture()!
	rows := f['types']!.as_array()
	assert rows.len == 73
	for input in rows {
		row := input.as_map()
		name := str_field(row, 'name')
		view := file_view(name, [], 'text')!
		assert view.has_extension == row['has_extension']!.bool(), name
		assert view.extension == str_field(row, 'extension'), name
		assert view.mime == str_field(row, 'mime'), name
		assert view.kind == str_field(row, 'kind'), name
	}
	known := file_types()
	assert known.len == 41
	assert f['known']!.as_array().len == known.len
	for i, item in f['known']!.as_array() {
		row := item.as_map()
		assert known[i].extension == str_field(row, 'extension')
		assert known[i].mime == str_field(row, 'type')
	}
	assert f['groups']!.as_array().len == 4
	for group in f['groups']!.as_array() {
		row := group.as_map()
		assert file_extensions(str_field(row, 'kind')) == row['extensions']!.as_array().map(it.str())
	}
	assert f['overrides']!.as_array().len == 4
	for item in f['overrides']!.as_array() {
		row := item.as_map()
		view := file_view(str_field(row, 'name'), [], 'text')!
		mime := view.type_in({
			'md': 'text/x-review'
		}) or { '' }
		assert mime == str_field(row, 'result')
		if _ := view.type_in(map[string]string{}) {
			assert false
		}
	}
}

fn test_pinned_viewer_order_and_fallback() ! {
	tabs := viewer_fixture()!['tabs']!.as_array()
	assert tabs.len == 8
	for selection in tabs {
		row := selection.as_map()
		mut registry := []FileViewer{}
		for raw in row['registry']!.as_array() {
			item := raw.as_map()
			registry << FileViewer{
				viewer:     str_field(item, 'viewer')
				extensions: item['extensions']!.as_array().map(it.str())
				holds:      str_field(item, 'holds')
			}
		}
		name := str_field(row, 'name')
		view := file_view(name, registry, str_field(row, 'text'))!
		assert view.listed == row['listed']!.as_array().map(it.str()), name
		assert view.viewers == row['viewers']!.as_array().map(it.str()), name
		assert view.duplicates.len == 0
	}
}

fn test_file_viewers_first_registration_wins_and_malformed_holds_fail() ! {
	text := FileViewer{'draw', ['svg'], 'text'}
	binary := FileViewer{'draw', ['png'], 'bytes'}
	for name in ['a.svg', 'a.png'] {
		preferred := file_view(name, [text, binary], 'source')!
		assert preferred.duplicates == ['draw']
		assert preferred.viewers == if name == 'a.svg' { ['draw', 'source'] } else { ['source'] }
	}
	image := file_view('a.PNG', [binary, text], 'source')!
	assert image.viewers == ['draw']
	assert image.duplicates == ['draw']
	assert file_view('logo.svg', [], 'text')!.kind == 'named'
	assert file_view('page.html', [], 'text')!.kind == 'page'
	for item in [FileViewer{'bad', ['svg'], 'html'}, FileViewer{'', ['svg'], 'text'}] {
		if _ := file_view('a.svg', [item], 'text') {
			assert false
		}
	}
	if _ := file_view('a.svg', [], '') {
		assert false
	}
	// A leading period is different from an explicit empty extension.
	assert file_view('.txt', [], 'text')!.type_in({
		'': 'bad'
	}) == none
	suffix := file_view('tail.', [], 'text')!.type_in({
		'': 'custom'
	}) or { '' }
	assert suffix == 'custom'
}
