module nativeprocess

import os

// Reuse the private pipes and process group/job used by Vroom workers.
// The signed-in host supplies the installed Git executable. Never search a
// repository or invoke a shell. All arguments are built in roomgit.
pub fn launch_git(path string, argv []string, env map[string]string) !&RoomProcess {
	if !os.is_abs_path(path) || path.contains_u8(0) || !os.is_file(path)
		|| os.file_name(path).to_lower_ascii() !in ['git', 'git.exe'] {
		return error('Git unavailable')
	}
	$if windows {
		folder := os.dir(path).to_wide()
		defer { unsafe { free(folder) } }
		mut block := env.clone()
		block['SystemRoot'] = os.getenv('SystemRoot')
		return launch_windows_room(path, argv, block, folder)!
	} $else {
		return spawn_piped(path, argv, env, true, '', false)!
	}
}
