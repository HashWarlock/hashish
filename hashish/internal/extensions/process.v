module extensions

import crypto.sha256
import crypto.rand as cryptorand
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
	mut unused := []u8{}
	return installed_worker(name, digest, false, mut unused)!
}

// Capture the same bytes that pass the installed image checks. Ordinary
// short-lived workers still use a streaming hash with no retained image.
fn installed_worker(name string, digest string, retain bool, mut image []u8) !string {
	dir := os.norm_path(os.getenv('HASHISH_EXTENSIONS_DIR'))
	if !name.starts_with('ext.') || !plan_id(name[4..]) || !valid_digest(digest)
		|| !os.is_absolute(dir) || worker_stat(dir)!.get_filetype() != .directory {
		return error(install_error)
	}
	file := $if windows { name + '.exe' } $else { name }
	path := os.join_path(dir, file)
	check_image(path, digest, retain, mut image)!
	return path
}

fn check_image(path string, digest string, retain bool, mut image []u8) !os.Stat {
	before := worker_stat(path)!
	if !contracts.worker_image_allowed(before.size, before.get_filetype() == .regular, before.nlink,
		before.mode) || !os.is_executable(path) {
		return error(install_error)
	}
	if retain { image = []u8{cap: int(before.size)} }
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
		if retain { image << block[..n] }
	}
	after := worker_stat(path)!
	if total != before.size || before.size != after.size || before.dev != after.dev
		|| before.inode != after.inode || before.mtime != after.mtime || before.ctime != after.ctime
		|| after.nlink != 1 || before.mode != after.mode || 'sha256:' + hash.sum([]).hex() != digest {
		return error(install_error)
	}
	return after
}

// Each supervised process runs one exchange at a time. Give its parent
// one known file to remove after a forced stop, even when the worker's
// deferred cleanup cannot run. Never accept a pathname over the control pipe.
@[noinit]
pub struct RoomInput {
pub:
	id   string
	path string
	info os.Stat
}

fn room_input_path(id string) !string {
	if id.len != 32 || id.bytes().any(!it.is_digit() && (it < `a` || it > `f`)) {
		return error(worker_error)
	}
	// V always selects /tmp on macOS. Resolve the same platform temp
	// directory in each process, including Windows short path aliases.
	temp := os.temp_dir()
	if !os.is_abs_path(temp) { return error(worker_error) }
	return os.join_path(os.real_path(temp), 'hashish-room-' + id, 'hashish-in')
}

fn room_input_directory(dir string) !os.Stat {
	info := os.lstat(dir)!
	if os.is_link(dir) || info.get_filetype() != .directory { return error(worker_error) }
	$if !windows {
		if info.uid != u32(os.geteuid()) || info.mode & 0o077 != 0 { return error(worker_error) }
	}
	return info
}

pub fn new_room_input() !RoomInput {
	id := cryptorand.bytes(16)!.hex()
	path := room_input_path(id)!
	dir := os.dir(path)
	os.mkdir(dir, mode: 0o700)!
	info := room_input_directory(dir) or {
		os.rmdir(dir) or {}
		return error(worker_error)
	}
	return RoomInput{id, path, info}
}

// The parent calls this after closing the process group or job. Windows
// may briefly retain a read handle while an extension exits. Leave any
// unexpected contents in place and never recurse or follow a directory link.
pub fn (stage RoomInput) cleanup() ! {
	dir := os.dir(stage.path)
	attempts := $if windows { 21 } $else { 1 }
	for attempt in 0 .. attempts {
		if attempt > 0 { time.sleep(10 * time.millisecond) }
		info := room_input_directory(dir)!
		if info.dev != stage.info.dev || info.inode != stage.info.inode { return error(worker_error) }
		if os.exists(stage.path) {
			if os.is_link(stage.path) || !os.is_file(stage.path) { return error(worker_error) }
			os.rm(stage.path) or { continue }
		}
		os.rmdir(dir) or { continue }
		return
	}
	return error(worker_error)
}

// Inherit an open file as stdin so EOF follows the single request even if
// a worker never reads. A blocking write to a full pipe could evade timeout.
fn worker_input(body string) !string {
	path := if os.getenv('HASHISH_ROOM_BINDING') != '' {
		staged := room_input_path(os.getenv('HASHISH_ROOM_INPUT_ID'))!
		room_input_directory(os.dir(staged)) or { return error(worker_error) }
		staged
	} else {
		os.join_path(os.temp_dir(), 'hashish-in-' + rand.uuid_v4())
	}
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
	mut stream := ModelStream{}
	return exchange_bounded(name, digest, request, false, mut stream)!
}

fn exchange_bounded(name string, digest string, request string, inference bool, mut stream ModelStream) !string {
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
	stream.started = true
	return drain_worker(mut child, timer, inference, mut stream)!
}

fn exchange_private(worker Manifest, request string, inference bool, mut stream ModelStream) !string {
	if !contracts.handle_frame(worker.deferred_api != '' && worker.can_poll(), request.len)
		|| request.contains_any('\r\n\x00') || !utf8.validate_str(request) {
		return error(worker_error)
	}
	path := worker_path(worker.name, worker.digest)!
	timer := time.new_stopwatch()
	mut child := nativeprocess.launch_private(path, request + '\n') or { return error(worker_error) }
	defer { child.close() }
	stream.started = true
	return drain_worker(mut child, timer, inference, mut stream)!
}

fn drain_worker[T](mut child T, timer time.StopWatch, inference bool, mut stream ModelStream) !string {
	mut output := strings.new_builder(1024)
	mut diagnostics := 0
	mut received := 0
	mut rejected := false
	mut status := -1
	for {
		alive, block, dropped := child.poll() or { break }
		diagnostics += dropped
		received += block.len
		now := timer.elapsed()
		if !contracts.worker_runtime_budget(inference, now.nanoseconds(), received, diagnostics) {
			break
		}
		// A cancelled turn may still have output in flight. Drain under
		// the original limits, without publishing or accepting a reply.
		// Early process termination would retire a whole supervised room.
		if !rejected {
			data := stream.consume(block, now) or {
				rejected = true
				continue
			}
			if data.len > 0 { output.write_string(data) }
		}
		if block.len == 0 && dropped == 0 {
			if !alive {
				status = child.finish()
				break
			}
			time.sleep(2 * time.millisecond)
		}
	}
	if rejected { return PreviewDenied{} }
	if !contracts.worker_frame_allowed(status, output.len) { return error(worker_error) }
	return output.str()
}

// Only registered single-image extensions can back a persistent private session.
// Resolve and verify the image immediately before starting its private pipes.
pub fn launch_pinned_worker(name string, digest string) !&nativeprocess.RoomProcess {
	return nativeprocess.launch_pinned(worker_path(name, digest)!)!
}

// A persistent file server needs ownership independent of the session's
// ability to run its normal close handler.
pub fn launch_mcp_worker(name string, digest string) !&nativeprocess.RoomProcess {
	return nativeprocess.launch_mcp(fn [name, digest] () !string {
		return worker_path(name, digest)!
	})!
}
