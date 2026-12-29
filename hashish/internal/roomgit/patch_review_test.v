module roomgit

import json2

struct PatchSample {
	text string
	notes []string
	rows []string
	before []string
	after []string
}

struct AnchorSample {
	side string
	line int
	quote []string
	positions []int
	replies [][]string
}

struct PatchReplay {
	revision string
	tests []string
	patches []PatchSample
	file string
	placements []AnchorSample
}

fn test_parse_patch_and_relocate_review_threads_on_their_own_side() ! {
	f := json2.decode[PatchReplay]($embed_file('@VMODROOT/hashish/internal/roomgit/testdata/pi-patch-review.json').to_string(),strict:true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.tests.len == 10 && f.patches.len == 9 && f.placements.len == 60
	for item in f.patches {
		v := Patch{text:item.text}.review()!
		assert v.before == item.before && v.after == item.after
		assert v.notes.map([it.kind,it.source,it.target,it.mode].join('|')) == item.notes
		mut shown := []string{}
		for r in v.rows {
			shown << [r.kind,r.change,r.old.str(),r.new.str(),r.old_index.str(),r.new_index.str(),
				r.old_start.str(),r.new_start.str(),int(r.no_newline).str(),r.text].join('|')
		}
		assert shown == item.rows
	}
	p := Patch{text:f.file}.review()!
	for a in f.placements {
		threads := p.threads([ReviewComment{'a','',a.side,a.line,a.quote},
			ReviewComment{'b','','new',1,['alpha']},ReviewComment{id:'c',parent:'a'},
			ReviewComment{id:'d',parent:'b'},ReviewComment{id:'e',parent:'a'}])!
		assert threads.map(it.row) == a.positions
		assert threads.map(it.replies) == a.replies
	}
}

fn test_incomplete_or_conflicting_review_inputs_do_not_attach() ! {
	for sample in [Patch{cut:true},Patch{text:'@@ -a +3 @@'},Patch{text:'@@ -1 +2 @@\nbad'}] {
		if _ := sample.review() { assert false }
	}
	review := Patch{text:'@@ -1 +1 @@\n a\n a\n a\n b\n'}.review()!
	ok := ReviewComment{'one','','new',7,['a','a','b']}
	assert review.threads([ok])![0].row == 4
	if _ := review.threads([ok,ok]) { assert false }
	if _ := review.threads([ReviewComment{...ok,side:'both'}]) { assert false }
}
