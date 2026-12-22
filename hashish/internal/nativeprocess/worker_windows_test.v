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
	// GetProcessHandleCount measures the whole test process, including the
	// runtime. Exercise both OS paths and initialize GC before the baseline,
	// as in V's os/exec_handles_windows_test.c.v.
	for _ in 0 .. 3 {
		mut warm := launch(exe, input)!
		warm.close()
		if _ := launch(invalid, input) {
			assert false
		}
	}
	gc_collect()
	before := handle_count()
	for _ in 0 .. 24 {
		mut child := launch(exe, input)!
		child.close()
	}
	after_launch := handle_count()
	assert after_launch <= before, 'Successful worker launches grew handle count from ${before} to ${after_launch}'
	for _ in 0 .. 24 {
		if _ := launch(invalid, input) {
			assert false
		}
	}
	after_error := handle_count()
	assert after_error <= after_launch, 'Failed worker launches grew handle count from ${after_launch} to ${after_error}'
}
