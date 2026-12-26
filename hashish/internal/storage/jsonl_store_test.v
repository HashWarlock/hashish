module storage

import os
import rand

fn snapshot_root() !string {
	root := os.join_path(os.temp_dir(), 'hs-store-' + rand.uuid_v4())
	os.mkdir_all(os.join_path(root, 'copy'))!
	return root
}

fn expect_snapshot_denied(root string, relative string) {
	if _ := read_jsonl_store(root, relative) {
		assert false
	} else {
		assert err.msg() in [invalid_store, 'JSONL store exceeds 16 MiB']
	}
}

fn test_jsonl_store_exact_members_and_empty_main() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'copy')
	os.mkdir(os.join_path(dir, 'nested'))!
	os.write_file(os.join_path(dir, 'nested', 'main.jsonl'), 'unrelated')!
	for name in ['main.jsonl.reclaim', 'doc-00.jsonl', 'task-00.jsonl.reclaim', 'doc-+1.jsonl',
		'doc-1.jsonl.reclaim.reclaim', 'doc-1.jsonl.jsonl', 'task-.jsonl', 'task-2.jsonl.tmp',
		'Task-12.jsonl', 'doc-99.JSONL', 'notes.jsonl', 'task-二.jsonl'] {
		os.write_file(os.join_path(dir, name), 'unrelated')!
	}
	expect_snapshot_denied(root, 'copy')
	files := {
		'main.jsonl':             ''
		'doc-0.jsonl':            'raw\x00data\r\n'
		'doc-0.jsonl.reclaim':    'marker'
		'task-1.jsonl':           'unfinished'
		'task-987.jsonl.reclaim': 'marker'
	}
	for name, data in files { os.write_file(os.join_path(dir, name), data)! }
	before := os.ls(dir)!.sorted()
	assert read_jsonl_store(root, 'copy')! == files
	assert os.ls(dir)!.sorted() == before
	for name, data in files {
		assert os.read_file(os.join_path(dir, name))! == data
	}
}

fn test_jsonl_store_rejects_unsafe_paths_and_limits_depth() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'copy')
	os.write_file(os.join_path(dir, 'main.jsonl'), 'payload')!
	for path in ['', '.', '..', '/copy', dir, 'copy/', 'copy//nested', './copy', 'copy/../copy',
		'copy\x00hidden', 'copy:stream', 'copy\\nested', 'copy/main.jsonl'] {
		expect_snapshot_denied(root, path)
	}
	deep := 'a/'.repeat(62) + 'a'
	os.mkdir_all(os.join_path(root, deep, 'b'))!
	for path in [deep, deep + '/b'] { os.write_file(os.join_path(root, path, 'main.jsonl'), '')! }
	assert read_jsonl_store(root, deep)!.len == 1
	expect_snapshot_denied(root, deep + '/b')
}

fn test_jsonl_store_refuses_links_directories_and_fifos() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'copy')
	os.write_file(os.join_path(dir, 'main.jsonl'), 'data')!
	other := os.join_path(root, 'secret')
	os.write_file(other, 'private bytes')!
	file := os.join_path(dir, 'doc-4.jsonl.reclaim')
	os.mkdir(file)!
	expect_snapshot_denied(root, 'copy')
	os.rmdir(file)!
	os.link(other, file)!
	expect_snapshot_denied(root, 'copy')
	os.rm(file)!
	$if !windows {
		os.symlink(dir, os.join_path(root, 'alias'))!
		expect_snapshot_denied(root, 'alias')
		os.symlink(other, file)!
		expect_snapshot_denied(root, 'copy')
		os.rm(file)!
		os.symlink(other, os.join_path(dir, 'ignored'))!
		assert read_jsonl_store(root, 'copy')!.len == 1
		mut fifo := os.new_process(os.find_abs_path_of_executable('mkfifo')!)
		fifo.set_args([file])
		fifo.run()
		fifo.wait()
		fifo.close()
		assert fifo.code == 0
		expect_snapshot_denied(root, 'copy')
	}
	assert os.read_file(other)! == 'private bytes'
}

fn test_jsonl_store_bounds_include_main_and_reclaim() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'copy')
	main := os.join_path(dir, 'main.jsonl')
	os.write_file(main, '')!
	for i in 0 .. 255 {
		os.write_file(os.join_path(dir, 'doc-${i}.jsonl'), '')!
	}
	os.write_file(os.join_path(dir, 'ignored.jsonl'), '')!
	assert read_jsonl_store(root, 'copy')!.len == 256
	os.write_file(os.join_path(dir, 'task-1.jsonl.reclaim'), '')!
	expect_snapshot_denied(root, 'copy')
	os.rm(os.join_path(dir, 'doc-0.jsonl'))!
	half := 'x'.repeat(8 * 1024 * 1024)
	os.write_file(main, half)!
	os.write_file(os.join_path(dir, 'task-1.jsonl.reclaim'), half)!
	assert read_jsonl_store(root, 'copy')!['main.jsonl'] == half
	os.write_file(os.join_path(dir, 'doc-1.jsonl'), 'x')!
	expect_snapshot_denied(root, 'copy')
}

fn test_jsonl_store_observes_edits_between_passes() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'copy')
	os.write_file(os.join_path(dir, 'main.jsonl'), '')!
	sidecar := os.join_path(dir, 'doc-23.jsonl')
	os.write_file(sidecar, 'aaa')!
	files := read_jsonl_store(root, 'copy')!
	for edit in ['bbb', 'bb', 'aaaa'] {
		os.write_file(sidecar, edit)!
		if _ := check_store_snapshot(root, 'copy', files) {
			assert false
		}
	}
	os.write_file(sidecar, 'aaa')!
	os.rename(sidecar, os.join_path(dir, 'task-23.jsonl'))!
	if _ := check_store_snapshot(root, 'copy', files) {
		assert false
	}
}

fn test_changed_store_cannot_publish_a_commit() ! {
	root := snapshot_root()!
	defer { os.rmdir_all(root) or {} }
	main := os.join_path(root, 'copy', 'main.jsonl')
	os.write_file(main, '')!
	original := read_jsonl_store(root, 'copy')!
	os.write_file(main, 'concurrent change')!
	if _ := publish_jsonl_commit(root, 'copy', 'updated', original, original) {
		assert false
	}
	assert os.ls(root)! == ['copy']
	assert os.read_file(main)! == 'concurrent change'
}

fn test_journal_replacement_must_leave_a_readable_interrupted_store() ! {
	mut files := {
		'main.jsonl': 'main'
	}
	check_staging_space(files, store_byte_limit - 4)!
	if _ := check_staging_space(files, store_byte_limit - 3) {
		assert false
	}
	for i in 1 .. 255 {
		files['doc-${i}.jsonl'] = 'data'
	}
	// Old .reclaim files are discarded before the first new replacement.
	files['doc-1.jsonl.reclaim'] = 'x'
	check_staging_space(files, 4)!
	files.delete('doc-1.jsonl.reclaim')
	files['doc-255.jsonl'] = 'data'
	if _ := check_staging_space(files, 4) {
		assert false
	}
	check_staging_space(files, 0)!
}
