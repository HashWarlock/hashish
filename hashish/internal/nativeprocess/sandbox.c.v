module nativeprocess

import os

// Only a host-installed runtime and one canonical script. No stdin
// terminal, inherited network handles or parent environment.
pub fn terminal_flags(script string) []string {
	return ['--permission', '--allow-fs-read=' + script, '--no-experimental-sqlite',
		'--max-old-space-size=96', script]
}

pub fn launch_terminal_isolate(node string, directory string) !&RoomProcess {
	script := os.join_path(directory, 'bootstrap.cjs')
	if !os.is_abs_path(node) || !os.is_file(node) || node.contains_u8(0)
		|| os.file_name(node).to_lower_ascii() !in ['node', 'node.exe'] || !os.is_abs_path(directory)
		|| script.contains_any('*,?\x00\r\n') || !os.is_file(script) || os.is_link(script) {
		return error('Invalid terminal runtime')
	}
	args := terminal_flags(script)
	$if windows {
		folder := directory.to_wide()
		defer { unsafe { free(folder) } }
		return launch_windows_room(node, args, map[string]string{}, folder)!
	} $else {
		return spawn_piped_at(node, args, map[string]string{}, true, '', directory)!
	}
}
