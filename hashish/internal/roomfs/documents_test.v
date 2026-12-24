module roomfs

import encoding.utf16
import json2

struct AnchorExample {
	before string
	after  string
	edits  []Edit
	steps  []ChangeStep
}

// Read the two source-to-span sections of the shared browser fixture.
struct AnchorExamples {
	revision string
	whole    []AnchorExample
	replace  []AnchorExample
}

fn test_pinned_markdown_change_coordinates() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfs/testdata/pi-anchors.json').to_string()
	examples := json2.decode[AnchorExamples](raw)!
	assert examples.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert examples.whole.len == 15 && examples.replace.len == 7
	for sample in examples.whole {
		change := whole_change(sample.before, sample.after)!
		assert change.units == utf16.encode(sample.before).len
		assert change.after_units == utf16.encode(sample.after).len
		assert change.steps == sample.steps
	}
	for sample in examples.replace {
		result, change := replace_with_changes(sample.before, sample.edits)!
		assert result == sample.after
		assert change.units == utf16.encode(sample.before).len
		assert change.after_units == utf16.encode(sample.after).len
		assert change.steps == sample.steps
	}
}

fn test_markdown_changes_preserve_whole_scalars_and_bound_the_source() ! {
	for invalid in ['x'.repeat(4097), [u8(0xed), 0xa0, 0x80].bytestr()] {
		if _ := whole_change(invalid, 'ok') { assert false }
		if _ := whole_change('ok', invalid) { assert false }
	}
	full := '🌕'.repeat(1024)
	assert whole_change(full, full)! == DocumentChange{2048, 2048, []ChangeStep{}}
	assert whole_change('🗻', '🗼🗻')!.steps == [ChangeStep{0, 2, 4}]
	assert whole_change('A🌕A', 'AA')!.steps == [ChangeStep{1, 3, 0}]
	assert whole_change('e\u0301', 'é')!.steps == [ChangeStep{0, 2, 1}]
	edits := []Edit{len: 100, init: Edit{'🌕', 'a🌕'}}
	result, change := replace_with_changes('🌕', edits)!
	assert result == 'a'.repeat(100) + '🌕'
	assert change.units == 2 && change.after_units == 102
	assert change.steps.len == 100
	assert change.steps[99] == ChangeStep{99, 101, 3}
}

fn edits_refused(source string, edits []Edit) {
	if _ := replace_exact(source, edits) {
		assert false, 'Unexpected document edit'
	}
}

fn comments_refused(source string, comments []Comment) {
	if _ := quote_comments(source, comments) {
		assert false, 'Unexpected document quote'
	}
}

fn test_replacements_target_each_intermediate_text_and_include_overlapping_matches() ! {
	source := '🟡 Plan\r\n- Ship #1\r\n'
	edits := [Edit{'#1', '#2'}, Edit{'Ship #2', 'Review #2'}, Edit{'🟡 ', ''}]
	assert replace_exact(source, edits)! == 'Plan\r\n- Review #2\r\n'
	assert replace_exact('削除', [Edit{'削除', ''}])! == ''
	assert replace_exact('aa', [Edit{'aa', 'aa'}])! == 'aa'
	edits_refused(source, [Edit{'#1', '#2'}, Edit{'Ship #1', 'Done'}])
	assert source == '🟡 Plan\r\n- Ship #1\r\n'
	edits_refused('banana', [Edit{'ana', 'X'}])
	edits_refused('🟡🟡🟡', [Edit{'🟡🟡', 'X'}])
	edits_refused('a b', [Edit{'a', 'b'}, Edit{'b', 'c'}])
	edits_refused('abc', [Edit{'', 'x'}])
	edits_refused('résumé', [Edit{'re\u0301', 'Re'}])
}

fn test_replacement_bounds_are_utf8_bytes_including_intermediate_steps() ! {
	edits := []Edit{len: 100, init: Edit{'a', 'aa'}}
	edits_refused('a', edits)
	valid := []Edit{len: 100, init: Edit{'a', 'ab'}}
	assert replace_exact('a', valid)! == 'a' + 'b'.repeat(100)
	edits_refused('a', []Edit{len: 101, init: Edit{'a', 'ab'}})
	edits_refused('a', [])
	full := '🟡'.repeat(1024)
	assert replace_exact('a', [Edit{'a', full}])! == full
	edits_refused('a', [Edit{'a', full + 'x'}, Edit{'x', ''}])
	edits_refused(full + 'x', [Edit{'x', ''}])
	partial := [u8(0x9f), 0x9f, 0xa1].bytestr()
	edits_refused(full, [Edit{partial, 'a'}])
	edits_refused('a', [Edit{'a', partial}])
	edits_refused('a' + partial, [Edit{'a', 'b'}])
}

fn test_comment_offsets_preserve_lines_supplementary_scalars_and_selection_order() ! {
	source := '🌕\r\ncafé e\u0301 🌕'
	comments := [Comment{12, 14, 'last'}, Comment{0, 2, 'first'}, Comment{2, 8, 'raw'},
		Comment{7, 11, 'overlap'}, Comment{0, 2, 'same range'}]
	selected := quote_comments(source, comments)!
	assert selected.map(it.quote) == ['🌕', '🌕', '\r\ncafé', 'é e\u0301', '🌕']
	for i, entry in selected {
		assert entry.start == comments[i].start
		assert entry.end == comments[i].end
		assert entry.text == comments[i].text
	}
	for comment in [Comment{-1, 1, 'negative'}, Comment{1, 2, 'low surrogate'},
		Comment{0, 1, 'high surrogate'}, Comment{4, 4, 'empty'}, Comment{5, 4, 'backwards'},
		Comment{0, 15, 'past end'}, Comment{0, max_int, 'too large'}, Comment{min_int, 1, 'underflow'},
		Comment{0, 2, ''}] {
		comments_refused(source, [comments[0], comment])
	}
}

fn test_quote_limit_keeps_whole_unicode_scalars_and_original_end() ! {
	prefix := 'a'.repeat(1999)
	text := '😊' + prefix + '🧭end'
	quoted := quote_comments(text, [Comment{2, 2006, 'split'}, Comment{3, 2003, 'exact'},
		Comment{3, 2004, 'plus one'}, Comment{2001, 2003, 'emoji'}])!
	assert quoted[0].quote == prefix + '…'
	assert quoted[0].end == 2006
	assert quoted[1].quote == prefix[1..] + '🧭'
	assert quoted[2].quote == quoted[1].quote + '…'
	assert quoted[3].quote == '🧭'
	comments_refused(text, [Comment{2, 2002, 'invalid endpoint even on a long quote'}])
	comments_refused(text, [Comment{2, 2001, 'ok'}, Comment{0, 1, 'split'}])
}

fn test_comment_size_counts_code_points_and_batches_are_bounded() ! {
	comment := Comment{0, 1, 'A'}
	assert quote_comments('x', []Comment{len: 50, init: comment})!.len == 50
	comments_refused('x', []Comment{len: 51, init: comment})
	comments_refused('x', [])
	comments_refused('', [comment])
	comments_refused('x'.repeat(4097), [comment])
	assert quote_comments('x', [Comment{0, 1, '😊'.repeat(4000)}])![0].quote == 'x'
	comments_refused('x', [Comment{0, 1, 'x'.repeat(4001)}])
	comments_refused('x', [Comment{0, 1, '😊'.repeat(4001)}])
	invalid := [u8(0xed), 0xa0, 0x80].bytestr()
	comments_refused('x', [Comment{0, 1, invalid}])
	comments_refused('x' + invalid, [comment])
}

fn test_comment_projection_escapes_attributes_quotes_and_comment_markup_once() ! {
	quoted := quote_comments('<&">\nline', [Comment{0, 4, '</text><x>&lt;'},
		Comment{5, 9, 'say "yes" & it\'s done'}])!
	assert comments_text('id"&', 'plan/<file>.md', quoted) == '<document-comments document="id&quot;&amp;" name="plan/&lt;file&gt;.md">\n' +
		'<comment>\n<quote>&lt;&amp;&quot;&gt;</quote>\n<text>&lt;/text&gt;&lt;x&gt;&amp;lt;</text>\n</comment>\n' +
		"<comment>\n<quote>line</quote>\n<text>say &quot;yes&quot; &amp; it's done</text>\n</comment>\n" +
		'</document-comments>'
}
