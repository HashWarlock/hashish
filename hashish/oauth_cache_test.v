module hashish

import os
import rand

fn test_oauth_private_cache_replace_and_logout() ! {
	home := os.join_path(os.temp_dir(), 'hs-home-' + rand.uuid_v4())
	os.mkdir(home, mode: 0o700)!
	defer { os.rmdir_all(home) or {} }
	clear_oauth_cache_at(home)!
	if _ := read_oauth_cache_at(home) {
		assert false
	}
	assert os.ls(home)!.len == 0
	save_oauth_cache_at(home, 'first')!
	assert read_oauth_cache_at(home)! == 'first'
	save_oauth_cache_at(home, 'second-✓')!
	assert read_oauth_cache_at(home)! == 'second-✓'
	dir := os.join_path(home, '.hashstack-auth')
	path := os.join_path(dir, 'session')
	assert os.ls(dir)! == ['session']
	$if windows {
		assert !os.read_file(path)!.contains('second-✓')
		os.write_file(path, 'plaintext')!
		if _ := read_oauth_cache_at(home) {
			assert false
		}
	} $else {
		assert os.lstat(dir)!.mode & 0o777 == 0o700
		assert os.lstat(path)!.mode & 0o777 == 0o600
		os.chmod(path, 0o644)!
		if _ := read_oauth_cache_at(home) {
			assert false
		}
		os.chmod(path, 0o600)!
		os.chmod(dir, 0o755)!
		if _ := read_oauth_cache_at(home) {
			assert false
		}
		os.chmod(dir, 0o700)!
	}
	clear_oauth_cache_at(home)!
	assert !os.exists(path)
}

fn test_oauth_cache_refuses_symlinks() ! {
	$if !windows {
		home := os.join_path(os.temp_dir(), 'hs-home-' + rand.uuid_v4())
		os.mkdir(home, mode: 0o700)!
		defer { os.rmdir_all(home) or {} }
		dir := os.join_path(home, '.hashstack-auth')
		os.symlink(home, dir)!
		if _ := save_oauth_cache_at(home, 'test') {
			assert false
		}
		os.rm(dir)!
		os.mkdir(dir, mode: 0o700)!
		target := os.join_path(home, 'target')
		os.write_file(target, 'untouched')!
		os.chmod(target, 0o600)!
		os.symlink(target, os.join_path(dir, 'session'))!
		if _ := read_oauth_cache_at(home) {
			assert false
		}
		if _ := save_oauth_cache_at(home, 'test') {
			assert false
		}
		assert os.read_file(target)! == 'untouched'
	}
}

fn test_private_cache_rejects_oversized_writes_and_hard_links() ! {
	home := os.join_path(os.temp_dir(), 'hs-home-' + rand.uuid_v4())
	os.mkdir(home, mode: 0o700)!
	defer { os.rmdir_all(home) or {} }
	save_oauth_cache_at(home, 'saved')!
	for invalid in ['', 'x'.repeat(65537)] {
		if _ := save_oauth_cache_at(home, invalid) {
			assert false
		}
		assert read_oauth_cache_at(home)! == 'saved'
	}
	path := os.join_path(home, '.hashstack-auth', 'session')
	other := os.join_path(home, 'linked')
	os.link(path, other)!
	if _ := read_oauth_cache_at(home) {
		assert false
	}
	if _ := save_oauth_cache_at(home, 'replacement') {
		assert false
	}
	if _ := clear_oauth_cache_at(home) {
		assert false
	}
	os.rm(other)!
	assert read_oauth_cache_at(home)! == 'saved'
	os.write_file(path, 'x'.repeat(131073))!
	if _ := read_oauth_cache_at(home) {
		assert false
	}
}
