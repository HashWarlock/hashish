module durable

import hashish.internal.model { field, parse_json, str_field }
import json2

fn test_heads_and_prefixes_match_pinned_durable_source() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-truncate.json').to_string()
	fixture := parse_json(raw)!.as_map()
	heads := field(fixture, 'heads').as_array()
	assert heads.len == 19
	for row in heads {
		item := row.as_map()
		options := field(item, 'options').as_map()
		limits := TruncationOptions{
			max_lines: if n := options['maxLines'] { n.int() } else { default_max_lines }
			max_bytes: if n := options['maxBytes'] { n.int() } else { default_max_bytes }
		}
		want := field(item, 'expected').as_map()
		got := truncate_head(str_field(item, 'content'), limits)!
		assert got.content == str_field(want, 'content')
		assert got.truncated == field(want, 'truncated').bool()
		assert (got.truncated_by or { '' }) == str_field(want, 'truncatedBy')
		assert (got.truncated_by == none) == (field(want, 'truncatedBy') is json2.Null)
		assert got.total_lines == field(want, 'totalLines').int()
		assert got.total_bytes == field(want, 'totalBytes').int()
		assert got.output_lines == field(want, 'outputLines').int()
		assert got.output_bytes == field(want, 'outputBytes').int()
		assert got.last_line_partial == field(want, 'lastLinePartial').bool()
		assert got.first_line_exceeds_limit == field(want, 'firstLineExceedsLimit').bool()
		assert got.max_lines == field(want, 'maxLines').int()
		assert got.max_bytes == field(want, 'maxBytes').int()
		assert truncate_head_of(str_field(item, 'prefix'), got.total_lines, got.total_bytes, limits)! == got
	}
	sizes := field(fixture, 'sizes').as_array()
	assert sizes.len == 12
	for row in sizes {
		item := row.as_map()
		bytes := field(item, 'bytes').int()
		assert format_size(bytes) == str_field(item, 'size')
		assert format_limit(bytes) == str_field(item, 'limit')
	}
}

fn test_truncation_default_limits_and_invalid_prefixes() ! {
	full := 'x\n'.repeat(2000)
	assert !truncate_head(full)!.truncated
	assert truncate_head(full + 'last')!.content == full[..full.len - 1]
	oversized := 'é'.repeat(25601)
	assert truncate_head(oversized)!.first_line_exceeds_limit
	if _ := truncate_head('a', max_lines: -1) {
		assert false
	}
	if _ := truncate_head('a', max_bytes: -1) {
		assert false
	}
	if _ := truncate_head_of('a', 2, 3) {
		assert false, 'Insufficient prefix'
	}
	if _ := truncate_head_of('a\nb', 1, 3) {
		assert false, 'Wrong line count'
	}
	if _ := truncate_head_of('a\n', 1, 3, max_lines: 1) {
		assert false, 'Omitted an uncounted line'
	}
	if _ := truncate_head_of('a', 1, 0) {
		assert false, 'Wrong byte count'
	}
	if _ := truncate_head('é'[..1]) {
		assert false, 'Partial UTF-8'
	}
}
