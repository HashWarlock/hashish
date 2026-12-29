module roomgit

import json2
import os
import time

struct GroupStep {
	kind     string
	added    []string
	touched  []string
	within   string
	levels   [][]Folder
	selected []Folder
	kept     []string
	folders  []Folder
	path     string
	parents  []string
	under    bool
}

struct GroupCase {
	title string
	steps []GroupStep
}

struct GroupReplay {
	revision string
	cases    []GroupCase
}

fn test_folder_decisions_from_original_pi_cases() ! {
	raw := $embed_file('testdata/pi-folders.json').to_string()
	pin := json2.decode[GroupReplay](raw)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.cases.len == 6
	mut seen := 0
	for sample in pin.cases {
		mut index := FolderCandidates{}
		for step in sample.steps {
			seen++
			mut rows := step.added.map(Change{ path: it, status: 'added' })
			for path in step.touched { rows << Change{ path: path, status: 'modified' } }
			mut selected := map[string]int{}
			for folder in step.selected { selected[folder.path] = folder.files }
			match step.kind {
				'candidates' {
					index = folder_candidates(rows, step.within)!
					assert index.levels.len == step.levels.len, sample.title
					for depth, want in step.levels {
						actual := index.levels[depth].map(Folder{it, index.counts[it]})
						assert actual == want, sample.title
					}
				}
				'grouped' {
					assert rows.filter(!under(it.path, selected)).map(it.path) == step.kept, sample.title
					assert group_entries(selected) == step.folders, sample.title
				}
				'innermost' {
					mut resolved := map[string]int{}
					for path, count in selected {
						assert index.counts[path] == count
						resolved[index.innermost(path)] = count
					}
					assert group_entries(resolved) == step.folders, sample.title
				}
				'under' {
					for path in step.parents { selected[path] = 1 }
					assert under(step.path, selected) == step.under, sample.title
				}
				else { return error('Unknown Git folder observation') }
			}
		}
	}
	assert seen == 9
	println('Git review | 6 original Pi folder cases, 9 matching observations')
}

fn test_review_depth_is_relative_and_bounded_before_indexing() ! {
	mut files := []Change{}
	for n in 0 .. 100 {
		files << Change{ path: 'a/b/c/file-${n}', status: 'added' }
	}
	files << Change{ path: 'a/b/README', status: 'modified' }
	index := folder_candidates(files, 'a')!
	assert index.levels == [[], ['a/b/c']]
	assert group_entries({'z': 101, 'a': 100}) == [Folder{'a', 100}, Folder{'z', 101}]
	for depth in [63, 64, 65] {
		prefix := 'x/'.repeat(depth)
		rows := files[..100].map(Change{ path: prefix + it.path.all_after_last('/'), status: 'added' })
		if value := folder_candidates(rows, '') {
			assert depth == 63
			assert value.levels.len == 63
			assert value.innermost('x') == prefix.trim_right('/')
		} else {
			assert depth > 63
		}
	}
	println('Git review | empty first level, sorted folders and 63/64/65 directory boundaries passed')
}

fn test_review_folder_grouping_samples() ! {
	if os.getenv('VROOM_GIT_BENCH') != '1' { return }
	mut rows := []Change{}
	for batch in 0 .. 20 {
		for i in 0 .. 100 {
			rows << Change{ path: 'billing/batch-${batch}/out/${i}.json', status: 'added' }
		}
		rows << Change{ path: 'billing/notes/${batch}.md', status: 'modified' }
	}
	mut samples := []i64{}
	for trial in 0 .. 110 {
		timer := time.new_stopwatch()
		index := folder_candidates(rows, 'billing')!
		mut selected := map[string]int{}
		for path in index.levels[0] {
			selected[index.innermost(path)] = index.counts[path]
		}
		folders := group_entries(selected)
		kept := rows.filter(!under(it.path, selected))
		elapsed := timer.elapsed().nanoseconds()
		assert folders.len == 20 && folders.all(it.files == 100 && it.path.ends_with('/out'))
		assert kept.len == 20 && kept.all(it.status == 'modified')
		if trial >= 10 { samples << elapsed }
	}
	println('Folder samples ns ${samples}')
}
