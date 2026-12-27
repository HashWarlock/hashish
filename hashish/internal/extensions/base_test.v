module extensions

import hashish.internal.contracts
import hashish.internal.model { sha }
import os
import rand

fn test_base_holds_cannot_underflow_reopen_or_remove_a_live_stage() {
	assert contracts.worker_base_count(-1, false, true) == -1
	assert contracts.worker_base_count(0, false, false) == -1
	assert contracts.worker_base_count(255, false, true) == 256
	assert contracts.worker_base_count(256, false, true) == -1
	assert contracts.worker_base_count(256, true, false) == 255
	assert contracts.worker_base_count(0, true, true) == -1
	assert contracts.worker_base_stage(2, true, false) == 0
	assert contracts.worker_base_stage(0, true, false) == 1
	assert contracts.worker_base_stage(1, true, true) == 2
	assert contracts.worker_base_stage(1, false, true) == 0
	assert !contracts.worker_base_cleanup(1, true, true)
	assert !contracts.worker_base_cleanup(0, false, true)
	assert !contracts.worker_base_cleanup(0, true, false)
	assert contracts.worker_base_cleanup(0, true, true)
}

fn test_worker_base_records_exact_bytes_repairs_missing_files_and_removes_only_its_own() ! {
	root := os.join_path(os.real_path(os.temp_dir()), 'hashish base-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	env := os.environ()
	key := 'HASHISH_EXTENSIONS_DIR'
	defer {
		if key in env { os.setenv(key, env[key], true) } else { os.unsetenv(key) }
		os.rmdir_all(root) or {}
	}
	os.setenv(key, root, true)
	name := $if windows { 'ext.version.exe' } $else { 'ext.version' }
	source := os.join_path(root, name)
	scratch := os.join_path(root, 'private')
	os.mkdir(scratch, mode: 0o700)!
	os.cp(os.executable(), source)!
	$if !windows { os.chmod(source, 0o700)! }
	pin := sha(os.read_file(source)!)
	if _ := build_worker_base('.', 'ext.version', pin) { assert false }
	if _ := build_worker_base(scratch, 'ext.version', sha('obsolete')) { assert false }
	$if !windows {
		os.chmod(scratch, 0o755)!
		if _ := build_worker_base(scratch, 'ext.version', pin) { assert false }
		os.chmod(scratch, 0o700)!
	}
	base := build_worker_base(scratch, 'ext.version', pin)!
	peer := build_worker_base(scratch, 'ext.version', pin)!
	defer {
		base.close() or {}
		peer.close() or {}
	}
	os.rm(source)!
	assert base.inputs() == {name: pin}
	assert os.ls(scratch)!.len == 0
	mut state := base.state
	mut other := peer.state
	entry := state.ready()!
	second := other.ready()!
	assert entry != second
	assert state.ready()! == entry
	assert sha(os.read_file(entry)!) == pin
	os.rm(entry)!
	$if !windows {
		os.symlink(second, entry)!
		if _ := state.ready() { assert false }
		os.rm(entry)!
	}
	repaired := state.ready()!
	assert repaired != entry && !os.exists(os.dir(entry))
	assert sha(os.read_file(repaired)!) == pin
	os.rm(repaired)!
	os.rmdir(os.dir(repaired))!
	final_path := state.ready()!
	assert final_path != repaired && sha(os.read_file(final_path)!) == pin
	foreign := os.join_path(os.dir(final_path), 'keep')
	os.write_file(foreign, 'independent')!
	mut declined := false
	base.close() or { declined = true }
	assert declined && os.read_file(foreign)! == 'independent'
	os.rm(foreign)!
	base.close()!
	assert !os.exists(os.dir(final_path))
	assert os.exists(second)
	peer.close()!
	assert os.ls(scratch)!.len == 0
}
