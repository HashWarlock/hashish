module nativeprocess

import os

#include <windows.h>

// CreateProcess starts the server without inherited handles or console.
pub fn detach_service() ! {}

pub fn start_service(args []string, env map[string]string) ! {
	path := os.executable()
	if !os.is_abs_path(path) || path.contains_u8(0) || path.contains('"') { return error(failed) }
	command := room_command(path, args)!
	environment := room_environment(env)!
	exe := path.to_wide()
	cmd := command.to_wide()
	block := environment.to_wide()
	defer {
		unsafe {
			free(exe)
			free(cmd)
			free(block)
		}
	}
	mut startup := C.STARTUPINFOW{}
	startup.cb = sizeof(C.STARTUPINFOW)
	mut process := C.PROCESS_INFORMATION{}
	flags := u32(C.CREATE_UNICODE_ENVIRONMENT) | u32(C.CREATE_NO_WINDOW) | u32(C.CREATE_NEW_PROCESS_GROUP)
	if !C.CreateProcessW(exe, cmd, 0, 0, false, flags, block, 0, &startup, &process) {
		return error(failed)
	}
	C.CloseHandle(process.hThread)
	C.CloseHandle(process.hProcess)
}
