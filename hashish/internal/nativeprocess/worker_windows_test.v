module nativeprocess

import os
import rand

fn C.GetCurrentProcess() voidptr
fn C.GetProcessHandleCount(voidptr, &C.DWORD) bool

fn handle_count() int {
	mut count := C.DWORD(0)
	assert C.GetProcessHandleCount(C.GetCurrentProcess(), &count)
	return int(count)
}

fn testsuite_begin() {
	if os.file_name(os.executable()) == 'ext.handles.exe' { exit(0) }
}

// Exercise both early closure of a valid worker and CreateProcessW failure.
// The old transport terminated the caller in the latter case.
fn test_worker_releases_all_process_and_stream_handles() ! {
	dir := os.join_path(os.temp_dir(), 'worker handles-' + rand.uuid_v4())
	os.mkdir(dir)!
	defer { os.rmdir_all(dir) or {} }
	exe := os.join_path(dir, 'ext.handles.exe')
	invalid := os.join_path(dir, 'ext.invalid.exe')
	input := os.join_path(dir, 'request')
	os.cp(os.executable(), exe)!
	os.write_file(invalid, 'invalid executable')!
	os.write_file(input, '{}\n')!
	mut warm := launch(exe, input)!
	warm.close()
	before := handle_count()
	for _ in 0 .. 8 {
		mut child := launch(exe, input)!
		child.close()
		if _ := launch(invalid, input) {
			assert false
		}
	}
	assert handle_count() <= before + 1
}
