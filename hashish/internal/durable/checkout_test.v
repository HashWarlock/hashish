module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, sha, str_field }
import hashish.internal.roomfs
import json2
import os
import rand
import time

fn checkout_put(root string, id string, revision int, path string, content string) ! {
	apply(root, 'shop', 'mapper@' + sha('tester'), {
		'action':    json2.Any('put_file')
		'id':        id
		'requestId': rand.uuid_v4()
		'revision':  revision
		'path':      path
		'content':   content
	})!
}

fn checkout_fixture(root string, count int) !(string, map[string]string) {
	id := rand.uuid_v4()
	apply(root, 'shop', 'mapper@' + sha('tester'), {
		'action':    json2.Any('create')
		'id':        id
		'requestId': rand.uuid_v4()
		'revision':  0
		'title':     'Checkout'
	})!
	mut expected := map[string]string{}
	for i in 0 .. count {
		path := roomfs.stages[i % roomfs.stages.len] + '/file-${i}.md'
		content := path + '\n' + 'x'.repeat(4095 - path.len)
		checkout_put(root, id, i + 1, path, content)!
		expected[path] = content
	}
	return id, expected
}

fn test_checkout_uses_the_listed_revision_and_only_its_complete_file_set() ! {
	root := os.join_path(os.temp_dir(), 'hs-checkout-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id, expected := checkout_fixture(root, 3)!
	assert checkout_files(root, 'shop', id, 1, [])!.len == 0
	listing := files(root, 'shop', id, 0)!.as_map()
	point := field(listing, 'revision').int()
	paths := field(listing, 'files').as_array().map(str_field(it.as_map(), 'path'))
	assert point == 4 && paths.len == 3
	assert checkout_files(root, 'shop', id, point, paths)! == expected
	checkout_put(root, id, point, paths[0], 'Updated')!
	checkout_put(root, id, point + 1, 'retire/record.md', 'Added')!
	assert checkout_files(root, 'shop', id, point, paths)! == expected
	changed := checkout_files(root, 'shop', id, point + 1, paths)!
	assert changed[paths[0]] == 'Updated' && changed[paths[1]] == expected[paths[1]]
	for revision in [-1, 0, point + 2, point + 3] {
		if _ := checkout_files(root, 'shop', id, revision, paths) {
			assert false, 'Accepted unpinned, incomplete or future checkout'
		}
	}
	for invalid in [paths[..2], [paths[0], paths[0], paths[2]], [paths[0], paths[1], 'build/other.md'],
		[paths[0], paths[1], '../escape.md'], []string{len: 65, init: paths[0]}] {
		if _ := checkout_files(root, 'shop', id, point, invalid) {
			assert false, 'Accepted an incorrect file set'
		}
	}
	if _ := checkout_files(root, 'other', id, point, paths) {
		assert false, 'Accepted another product'
	}
}

fn test_checkout_rejects_one_corrupt_or_missing_body_without_losing_older_revisions() ! {
	root := os.join_path(os.temp_dir(), 'hs-checkout-integrity-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id, expected := checkout_fixture(root, 3)!
	paths := expected.keys()
	key := file_key(paths.last())
	base := chord.select_at(root, 'shop', id, 4, ['summary'])!
	mut summary := checked_summary(base, 'shop')!
	summary['revision'] = 5
	// The bytes still match the expected size. Only the digest has changed.
	chord.commit(root, 'shop', id, 4, rand.uuid_v4(), sha('corrupt'), {
		'summary': json2.Any(summary)
		key:       'y'.repeat(4096)
	}, [])!
	summary['revision'] = 6
	chord.commit(root, 'shop', id, 5, rand.uuid_v4(), sha('missing'), {
		'summary': json2.Any(summary)
	}, [key])!
	for point in [5, 6] {
		if _ := checkout_files(root, 'shop', id, point, paths) {
			assert false, 'Checkout returned incomplete or inconsistent contents'
		}
	}
	assert checkout_files(root, 'shop', id, 4, paths)! == expected
}

// The original checkout loop, retained here only as a measurement baseline.
fn individual_files(root string, id string, revision int, paths []string) !map[string]string {
	mut contents := map[string]string{}
	for path in paths {
		row := file(root, 'shop', id, path, revision)!
		contents[path] = str_field(row.as_map(), 'content')
	}
	return contents
}

fn checkout_timings(samples []i64) json2.Any {
	mut sorted := samples.clone()
	sorted.sort()
	mut total := i64(0)
	for ns in samples { total += ns }
	n := samples.len
	return {
		'totalNs': json2.Any(total)
		'p50Ns':   sorted[(n * 50 + 99) / 100 - 1]
		'p95Ns':   sorted[(n * 95 + 99) / 100 - 1]
		'p99Ns':   sorted[(n * 99 + 99) / 100 - 1]
		'ns':      samples.map(json2.Any(it))
	}
}

// Time the contents read after the listing and before OS publication.
// Alternate the two implementations and check all bytes after each sample.
fn test_checkout_read_benchmark() ! {
	if os.getenv('HASHISH_CHECKOUT_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'hs-checkout-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id, expected := checkout_fixture(root, 64)!
	listing := files(root, 'shop', id, 0)!.as_map()
	point := field(listing, 'revision').int()
	paths := field(listing, 'files').as_array().map(str_field(it.as_map(), 'path'))
	assert point == 65 && paths.len == 64
	checkout_put(root, id, point, paths[0], 'Newer revision')!
	mut individual := []i64{}
	mut bulk := []i64{}
	warmup := 5
	rounds := 50
	mut timer := time.new_stopwatch()
	for i in 0 .. warmup + rounds {
		for method in 0 .. 2 {
			single := (i + method) % 2 == 0
			timer.restart()
			contents := if single {
				individual_files(root, id, point, paths)!
			} else {
				checkout_files(root, 'shop', id, point, paths)!
			}
			ns := timer.elapsed().nanoseconds()
			assert contents == expected
			if i < warmup { continue }
			if single { individual << ns } else { bulk << ns }
		}
	}
	println(encode(json2.Any({
		'os':            json2.Any(@OS)
		'arch':          @PLATFORM
		'compilerVHash': @VCURRENTHASH
		'cc':            @CCOMPILER
		'files':         paths.len
		'bytesPerFile':  4096
		'revision':      point
		'head':          point + 1
		'warmup':        warmup
		'rounds':        rounds
		'individual':    checkout_timings(individual)
		'bulk':          checkout_timings(bulk)
	})))
}
