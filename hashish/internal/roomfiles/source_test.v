module roomfiles

import hashish.internal.model { parse_json, str_field }

fn test_file_source_against_pinned_search_and_completion() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-source.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data['cases']!.as_array().len == 6
	rows := data['rows']!.as_array()
	assert rows.len == 18
	mut merged := []FileSuggestion{}
	mut total := 0
	for i, sample in rows {
		r := sample.as_map()
		query := str_field(r, 'query')
		opts := FileSuggestOptions{
			folder: str_field(r, 'folder')
			other: r['other']!.bool()
			hint: str_field(r, 'hint')
			mention_folder: str_field(r, 'action')
		}
		mode := source_mode(query, opts.other)!
		assert ['skip', 'search', 'search', 'complete'][mode] == str_field(r, 'op')
		expected := r['items']!.as_array()
		if mode == 0 {
			assert expected.len == 0
			continue
		}
		src := file_source(mode, str_field(r, 'machine'), str_field(r, 'home'), query, opts)!
		assert src.folder == str_field(r, 'under')
		assert src.term == str_field(r, 'term')
		mut hits := []FileHit{}
		for hit in r['hits']!.as_array() {
			h := hit.as_map()
			hits << FileHit{str_field(h, 'path'), str_field(h, 'kind'), h['score']!.int(),
				str_field(h, 'placed')}
		}
		outcome := str_field(r, 'outcome')
		kind := if outcome == 'ok' { 'folder' } else if outcome == 'absent' { 'missing' } else { 'failed' }
		group := src.suggestions(str_field(r, 'placed'), FileMatches{entries: hits}, true, false, kind) or {
			assert outcome == 'failed', 'unexpected refusal at row ${i}'
			continue
		}
		assert outcome != 'failed'
		assert group.items.len == expected.len
		total += group.items.len
		for j, item in group.items {
			e := expected[j].as_map()
			assert item.key == str_field(e, 'key')
			assert item.subject.machine == str_field(e, 'machine')
			assert item.subject.path == str_field(e, 'path')
			assert item.kind == str_field(e, 'kind')
			assert item.label == str_field(e, 'label')
			assert item.typed == str_field(e, 'typed')
			assert item.hint == str_field(e, 'hint')
			assert item.score == e['score']!.int()
			assert item.continuation == str_field(e, 'continuation')
		}
		if i < 2 { merged << group.items }
	}
	assert total == 25
	order := top_mentions(merged.map(MentionRank{it.label, it.score}))!
	assert order.map(merged[it].key) == data['ranked']!.as_array().map(it.str())
}

fn test_file_source_rejects_stale_or_malformed_rows() ! {
	src := file_source(3, 'docs', '/work', './')!
	row := FileHit{path: 'ok', kind: 'file'}
	good := FileMatches{entries: [row], partial: true}
	assert src.suggestions('/work', good, true, false, 'folder')!.partial
	for bad in ['../escape', '/root', 'sub/folder', '', '.'] {
		entry := FileHit{...row, path: bad}
		if _ := src.suggestions('/work', FileMatches{entries: [entry]}, true, false, 'folder') {
			assert false
		}
	}
	if _ := src.suggestions('/work', good, false, false, 'folder') { assert false }
	if _ := src.suggestions('/work', good, true, true, 'folder') { assert false }
	if _ := src.suggestions('/work', FileMatches{}, false, false, 'missing') { assert false }
	if _ := src.suggestions('/work', FileMatches{entries: []FileHit{len: 21, init: row}}, true,
		false, 'folder') { assert false }
}
