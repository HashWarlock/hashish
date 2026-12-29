module extensions

// A precompiled V image is the single build input and the entire snapshot.
// Like Chord's workerBaseOf, the handle writes nothing until the first fork.
// The trusted host owns the scratch root and its ancestors for this lifetime.
import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.nativeprocess
import os
import sync
import time

@[noinit]
pub struct WorkerBase {
	state &BaseState
}

struct BaseState {
	root     string
	parent   os.Stat
	name     string
	digest   string
mut:
	gate     &sync.Mutex = sync.new_mutex()
	image    []u8
	live     int
	closed   bool
	dir      string
	folder   os.Stat
	entry    os.Stat
	written  bool
}

pub fn build_worker_base(scratch string, name string, digest string) !WorkerBase {
	if !os.is_abs_path(scratch) { return error(install_error) }
	root := os.norm_path(scratch)
	parent := room_input_directory(root)!
	mut data := []u8{}
	path := installed_worker(name, digest, true, mut data)!
	return WorkerBase{&BaseState{
		root:   root
		parent: parent
		name:   os.file_name(path)
		digest: digest
		image:  data
	}}
}

// For a host that has compiled and approved a private snapshot. Use the
// same checked staging and ownership rules as an installed worker. Never
// change the process-wide extension directory for a test.
pub fn captured_worker_base(scratch string, name string, digest string, data []u8) !WorkerBase {
	if !os.is_abs_path(scratch) || !name.starts_with('ext.') || !model.plan_id(name[4..])
		|| data.len !in 1 .. 16777217 || !model.valid_digest(digest) {
		return error(install_error)
	}
	root := os.norm_path(scratch)
	parent := room_input_directory(root)!
	image := data.clone()
	if model.sha(image.bytestr()) != digest { return error(install_error) }
	file := $if windows { name + '.exe' } $else { name }
	return WorkerBase{&BaseState{
		root:   root
		parent: parent
		name:   file
		digest: digest
		image:  image
	}}
}

pub fn (base WorkerBase) inputs() map[string]string {
	return {base.state.name: base.state.digest}
}

fn base_directory(dir string, original os.Stat) bool {
	now := room_input_directory(dir) or { return false }
	return original.dev == now.dev && original.inode == now.inode
}

fn (s &BaseState) owns(entry os.Stat) bool {
	return s.written && entry.dev == s.entry.dev && entry.inode == s.entry.inode
		&& entry.nlink == 1 && entry.get_filetype() == .regular
}

// Do not recursively delete a path or overwrite a substitute. A missing
// cache can be rebuilt. A different directory or image must be refused.
fn (mut s BaseState) clear_stage() ! {
	if !base_directory(s.root, s.parent) || os.is_link(s.dir) { return error(install_error) }
	if os.exists(s.dir) {
		if !base_directory(s.dir, s.folder) { return error(install_error) }
		path := os.join_path(s.dir, s.name)
		if os.is_link(path) { return error(install_error) }
		if os.exists(path) {
			if !s.owns(worker_stat(path)!) { return error(install_error) }
			// A Windows job may still be releasing the last file handle.
			tries := $if windows { 21 } $else { 1 }
			for attempt in 0 .. tries {
				os.rm(path) or {
					if attempt + 1 == tries { return error(install_error) }
					time.sleep(10 * time.millisecond)
					continue
				}
				break
			}
		}
		s.written = false
		os.rmdir(s.dir)!
	}
	s.dir = ''
	s.written = false
}

fn (mut s BaseState) write_stage() ! {
	dir := os.join_path(s.root, 'vroom-worker-' + cryptorand.bytes(16)!.hex())
	os.mkdir(dir, mode: 0o700)!
	s.folder = room_input_directory(dir) or {
		os.rmdir(dir) or {}
		return error(install_error)
	}
	s.dir = dir
	path := os.join_path(dir, s.name)
	create := $if windows { nativefs.write_new } $else { nativefs.write_private }
	written, closed := create(path, s.image.bytestr())!
	s.entry = worker_stat(path)!
	s.written = true
	if !contracts.write_complete(s.image.len, written, closed) { return error(install_error) }
	$if !windows { os.chmod(path, 0o700)! }
}

fn (mut s BaseState) ready() !string {
	mut trusted := base_directory(s.root, s.parent)
	mut present := false
	if trusted && s.dir != '' {
		path := os.join_path(s.dir, s.name)
		trusted = !os.is_link(s.dir) && (!os.exists(s.dir) || base_directory(s.dir, s.folder))
			&& !os.is_link(path)
		present = trusted && os.exists(path)
	}
	match contracts.worker_base_stage(s.live, trusted, present) {
		1 {
			if s.dir != '' { s.clear_stage()! }
			s.write_stage()!
		}
		2 {}
		else { return error(install_error) }
	}
	path := os.join_path(s.dir, s.name)
	mut unused := []u8{}
	info := check_image(path, s.digest, false, mut unused)!
	if !s.owns(info) { return error(install_error) }
	return path
}

// The mutex serializes only launch and release, never plugin callbacks.
// A failed launch has no live reference. Shutdown also owns that case.
pub fn (base WorkerBase) launch() !&nativeprocess.RoomProcess {
	mut s := base.state
	s.gate.lock()
	defer { s.gate.unlock() }
	next := contracts.worker_base_count(s.live, s.closed, true)
	if next < 0 { return error(install_error) }
	child := nativeprocess.launch_pinned(s.ready()!)!
	s.live = next
	return child
}

// Called once by the session that launched this child, after OS cleanup.
pub fn (base WorkerBase) reaped() {
	mut s := base.state
	s.gate.lock()
	defer { s.gate.unlock() }
	next := contracts.worker_base_count(s.live, s.closed, false)
	if next < 0 { return }
	s.live = next
	if contracts.worker_base_cleanup(s.live, s.closed, s.dir != '') {
		s.clear_stage() or {} // A later close can retry a filesystem error.
	}
}

pub fn (base WorkerBase) close() ! {
	mut s := base.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.closed = true
	s.image = []u8{}
	if contracts.worker_base_cleanup(s.live, s.closed, s.dir != '') {
		s.clear_stage()!
	}
}
