module extensions

import hashish.internal.contracts
import hashish.internal.model { sha }
import io
import os
import rand
import time

// A copy of this native test executable runs as a fixture on each platform.
// Read to EOF so a forgotten stdin close would turn into a timeout.
fn testsuite_begin() {
	if os.file_name(os.executable()) !in ['ext.fixture', 'ext.fixture.exe'] { return }
	if os.args.len != 1 || os.getenv('HASHISH_EXTENSIONS_DIR') != ''
		|| os.getenv('HASHSTACK_POLICY_SHA256') != '' || os.real_path(os.getwd()) != os.real_path(os.dir(os.executable())) {
		exit(2)
	}
	request := io.read_all(reader: os.stdin()) or { exit(3) }
	if request.len == 0 || request.last() != 10 { exit(4) }
	body := request[..request.len - 1].bytestr()
	match body {
		'oversize' { print('X'.repeat(65537)) }
		'stderr' {
			eprint('Y'.repeat(65537))
			print('{}')
		}
		'fail' {
			eprintln('secret details')
			print('sensitive reply')
			exit(5)
		}
		'slow' { time.sleep(15 * time.second) }
		'empty' {}
		else { print(body) }
	}
	exit(0)
}

fn test_worker_checks_budget_edges_and_trust() {
	assert !contracts.worker_entry_allowed(false, false, 0o755, false)
	assert !contracts.worker_entry_allowed(false, true, 0o775, false)
	assert !contracts.worker_entry_allowed(true, true, 0o755, true)
	assert contracts.worker_entry_allowed(false, true, 0o755, false)
	assert !contracts.worker_image_allowed(0, true, 1, 0o755)
	assert contracts.worker_image_allowed(67108864, true, 1, 0o755)
	assert !contracts.worker_image_allowed(67108865, true, 1, 0o755)
	assert !contracts.worker_image_allowed(1024, false, 1, 0o755)
	assert !contracts.worker_image_allowed(1024, true, 2, 0o755)
	assert !contracts.worker_image_allowed(1024, true, 1, 0o4755)
	assert !contracts.worker_image_allowed(1024, true, 1, 0o2755)
	assert contracts.worker_runtime_budget(true, 60000000000, 65536, 65536)
	assert !contracts.worker_runtime_budget(true, 60000000001, 0, 0)
	assert !contracts.worker_runtime_budget(true, -1, 0, 0)
	assert !contracts.worker_runtime_budget(true, 1, 65537, 0)
	assert !contracts.worker_runtime_budget(true, 1, 0, 65537)
	assert contracts.worker_runtime_budget(false, 5000000000, 65536, 65536)
	assert !contracts.worker_runtime_budget(false, 5000000001, 0, 0)
	assert !contracts.worker_runtime_budget(false, -1, 0, 0)
	assert !contracts.worker_runtime_budget(false, 1, 65537, 0)
	assert !contracts.worker_runtime_budget(false, 1, 0, 65537)
	assert !contracts.worker_frame_allowed(1, 42)
	assert !contracts.worker_frame_allowed(0, 0)
	assert contracts.worker_frame_allowed(0, 65536)
	assert !contracts.worker_frame_allowed(0, 65537)
}

fn test_worker_input_is_private_exclusive_and_confined_to_the_generation() ! {
	env := os.environ()
	defer {
		for key in ['HASHISH_ROOM_BINDING', 'HASHISH_ROOM_INPUT_ID'] {
			if key in env { os.setenv(key, env[key], true) } else { os.unsetenv(key) }
		}
	}
	stage := new_room_input()!
	dir := os.dir(stage.path)
	other := os.join_path(dir, 'preserve')
	defer {
		os.rm(other) or {}
		stage.cleanup() or {}
	}
	os.unsetenv('HASHISH_ROOM_BINDING')
	os.setenv('HASHISH_ROOM_INPUT_ID', stage.id, true)
	ordinary := worker_input('standalone')!
	assert ordinary != stage.path && os.read_file(ordinary)! == 'standalone'
	os.rm(ordinary)!
	os.setenv('HASHISH_ROOM_BINDING', 'active', true)
	for invalid in ['', '../', 'a'.repeat(31) + '/', '0'.repeat(31) + '\\', 'X'.repeat(32)] {
		os.setenv('HASHISH_ROOM_INPUT_ID', invalid, true)
		if _ := worker_input('bad') { assert false }
	}
	os.setenv('HASHISH_ROOM_INPUT_ID', stage.id, true)
	assert worker_input('one')! == stage.path
	if _ := worker_input('two') { assert false }
	assert os.read_file(stage.path)! == 'one'
	os.rm(stage.path)!
	assert worker_input('three')! == stage.path
	os.write_file(other, 'untouched')!
	if _ := stage.cleanup() { assert false }
	assert !os.exists(stage.path) && os.read_file(other)! == 'untouched'
	os.rm(other)!
	stage.cleanup()!
	assert !os.exists(dir)
}

fn test_worker_executes_only_pinned_programs_with_bounded_io() ! {
	dir := os.join_path(os.real_path(os.temp_dir()), 'hashish worker-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	env := os.environ()
	defer {
		for key in ['HASHISH_EXTENSIONS_DIR', 'HASHSTACK_POLICY_SHA256'] {
			if key in env { os.setenv(key, env[key], true) } else { os.unsetenv(key) }
		}
		os.rmdir_all(dir) or {}
	}
	file := $if windows { 'ext.fixture.exe' } $else { 'ext.fixture' }
	path := os.join_path(dir, file)
	os.cp(os.executable(), path)!
	$if !windows {
		os.chmod(path, 0o700)!
	}
	digest := sha(os.read_file(path)!)
	os.setenv('HASHSTACK_POLICY_SHA256', 'private', true)
	os.setenv('HASHISH_EXTENSIONS_DIR', '.', true)
	if _ := exchange('ext.fixture', digest, '{}') {
		assert false
	}
	os.setenv('HASHISH_EXTENSIONS_DIR', dir, true)
	for name in ['ext.', 'fixture', '../ext.fixture', 'ext.../file', 'ext.fixture.exe', 'ext.missing'] {
		if _ := exchange(name, digest, '{}') {
			assert false
		}
	}
	for wrong in ['', digest.to_upper(), sha('stale')] {
		if _ := exchange('ext.fixture', wrong, '{}') {
			assert false
		}
	}
	$if !windows {
		os.chmod(path, 0o722)!
		if _ := exchange('ext.fixture', digest, '{}') {
			assert false
		}
		os.chmod(path, 0o700)!
		os.chmod(dir, 0o770)!
		if _ := exchange('ext.fixture', digest, '{}') {
			assert false
		}
		os.chmod(dir, 0o700)!
		os.symlink(path, os.join_path(dir, 'ext.link'))!
		if _ := exchange('ext.link', digest, '{}') {
			assert false
		}
	}
	body := '{"data":"hello"}'
	assert exchange('ext.fixture', digest, body)! == body
	assert exchange('ext.fixture', digest, 'x'.repeat(65536))!.len == 65536
	for bad in ['', 'x'.repeat(65537), 'two\nlines', 'nul\x00byte', '\xc3', 'oversize', 'stderr',
		'empty', 'fail', 'slow'] {
		if _ := exchange('ext.fixture', digest, bad) {
			assert false
		} else {
			assert err.msg() == worker_error
		}
	}
	os.write_file(path, 'replacement')!
	if _ := exchange('ext.fixture', digest, '{}') {
		assert false
	}
}
