module storage

import os
import rand

fn test_bounded_reads_require_regular_unlinked_files() ! {
	dir := os.join_path(os.temp_dir(), 'hs-bounded-' + rand.uuid_v4())
	os.mkdir_all(os.join_path(dir, 'tools'))!
	defer { os.rmdir_all(dir) or {} }
	file := os.join_path(dir, 'tools', 'config.json')
	os.write_file(file, '')!
	assert read_local_bounded(dir, 'tools/config.json', 30)! == ''
	os.write_file(file, '123456')!
	assert read_local_bounded(dir, 'tools/config.json', 6)! == '123456'
	assert read_local_bounded(dir, 'tools/config.json', 3)! == '1234'
	for path in ['tools', 'tools/../config.json', '/tmp/config.json', 'tools//config.json',
		'tools/config.json:secret', 'tools/config.json\x00', 'tools/missing.json'] {
		if _ := read_local_bounded(dir, path, 63) {
			assert false
		}
	}
	for limit in [-1, 0, 65537, max_int] {
		if _ := read_local_bounded(dir, 'tools/config.json', limit) {
			assert false
		}
	}
	$if !windows {
		os.symlink(os.join_path(dir, 'tools'), os.join_path(dir, 'link'))!
		os.symlink(file, os.join_path(dir, 'linked.json'))!
		for path in ['link/config.json', 'linked.json'] {
			if _ := read_local_bounded(dir, path, 16) {
				assert false
			}
		}
	}
	os.link(file, os.join_path(dir, 'duplicate'))!
	for path in ['duplicate', 'tools/config.json'] {
		if _ := read_local_bounded(dir, path, 8) {
			assert false
		}
	}
}
