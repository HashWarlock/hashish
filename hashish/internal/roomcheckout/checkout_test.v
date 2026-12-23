module roomcheckout

import hashish.internal.model { parse_json, render, sha, strings_any }
import hashish.internal.roomfs
import json2
import os
import rand

const room = '7a6be73e-4951-4b9e-bb40-b831ca612075'

fn sample_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-checkout-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn fixture(revision int, contents map[string]string) map[string]json2.Any {
	mut entries := []json2.Any{}
	for path, text in contents {
		entries << json2.Any({
			'path':     json2.Any(path)
			'revision': json2.Any(1)
			'bytes':    json2.Any(text.len)
			'digest':   json2.Any(sha(text))
		})
	}
	return {
		'product':     json2.Any('dispatch')
		'id':          json2.Any(room)
		'revision':    json2.Any(revision)
		'archived':    json2.Any(false)
		'directories': json2.Any(strings_any(roomfs.stages))
		'files':       json2.Any(entries)
	}
}

fn denied(root string, manifest map[string]json2.Any, contents map[string]string) {
	if _ := materialize(root, manifest, contents) {
		assert false, 'Unsafe checkout succeeded'
	}
}

fn test_checkout_files_and_revision_history_are_exact_and_idempotent() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	files := {
		'plan/intent.md':    '# Expédition 🚚\r\n\tTomorrow\n'
		'build/input.json':  ' { "zones" : 2 }\n'
		'operate/notes.txt': 'No trailing newline'
	}
	manifest := fixture(3, files)
	version := materialize(root, manifest, files)!
	assert version == '.hashstack/vrooms/dispatch/' + room + '/r3'
	assert os.read_file(os.join_path(root, '.hashstack', '.gitignore'))! == '*\n'
	dest := os.join_path(root, version)
	assert os.ls(dest)!.len == 9
	for stage in roomfs.stages {
		assert os.is_dir(os.join_path(dest, stage))
	}
	for name, expected in files {
		path := os.join_path(dest, name)
		assert os.read_file(path)! == expected
		$if !windows {
			assert os.lstat(path)!.mode & 0o777 == 0o600
			assert os.lstat(os.dir(path))!.mode & 0o777 == 0o700
		}
	}
	meta := os.read_file(os.join_path(dest, 'vroom.json'))!
	assert meta == render(json2.Any(manifest), .canonical) + '\n'
	assert !meta.contains('Tomorrow')
	// A round trip through JSON may reorder keys and change numeric widths.
	assert materialize(root, parse_json(meta)!.as_map(), files)! == version
	mut archived := fixture(4, {})
	archived['archived'] = true
	next := materialize(root, archived, {})!
	assert next.ends_with('/r4') && next != version
	for stage in roomfs.stages {
		assert os.ls(os.join_path(root, next, stage))!.len == 0
	}
	assert materialize(root, manifest, files)! == version
	assert os.ls(os.dir(dest))!.len == 2
}

fn test_checkout_refuses_malformed_inputs_before_any_writes() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	files := {
		'plan/file.txt': 'é'
	}
	manifest := fixture(2, files)
	denied(root, manifest, {})
	denied(root, manifest, {
		'plan/file.txt': 'xx'
	})
	denied(root, manifest, {
		'plan/other.txt': 'é'
	})
	denied(root, manifest, {
		'plan/file.txt':  'é'
		'plan/other.txt': 'extra'
	})
	edits := [
		{
			'product': json2.Any('../outside')
		},
		{
			'id': json2.Any('room/../../escape')
		},
		{
			'revision': json2.Any(0)
		},
		{
			'revision': json2.Any(2147483648)
		},
		{
			'archived': json2.Any('false')
		},
		{
			'comment': json2.Any('unexpected')
		},
		{
			'files': json2.Any('files')
		},
		{
			'directories': json2.Any(strings_any(['plan', '../design']))
		},
	]
	for edit in edits {
		mut invalid := fixture(2, files)
		for key, val in edit { invalid[key] = val }
		denied(root, invalid, files)
	}
	for path in ['../file.md', 'plan/../file.md', 'design/dir/file.txt', 'plan/a\\b.md', 'plan/com1.txt',
		'plan/a:b.md', 'plan/report.md.', 'plan/.gitignore', 'plan/mixedCase.md', 'new/file.txt',
		'vroom.json', 'plan/run.sh', 'plan/a\x00.md'] {
		bad := {
			path: 'some text'
		}
		denied(root, fixture(1, bad), bad)
	}
	for text in ['', '\t \n', 'a'.repeat(4097), '\x80', 'a\x00b', 'a\x1bb'] {
		bad := {
			'plan/file.txt': text
		}
		denied(root, fixture(1, bad), bad)
	}
	malformed := {
		'build/config.json': '[bad'
	}
	denied(root, fixture(1, malformed), malformed)
	original := manifest['files']!.as_array()[0]
	for modification in [{
		'bytes': json2.Any(1)
	}, {
		'revision': json2.Any(3)
	}, {
		'digest': json2.Any(sha('other'))
	}, {
		'extra': json2.Any('not metadata')
	}] {
		mut changed := original.as_map().clone()
		for key, value in modification { changed[key] = value }
		mut invalid := fixture(2, files)
		invalid['files'] = [json2.Any(changed)]
		denied(root, invalid, files)
	}
	mut duplicates := manifest.clone()
	duplicates['files'] = [original, original]
	denied(root, duplicates, {
		'plan/file.txt':  'é'
		'plan/other.txt': 'é'
	})
	mut many := map[string]string{}
	for i in 0 .. 65 { many['design/note-' + i.str() + '.md'] = 'text' }
	denied(root, fixture(1, many), many)
	assert os.ls(root)!.len == 0
}

fn test_checkout_preserves_edited_incomplete_and_foreign_snapshots() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	files := {
		'verify/test.txt': 'source'
	}
	manifest := fixture(2, files)
	relative := materialize(root, manifest, files)!
	path := os.join_path(root, relative)
	other := {
		'verify/test.txt': 'change'
	}
	denied(root, fixture(2, other), other)
	file := os.join_path(path, 'verify', 'test.txt')
	assert os.read_file(file)! == 'source'
	os.write_file(file, 'edited')!
	denied(root, manifest, files)
	assert os.read_file(file)! == 'edited'
	os.write_file(file, 'source')!
	local_note := os.join_path(path, 'plan', 'unsaved.txt')
	os.write_file(local_note, 'keep this')!
	denied(root, manifest, files)
	assert os.read_file(local_note)! == 'keep this'
	os.rm(local_note)!
	os.rmdir(os.join_path(path, 'respond'))!
	denied(root, manifest, files)
	assert !os.exists(os.join_path(path, 'respond'))
	empty := os.join_path(os.dir(path), 'r3')
	os.mkdir(empty, mode: 0o700)!
	denied(root, fixture(3, files), files)
	assert os.ls(empty)!.len == 0
}

fn test_checkout_rejects_aliases_and_unsafe_parents() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	files := {
		'plan/overview.md': 'original'
	}
	manifest := fixture(2, files)
	relative := materialize(root, manifest, files)!
	path := os.join_path(root, relative)
	file := os.join_path(path, 'plan', 'overview.md')
	alias := os.join_path(root, 'also.md')
	os.link(file, alias)!
	denied(root, manifest, files)
	assert os.read_file(alias)! == 'original'
	os.rm(alias)!
	$if !windows {
		os.rename(file, alias)!
		os.symlink(alias, file)!
		denied(root, manifest, files)
		assert os.read_file(alias)! == 'original'
		os.rm(file)!
		os.rename(alias, file)!
		parent := os.dir(path)
		unrelated := os.join_path(root, 'outside')
		os.mkdir(unrelated, mode: 0o700)!
		os.symlink(unrelated, os.join_path(parent, 'r3'))!
		denied(root, fixture(3, files), files)
		os.symlink(os.join_path(root, 'missing'), os.join_path(parent, 'r4'))!
		denied(root, fixture(4, files), files)
		os.chmod(parent, 0o777)!
		denied(root, fixture(5, files), files)
		os.chmod(parent, 0o700)!
		os.symlink(unrelated, os.join_path(root, '.hashstack', 'vrooms', 'another'))!
		mut another := manifest.clone()
		another['product'] = 'another'
		denied(root, another, files)
		assert os.ls(unrelated)!.len == 0
	}
}

fn test_checkout_refuses_disabled_ignore_rules_and_escapes_device_products() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	stack := os.join_path(root, '.hashstack')
	os.mkdir(stack, mode: 0o700)!
	rules := os.join_path(stack, '.gitignore')
	os.write_file(rules, '*\n!vrooms/\n')!
	mut manifest := fixture(1, {})
	manifest['product'] = 'con'
	denied(root, manifest, {})
	assert os.read_file(rules)! == '*\n!vrooms/\n'
	assert !os.exists(os.join_path(stack, 'vrooms'))
	os.write_file(rules, '*\r\n')!
	$if !windows {
		os.chmod(rules, 0o600)!
	}
	assert materialize(root, manifest, {})! == '.hashstack/vrooms/_con/' + room + '/r1'
}

fn test_checkout_rejects_foreign_metadata_and_existing_file_targets() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	manifest := fixture(1, {})
	revision := materialize(root, manifest, {})!
	target := os.join_path(root, revision)
	metadata := os.join_path(target, 'vroom.json')
	os.write_file(metadata, '{"unrelated":true}')!
	denied(root, manifest, {})
	assert os.read_file(metadata)! == '{"unrelated":true}'
	alias := os.join_path(os.dir(target), 'r2')
	os.write_file(alias, 'existing file')!
	denied(root, fixture(2, {}), {})
	assert os.read_file(alias)! == 'existing file'
}

fn concurrent_checkout(root string, contents map[string]string) string {
	return materialize(root, fixture(2, contents), contents) or { '' }
}

fn test_checkout_concurrent_publication_converges_without_staging_files() ! {
	root := sample_root()!
	defer { os.rmdir_all(root) or {} }
	initial := materialize(root, fixture(1, {}), {})!
	mut files := map[string]string{}
	for i in 0 .. 64 {
		files['operate/note-' + i.str() + '.md'] = 'é'.repeat(2048)
	}
	first := spawn concurrent_checkout(root, files)
	second := spawn concurrent_checkout(root, files)
	a := first.wait()
	b := second.wait()
	assert a != '' && a == b
	assert materialize(root, fixture(2, files), files)! == a
	assert os.ls(os.dir(os.join_path(root, initial)))!.len == 2
}
