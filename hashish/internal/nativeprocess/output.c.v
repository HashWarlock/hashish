module nativeprocess

import os

// A pipe read can end inside a UTF-8 scalar. On Windows, os.Process
// interprets each chunk as text and can recode it from an ANSI code page
// before the caller has seen the next byte. Keep the original bytes for
// the incremental decoder. The caller owns the child and its handles.
pub fn read_child_bytes(mut child os.Process, pipe os.ChildProcessPipeKind) ![]u8 {
	if !child.use_stdio_ctl || child.status in [.not_started, .closed] || pipe !in [.stdout, .stderr] {
		return error('Expected a redirected child output pipe')
	}
	$if windows {
		if isnil(child.wdata) { return error('Child pipe unavailable') }
		state := unsafe { &os.WProcess(child.wdata) }
		handle := if pipe == .stdout { state.child_stdout_read } else { state.child_stderr_read }
		if isnil(handle) { return error('Child pipe unavailable') }
		mut data := []u8{len: 4096}
		n := read_pipe(handle, data.data)!
		if n <= 0 { return []u8{} }
		return data[..n]
	} $else {
		chunk := child.pipe_read(pipe) or { return []u8{} }
		return chunk.bytes()
	}
}
