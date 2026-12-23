module extensions

import crypto.sha256
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { plan_id, valid_digest }
import hashish.internal.nativefs
import hashish.internal.nativeprocess
import os
import rand
import strings
import time

const worker_error = 'Extension worker failed or exceeded its limits'
const install_error = 'Check the approved extension installation and digest'

fn worker_stat(path string) !os.Stat {
	info := os.lstat(path) or { return error(install_error) }
	windows := $if windows { true } $else { false }
	owner := info.uid == 0 || info.uid == u32(os.geteuid())
	if !contracts.worker_entry_allowed(windows, owner, info.mode, os.is_link(path)) {
		return error(install_error)
	}
	return info
}

// Only the operator controls this directory and all its ancestors. They must
// remain stable from the digest check through the OS opening the executable.
fn worker_path(name string, digest string) !string {
	dir := os.norm_path(os.getenv('HASHISH_EXTENSIONS_DIR'))
	if !name.starts_with('ext.') || !plan_id(name[4..]) || !valid_digest(digest)
		|| !os.is_absolute(dir) || worker_stat(dir)!.get_filetype() != .directory {
		return error(install_error)
	}
	file := $if windows { name + '.exe' } $else { name }
	path := os.join_path(dir, file)
	before := worker_stat(path)!
	if !contracts.worker_image_allowed(before.size, before.get_filetype() == .regular, before.nlink,
		before.mode) || !os.is_executable(path) {
		return error(install_error)
	}
	mut stream := os.open(path) or { return error(install_error) }
	defer { stream.close() }
	mut hash := sha256.new()
	mut block := []u8{len: 65536}
	mut total := u64(0)
	for {
		n := stream.read(mut block) or {
			if err is os.Eof { break }
			return error(install_error)
		}
		total += u64(n)
		if n <= 0 || total > before.size { return error(install_error) }
		hash.write(block[..n]) or { return error(install_error) }
	}
	after := worker_stat(path)!
	if total != before.size || before.size != after.size || before.dev != after.dev
		|| before.inode != after.inode || before.mtime != after.mtime || before.ctime != after.ctime
		|| after.nlink != 1 || before.mode != after.mode || 'sha256:' + hash.sum([]).hex() != digest {
		return error(install_error)
	}
	return path
}

// Inherit an open file as stdin so EOF follows the single request even if
// a worker never reads. A blocking write to a full pipe could evade timeout.
fn worker_input(body string) !string {
	path := os.join_path(os.temp_dir(), 'hashish-in-' + rand.uuid_v4())
	if !os.is_absolute(path) { return error(worker_error) }
	create := $if windows { nativefs.write_new } $else { nativefs.write_private }
	written, closed := create(path, body) or { return error(worker_error) }
	if !contracts.write_complete(body.len, written, closed) {
		os.rm(path) or {}
		return error(worker_error)
	}
	return path
}

// exchange runs one trusted worker with no arguments or inherited credentials.
// The protocol layer validates the returned JSON before it can reach a caller.
pub fn exchange(name string, digest string, request string) !string {
	return exchange_bounded(name, digest, request, false)!
}

fn exchange_bounded(name string, digest string, request string, inference bool) !string {
	if !contracts.worker_frame_allowed(0, request.len) || request.contains_any('\r\n\x00')
		|| !utf8.validate_str(request) {
		return error(worker_error)
	}
	path := worker_path(name, digest)!
	input := worker_input(request + '\n')!
	defer { os.rm(input) or {} }
	timer := time.new_stopwatch()
	mut child := nativeprocess.launch(path, input) or { return error(worker_error) }
	defer { child.close() }
	mut output := strings.new_builder(1024)
	mut diagnostics := 0
	for {
		alive, block, dropped := child.poll() or { return error(worker_error) }
		diagnostics += dropped
		if !contracts.worker_runtime_budget(inference, timer.elapsed().nanoseconds(), output.len + block.len, diagnostics) {
			return error(worker_error)
		}
		if block.len == 0 && dropped == 0 {
			if !alive { break }
			time.sleep(2 * time.millisecond)
		} else {
			output.write_string(block)
		}
	}
	if !contracts.worker_frame_allowed(child.finish(), output.len) { return error(worker_error) }
	return output.str()
}
