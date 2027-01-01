module roomfiles

import hashish.internal.contracts
import hashish.internal.model { parse_json, sha, str_field }
import json2
import os
import rand
import time

fn lookup_fixture() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomfiles/pi-lookup.json').to_string()
	f := parse_json(raw)!.as_map()
	assert str_field(f, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut counts := []int{}
	for suite in f['suites']!.as_array() {
		counts << suite.as_map()['names']!.as_array().len
	}
	assert counts == [8, 11, 9]
	assert f['limits']!.as_array().map(it.int()) == [20000, 2000, 20, 5000, 2000, 20, 40]
	return f
}

fn test_labels_prepared_and_top_twenty() ! {
	f := lookup_fixture()!
	assert f['scores']!.as_array().len == 83
	for item in f['scores']!.as_array() {
		r := item.as_map()
		query := str_field(r, 'query')
		label := str_field(r, 'label')
		assert mention_score(query, label)! == r['score']!.int(), '${query} in ${label}'
		assert mention_query(query)!.rank(prepare_label(label)!) == r['score']!.int()
	}
	assert f['groups']!.as_array().len == 2
	for g in f['groups']!.as_array() {
		r := g.as_map()
		mut rows := []MentionRank{}
		for item in r['input']!.as_array() {
			entry := item.as_map()
			rows << MentionRank{str_field(entry, 'label'), entry['score']!.int()}
		}
		assert top_mentions(rows)! == r['order']!.as_array().map(it.int())
	}
	assert top_mentions([MentionRank{'a', 3}, MentionRank{'a', 3}])! == [0, 1]
	if _ := mention_score([u8(0xff)].bytestr(), 'x') {
		assert false
	}
}

struct LookupAccess {
mut:
	checks  int
	rotate  int
	deny    string
	outside bool
}

fn lookup_root() !string {
	root := os.join_path(os.temp_dir(), 'hs-lookup-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	os.mkdir(os.join_path(root, 'review'))!
	return root
}

fn lookup_host(root string, mut access LookupAccess) !Workspace {
	scope := Scope{
		root:      root
		room:      rand.uuid_v4()
		product:   'billing'
		principal: sha('reader')
		provider:  'demo'
		model_id:  'review'
		mounts:    {
			'build': root
		}
	}
	return open(scope, fn [mut access] (r Request) Grant {
		access.checks++
		return Grant{
			generation: if access.rotate > 0 && access.checks >= access.rotate { 2 } else { 1 }
			expires_ms: time.now().unix_milli() + 60000
			member:     r.machine == 'build' && r.action == 'list' && r.path != access.deny
			read:       true
			folders:    if access.outside { ['/review', '/outside'] } else { ['/review'] }
			tools:      'build'
		}
	}, fn (provider string, id string, value json2.Any) !json2.Any {
		return error('Lookup cannot use a model')
	})!
}

fn check_matches(actual FileMatches, row map[string]json2.Any, restricted bool) ! {
	id := str_field(row, 'id')
	assert actual.partial == row['partial']!.bool(), id
	mut i := 0
	for entry in row['matches']!.as_array() {
		item := entry.as_map()
		path := str_field(item, 'path')
		if restricted && !path.split('/').all(component(it)) { continue }
		assert i < actual.entries.len, '${id} missing ${path}'
		hit := actual.entries[i]
		assert hit.path == path, id
		assert hit.kind == str_field(item, 'kind'), id
		assert hit.placed == str_field(item, 'placed'), id
		if 'score' in item {
			assert hit.score == item['score']!.int(), id
		}
		i++
	}
	assert actual.entries.len == i, id
}

// Compare the reference order before path policy, then check the public
// result. Reserved names in the synthetic fixture never become files.
fn test_pinned_search_and_completion() ! {
	fixtures := lookup_fixture()!['lookups']!.as_array()
	assert fixtures.len == 18
	for item in fixtures {
		row := item.as_map()
		id := str_field(row, 'id')
		query := str_field(row, 'query')
		completion := row['completion']!.bool()
		only := row['folders']!.bool()
		mut rank := file_ranking(query, completion, only)!
		mut rows := []Entry{}
		mut links := []FileIndexLink{}
		for value in row['input']!.as_array() {
			entry := value.as_map()
			name := str_field(entry, 'path')
			kind := str_field(entry, 'kind')
			if kind == 'symlink' {
				links << FileIndexLink{name, str_field(entry, 'target'), str_field(entry, 'target_kind')}
				continue
			}
			rows << Entry{ path: name, folder: kind == 'directory' }
			if 'node_modules' !in name.split('/') { rank.offer(name, kind == 'directory')! }
		}
		if links.len == 0 {
			check_matches(rank.finish(row['partial']!.bool())!, row, false)!
		}
		root := lookup_root()!
		defer { os.rmdir_all(root) or {} }
		mut access := &LookupAccess{ outside: id == 'complete-6' }
		host := lookup_host(root, mut access)!
		if id == 'search-6' {
			os.mkdir(os.join_path(root, 'review', 'src'))!
			os.write_file(os.join_path(root, 'review', 'src', 'a.ts'), '')!
		}
		w := host.with_file_index(fn [id, rows, links, completion] (req FileIndexRequest) !FileIndexResult {
			assert req.scope.path == '/review' && req.scope.machine == 'build'
			assert req.completion == completion
			assert req.max_entries == if completion { 5000 } else { 20000 }
			assert req.timeout_ms == 2000
			assert req.exclude == if completion { []string{} } else { ['node_modules'] }
			if id == 'search-6' { return FileIndexResult{ unsupported: true } }
			return FileIndexResult{ entries: rows, links: links, truncated: id == 'search-5' }
		})
		answer := if completion {
			w.complete('build', '/review', query)!
		} else {
			w.search('build', '/review', query, folders_only: only)!
		}
		check_matches(answer, row, true)!
	}
}

fn test_native_lookup_mount_boundaries_and_generation_changes() ! {
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	review := os.join_path(root, 'review')
	for name in ['src', 'node_modules', '.git'] {
		os.mkdir(os.join_path(review, name))!
		os.write_file(os.join_path(review, name, 'plan.md'), '')!
	}
	for name in ['.env', '.env.local', 'review.key', 'plan', '.plan'] {
		os.write_file(os.join_path(review, name), '')!
	}
	$if !windows {
		os.symlink(root, os.join_path(review, 'parent'))!
		os.symlink(os.join_path(review, 'plan'), os.join_path(review, 'linked'))!
		result := os.exec(['mkfifo', os.join_path(review, 'pipe')])
		assert result.exit_code == 0
	}
	mut access := &LookupAccess{}
	w := lookup_host(root, mut access)!
	assert w.search('build', '/review', 'plan')!.entries.map(it.path) == ['plan', 'src/plan.md',
		'.plan']
	assert w.complete('build', '/review', '')!.entries.map(it.path) == ['node_modules', 'src',
		'plan', '.plan']
	assert w.complete('build', '/review', '', folders_only: true)!.entries.map(it.path) == [
		'node_modules',
		'src',
	]
	assert w.search('build', '/review', '', folders_only: true)!.entries.map(it.path) == ['src']
	for bad in ['/', '/review/../src', '/private', '/review/.git', '/review/parent'] {
		if _ := w.complete('build', bad, '') {
			assert false, bad
		}
	}
	if _ := w.search('other', '/review', '') {
		assert false
	}
	if _ := w.search('build', '/review', 'a'.repeat(201)) {
		assert false
	}
	for name in ['src/a', 'a\\b', 'a'.repeat(256)] {
		if _ := w.complete('build', '/review', name) {
			assert false
		}
	}
	access.deny = '/review/src/plan.md'
	if _ := w.search('build', '/review', 'plan') {
		assert false
	}
	access.deny = ''
	for at in [2, 3, 4, 6] {
		access.checks = 0
		access.rotate = at
		if _ := w.complete('build', '/review', '') {
			assert false
		}
	}
}

fn test_index_links_bounds_scope_and_protocol() ! {
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	mut access := &LookupAccess{}
	host := lookup_host(root, mut access)!
	mut links := []FileIndexLink{}
	for i in 0 .. 40 {
		links << FileIndexLink{'a${i:02}', if i == 5 { '/outside' } else { '' }, 'directory'}
	}
	links << FileIndexLink{'z', '/review/target', 'directory'}
	w := host.with_file_index(fn [links] (req FileIndexRequest) !FileIndexResult {
		return FileIndexResult{ links: links }
	})
	assert w.complete('build', '/review', '')!.entries.len == 0
	assert w.complete('build', '/review', 'z')!.entries[0].placed == '/review/target'
	access.outside = true
	assert w.complete('build', '/review', '')!.entries.map(it.placed) == ['/outside']
	if _ := w.search('build', '/review', '') {
		assert false
	}
	access.outside = false
	for bad in [
		FileIndexResult{ entries: [Entry{ path: '../leak' }] },
		FileIndexResult{ entries: [Entry{ path: 'a' }, Entry{ path: 'a' }] },
		FileIndexResult{ entries: [Entry{ path: 'a' }], unsupported: true },
		FileIndexResult{ unsupported: true, truncated: true },
		FileIndexResult{ entries: []Entry{len: 20001} },
	] {
		client := host.with_file_index(fn [bad] (req FileIndexRequest) !FileIndexResult {
			return bad
		})
		if _ := client.search('build', '/review', '') {
			assert false
		}
	}
	denied := host.with_file_index(fn (req FileIndexRequest) !FileIndexResult {
		return error('denied')
	})
	if _ := denied.search('build', '/review', '') {
		assert false
	}
	if _ := denied.complete('build', '/review', '') {
		assert false
	}
	// A rejected host must not silently fall through to the mount.
	if _ := host.search('build', '/review', '', cancelled: fn () bool { return true }) {
		assert false
	}
}

fn lookup_bound(id string) !map[string]json2.Any {
	bounds := lookup_fixture()!['bounds']!.as_array()
	assert bounds.len == 9
	for item in bounds {
		if str_field(item.as_map(), 'id') == id { return item.as_map() }
	}
	return error('missing boundary')
}

fn check_cut(id string, result FileMatches) ! {
	b := lookup_bound(id)!
	assert result.partial == b['partial']!.bool(), id
	if 'count' in b {
		assert result.entries.len == b['count']!.int(), id
	}
}

fn test_exact_limits_skips_and_partial_results() ! {
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	mut access := &LookupAccess{}
	host := lookup_host(root, mut access)!
	for i in 0 .. 7 {
		os.write_file(os.join_path(root, 'review', '.env.${i}'), '')!
	}
	// A tiny native page exercises the same pre-filter counter, without
	// creating 20,000 files per platform in the default test run.
	lease := host.acquire('build', '/review', 'list')!
	reader := host.lookup_reader(lease)!
	defer { reader.stop() }
	for limit in [6, 7] {
		page := reader.read('/review', false, true, limit, not_cancelled)!
		assert page.scanned == limit
		assert page.truncated == (limit == 6)
		assert page.rows.len == 0
	}
	for id in ['search-7', 'search-8', 'search-10', 'search-11', 'complete-2', 'complete-3'] {
		w := host.with_file_index(fn [id] (req FileIndexRequest) !FileIndexResult {
			mut rows := []Entry{}
			if id == 'search-7' {
				rows << Entry{ path: 'src', folder: true }
			} else if id != 'search-11' {
				for i in 0 .. req.max_entries {
					name := if id == 'search-8' { 'node_modules/x${i}' } else { 'f${i}' }
					rows << Entry{ path: name }
				}
			}
			return FileIndexResult{ entries: rows, truncated: id != 'complete-3' }
		})
		result := if id.starts_with('search') {
			w.search('build', '/review', if id == 'search-7' { 'src' } else { 'f1' })!
		} else {
			w.complete('build', '/review', 'f1')!
		}
		check_cut(id, result)!
	}
	assert contracts.lookup_remaining(true, 5000) == 0
	assert contracts.lookup_remaining(false, 20000) == 0
	assert contracts.lookup_state(true, false, 2000, 1) == 2
	assert contracts.lookup_state(true, true, 2000, 0) == 0
}

fn test_cancel_stalled_host_and_retire_late_reads() ! {
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	mut access := &LookupAccess{}
	host := lookup_host(root, mut access)!
	gate := chan bool{cap: 8}
	opened := chan bool{cap: 8}
	w := host.with_file_index(fn [gate, opened] (req FileIndexRequest) !FileIndexResult {
		opened <- true
		if !(<-gate) { return error('closed') }
		return FileIndexResult{ entries: [Entry{ path: 'late' }] }
	})
	assert lookup_bound('search-9')!['cancelled']!.bool()
	for i in 0 .. 8 {
		watch := time.new_stopwatch()
		if _ := w.search('build', '/review', '',
			cancelled: fn [opened] () bool {
				return opened.len > 0
			}
		) {
			assert false
		}
		assert watch.elapsed() < time.second
		started := <-opened
		assert started
	}
	// Eight stalled workers occupy the handle, including across copies.
	if _ := host.search('build', '/review', '') {
		assert false
	}
	for _ in 0 .. 8 { gate <- false }
	wait_for_return(w)!
	for completion in [true, false] {
		watch := time.new_stopwatch()
		result := if completion {
			w.complete('build', '/review', '')!
		} else {
			w.search('build', '/review', '')!
		}
		ms := watch.elapsed().milliseconds()
		assert ms >= 1990 && ms < 3000, ms.str()
		if completion {
			check_cut('complete-7', result)!
			check_cut('complete-9', result)!
		} else {
			check_cut('search-11', result)!
		}
		started := <-opened
		assert started
		gate <- true
		wait_for_return(w)!
	}
	assert host.search('build', '/review', '')!.entries.len == 0
}

fn wait_for_return(w Workspace) ! {
	watch := time.new_stopwatch()
	for w.lookups.len > 0 {
		if watch.elapsed() >= time.second { return error('worker slot not returned') }
		time.sleep(time.millisecond)
	}
}

fn timing_report(samples []i64) string {
	mut ns := samples.clone()
	ns.sort()
	return json2.encode({
		'warmup':  json2.Any(10)
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ns[49]
		'p95Ns':   ns[94]
		'p99Ns':   ns[98]
	})
}

fn test_lookup_benchmark() ! {
	if os.getenv('HASHISH_WORKSPACE_LOOKUP_BENCH') != '1' { return }
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	mut access := &LookupAccess{}
	w := lookup_host(root, mut access)!
	for i in 0 .. 10 {
		dir := os.join_path(root, 'review', 'notes${i}')
		os.mkdir(dir)!
		for j in 0 .. 20 {
			os.write_file(os.join_path(dir, 'release${j}.md'), '')!
		}
	}
	mut searches := []i64{}
	mut completions := []i64{}
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		response := w.search('build', '/review', 'release')!
		a := timer.elapsed().nanoseconds()
		assert response.entries.len == 20 && !response.partial
		timer.restart()
		step := w.complete('build', '/review/notes0', 'rel')!
		b := timer.elapsed().nanoseconds()
		assert step.entries.len == 20 && !step.partial
		if i >= 10 {
			searches << a
			completions << b
		}
	}
	println('lookup-search ' + timing_report(searches))
	println('lookup-complete ' + timing_report(completions))
}

fn test_native_pages_retain_completed_batches_but_cancel_without_results() ! {
	root := lookup_root()!
	defer { os.rmdir_all(root) or {} }
	for i in 0 .. 1003 {
		os.write_file(os.join_path(root, 'review', 'f${i}'), '')!
	}
	mut access := &LookupAccess{}
	w := lookup_host(root, mut access)!
	reader := w.lookup_reader(w.acquire('build', '/review', 'list')!)!
	defer { reader.stop() }
	for max in [1000, 1003] {
		batch := reader.read('/review', false, false, max, not_cancelled)!
		assert batch.rows.len == max && batch.scanned == max
		assert batch.truncated == (max == 1000)
		mut seen := map[string]bool{}
		for entry in batch.rows {
			assert entry.path !in seen && entry.path.starts_with('f')
			seen[entry.path] = true
		}
	}
	// A slow second batch. The preceding one contained a folder and
	// 999 filtered entries. Neither duplicates nor late names may leak.
	for cancel in [false, true] {
		stalled := LookupReader{ timer: time.new_stopwatch() }
		mut count := LookupCounter{}
		for i in 1 .. 1001 {
			count.scanned = i
			count.record(if i == 2 { 'src' } else { '' }, true, stalled.responses)
		}
		assert stalled.responses.len == 1
		if cancel {
			if _ := stalled.read('/review', false, false, 20000, fn [stalled] () bool {
				return stalled.responses.len == 0
			}) {
				assert false
			}
			continue
		}
		answer := stalled.read('/review', false, false, 20000, not_cancelled)!
		assert answer.scanned == 1000 && answer.truncated
		mut rank := file_ranking('src', false, false)!
		for entry in answer.rows { rank.offer(entry.path, entry.folder)! }
		found := rank.finish(answer.truncated)!
		check_cut('search-7', found)!
		assert found.entries[0].path == 'src'
	}
}
