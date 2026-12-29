module roomgit

import hashish.internal.model { encode, field, parse_json, str_field }
import json2

fn check_printed_counts(items map[string]Counts, output json2.Any) ! {
	expected := output.as_map()
	assert items.len == expected.len
	for file, count in items {
		value := expected[file] or { return error(unavailable) }
		row := value.as_map()
		assert count.binary == (row.len == 0)
		if !count.binary {
			assert field(row, 'additions').int() == count.plus
			assert field(row, 'deletions').int() == count.minus
		}
	}
}

fn test_pinned_parser_examples_and_live_record_boundary() ! {
	f := parse_json($embed_file('testdata/pi-git-suites.json').to_string())!.as_map()
	assert str_field(f, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	steps := field(f,'observations').as_array()
	assert steps.map(str_field(it.as_map(),'op')) == ['logRevisions', 'nameStatus', 'numStats',
		'numStats', 'changedFiles']
	printed := str_field(steps[0].as_map(),'input')
	mut history := []Revision{}
	clean := fn (text string) bool { return text != '' }
	for record in printed.split('\x1e') {
		line := record.trim_left('\n')
		if line == '' { continue }
		fields := line.split('\x00')
		history << revision_row(fields, clean)!
		// The upstream sample uses non-selectable placeholder IDs.
		if _ := revisions(line + '\x00', clean) { assert false }
	}
	assert history == json2.decode[[]Revision](encode(field(steps[0].as_map(),'output')),strict:true)!
	status := steps[1].as_map()
	changes := name_status(str_field(status,'input'))!
	assert changes == json2.decode[[]Change](encode(field(status,'output')),strict:true)!
	for step in steps[2..4] {
		row := step.as_map()
		check_printed_counts(numstat(str_field(row,'input'))!,field(row,'output'))!
	}
	stats := str_field(steps[3].as_map(),'input')
	counts := numstat(stats)!
	last := steps[4].as_map()
	list := json2.decode[[]Change](encode(field(last,'input')),strict:true)!
	mut rows := []Change{}
	for item in list {
		// Pi's display projection defaults missing counts to zero.
		rows << item.measured(counts[item.path] or { Counts{} })
	}
	rows.sort_with_compare(sort_file)
	assert rows == json2.decode[[]Change](encode(field(last,'output')),strict:true)!
	if _ := tracked('M\x00z.ts\x00A\x00logo.png\x00R100\x00a.md\x00b.md\x00', stats) {
		assert false
	}
	for mismatch in ['0\t0\ta.md\x00', '0\t0\t\x00c.md\x00b.md\x00'] {
		if _ := tracked('R100\x00a.md\x00b.md\x00', mismatch) { assert false }
	}
	println('Git parser | five Pi outputs matched. Incomplete and mismatched live records refused.')
}
