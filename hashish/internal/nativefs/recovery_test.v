module nativefs

import os
import rand

fn recovery_root() !string {
	root := os.join_path(os.temp_dir(), 'hs-recovery-' + rand.uuid_v4())
	os.mkdir(root)!
	return root
}

fn refuse_recovery(root string, staging string, destination string, names []string, files map[string]string) {
	if _ := publish_recovery(root, staging, destination, names, files) {
		assert false
	} else {
		assert err.msg() == recovery_failed
	}
}

fn test_publish_recovery_private_complete_files() ! {
	root := recovery_root()!
	defer { os.rmdir_all(root) or {} }
	names := ['doc-9.jsonl', 'task-2.jsonl', 'main.jsonl']
	files := {
		'doc-9.jsonl':  'binary\x00data\n'
		'task-2.jsonl': 'word 准備\r\n'.repeat(16384)
		'main.jsonl':   ''
	}
	$if linux || macos || windows {
		publish_recovery(root, 'stage', 'copy', names, files)!
		assert os.ls(root)! == ['copy']
		dir := os.join_path(root, 'copy')
		assert os.ls(dir)!.sorted() == names.sorted()
		$if !windows {
			assert os.lstat(dir)!.mode & 0o777 == 0o700
		}
		for name, content in files {
			assert read_under(root, ['copy', name], content.len + 1)! == content
			$if !windows {
				assert os.lstat(os.join_path(dir, name))!.mode & 0o777 == 0o600
			}
		}
	} $else {
		refuse_recovery(root, 'stage', 'copy', names, files)
		assert os.ls(root)!.len == 0
	}
}

fn test_publish_recovery_preserves_existing_names() ! {
	root := recovery_root()!
	defer { os.rmdir_all(root) or {} }
	os.mkdir(os.join_path(root, 'empty'))!
	os.mkdir(os.join_path(root, 'prior'))!
	file := os.join_path(root, 'prior', 'main.jsonl')
	os.write_file(file, 'original')!
	os.write_file(os.join_path(root, 'regular'), 'regular file')!
	mut occupied := ['empty', 'prior', 'regular']
	$if !windows {
		os.symlink(os.join_path(root, 'prior'), os.join_path(root, 'link'))!
		os.symlink(os.join_path(root, 'missing'), os.join_path(root, 'dangling'))!
		occupied << ['link', 'dangling']
	}
	for existing in occupied {
		refuse_recovery(root, 'stage', existing, ['main.jsonl'], {
			'main.jsonl': 'secret'
		})
		refuse_recovery(root, existing, 'copy', ['main.jsonl'], {
			'main.jsonl': 'secret'
		})
	}
	assert os.ls(root)!.sorted() == occupied.sorted()
	assert os.ls(os.join_path(root, 'empty'))!.len == 0
	assert os.read_file(file)! == 'original'
	assert os.read_file(os.join_path(root, 'regular'))! == 'regular file'
	$if !windows {
		assert os.is_link(os.join_path(root, 'link'))
		assert os.is_link(os.join_path(root, 'dangling'))
	}
}

fn test_publish_recovery_invalid_plan_has_no_effect() ! {
	root := recovery_root()!
	defer { os.rmdir_all(root) or {} }
	names := ['doc-1.jsonl', 'main.jsonl']
	files := {
		'doc-1.jsonl': 'data'
		'main.jsonl':  'index'
	}
	refuse_recovery(root, 'same', 'same', names, files)
	refuse_recovery(root, 'stage', 'copy', names.reverse(), files)
	refuse_recovery(root, 'stage', 'copy', ['main.jsonl'], files)
	refuse_recovery(root, 'stage', 'copy', ['main.jsonl', 'main.jsonl'], files)
	refuse_recovery(root, 'stage', 'copy', ['missing', 'main.jsonl'], files)
	for bad in ['', '.', '..', '../escape', 'a/b', 'x:stream', 'x\\b', 'a\x00b'] {
		refuse_recovery(root, 'stage', bad, names, files)
		refuse_recovery(root, bad, 'copy', names, files)
		refuse_recovery(root, 'stage', 'copy', [bad, 'main.jsonl'], {
			bad:          'data'
			'main.jsonl': 'index'
		})
	}
	assert os.ls(root)!.len == 0
}

fn test_publish_recovery_failed_write_does_not_publish_main() ! {
	$if linux || macos {
		root := recovery_root()!
		defer { os.rmdir_all(root) or {} }
		long := 'doc-' + '8'.repeat(256) + '.jsonl'
		refuse_recovery(root, 'stage', 'copy', ['doc-0.jsonl', long, 'main.jsonl'], {
			'doc-0.jsonl': 'written'
			long:          'never written'
			'main.jsonl':  'last'
		})
		assert os.ls(root)! == ['stage']
		assert os.ls(os.join_path(root, 'stage'))! == ['doc-0.jsonl']
	}
}

fn try_publish(root string, tag string) bool {
	publish_recovery(root, 'stage-' + tag, 'copy', ['doc-0.jsonl', 'main.jsonl'], {
		'doc-0.jsonl': tag.repeat(32768)
		'main.jsonl':  tag
	}) or { return false }
	return true
}

fn test_publish_recovery_racing_writers_cannot_mix_files() ! {
	$if linux || macos || windows {
		root := recovery_root()!
		defer { os.rmdir_all(root) or {} }
		a := spawn try_publish(root, 'left')
		b := spawn try_publish(root, 'right')
		left := a.wait()
		right := b.wait()
		assert left != right
		winner := if left { 'left' } else { 'right' }
		assert os.read_file(os.join_path(root, 'copy', 'main.jsonl'))! == winner
		assert os.read_file(os.join_path(root, 'copy', 'doc-0.jsonl'))! == winner.repeat(32768)
	}
}
